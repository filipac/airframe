"""Validate, optionally restart, and activate a local Airframe trial."""

import argparse
from contextlib import ExitStack
import fcntl
import json
import os
from pathlib import Path
import plistlib
import signal
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
PROFILE = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "airframe/airframe.json5"
APP = "Airframe.app"
MANAGER = "AirframeApp"
HELPER = "aerospace-companion"
BUNDLE = "dev.pacurar.airframe"
HELPER_ID = BUNDLE + ".companion"


def process_bundle(pid, name):
    if pid <= 1:
        raise RuntimeError("Invalid process ID while checking Airframe.")
    result = subprocess.run(["/bin/ps", "-ww", "-p", str(pid), "-o", "uid=", "-o", "comm="],
                            capture_output=True, text=True)
    if result.returncode == 1 and not result.stderr:  # exited since pgrep
        return None
    result.check_returncode()
    fields = result.stdout.split(maxsplit=1)
    if len(fields) == 2 and fields[0] == str(os.getuid()):
        exe = Path(fields[1].rstrip("\n"))
        if exe.is_absolute() and exe.parts[-3:] == ("Contents", "MacOS", name) and exe.parents[2].suffix == ".app":
            with (exe.parents[1] / "Info.plist").open("rb") as file:
                info = plistlib.load(file)
            if info.get("CFBundleExecutable") == name:
                return info.get("CFBundleIdentifier") or ""
    return ""


def matching_pids(name):
    result = subprocess.run(["/usr/bin/pgrep", "-u", str(os.getuid()), "-x", name],
                            capture_output=True, text=True)
    if result.returncode == 1:
        return []
    result.check_returncode()
    return [int(pid) for pid in result.stdout.split()]


def instances(name):
    found = []
    for pid in matching_pids(name):
        bundle = process_bundle(pid, name)
        if bundle is None:
            continue
        if name == HELPER:
            # The standalone AeroSpace companion has the same executable name.
            if bundle != HELPER_ID:
                continue
        elif bundle != BUNDLE:
            raise RuntimeError(f"Unable to verify Airframe process {pid}. Stopping before replacing the app.")
        found.append(pid)
    return found


def require_idle():
    if instances(MANAGER) or instances(HELPER):
        raise RuntimeError("Airframe or its companion is still running. No build was replaced.")


def query_snapshot(app, *args, timeout=4):
    result = subprocess.run([app / "Contents/MacOS/airframe", "snapshot", *args],
                            check=True, capture_output=True, timeout=timeout)
    return json.loads(result.stdout)


def restart_layout(app, state):
    manager = state["status"]
    instance = manager["instance"]
    features = manager.get("capabilities", [])
    if "trial-layout" in features:
        layout = query_snapshot(app, "--restart", "--json", "--instance", instance)
    else:
        # The previous trial exposes groups, weights and native IDs but not
        # nested trees. Ask for the other visited desks without selecting them.
        desks = [dict(snapshot=state)]
        menu = state.get("desks") or {}
        if "desk-preview" in features:
            for name in menu.get("names", []):
                if name == menu.get("active"):
                    continue
                try:
                    other = query_snapshot(app, "--desk", name, "--json", "--instance", instance)
                except subprocess.CalledProcessError as error:
                    if b"Desk preview unavailable" in (error.stderr or b""):
                        continue  # The manager has never visited this desk.
                    raise
                if other["desks"]["active"] != name:
                    raise RuntimeError("The desk changed during the backup. No quit requested.")
                desks.append(dict(snapshot=other))
        layout = dict(version=1, desks=desks)
    for desk in layout["desks"]:
        snapshot = desk["snapshot"]
        if snapshot["status"]["instance"] != instance or (snapshot.get("desks") or {}).get("suspended"):
            raise RuntimeError("Wait for Airframe to finish changing desks. No quit requested.")
        for window in snapshot["windows"]:
            window["title"] = ""  # Required wire field, always blank on disk.
    return layout


def save_windows(root, app, running):
    directory = Path.home() / "Library/Application Support/Airframe/Backups"
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    backup = Path(tempfile.mkdtemp(prefix=time.strftime("%Y%m%dT%H%M%SZ-", time.gmtime()), dir=directory))
    subprocess.run([root / ".build/TrialWindows", "--inventory", backup / "before.json"], check=True)
    print(f"Saved visible window frames at {backup / 'before.json'}")
    if not running:
        return None
    try:
        state = query_snapshot(app, "--json")
        if state["status"]["role"] == "observing":
            return None
        layout = restart_layout(app, state)
        state = layout["desks"][0]["snapshot"]
        layout["frames"] = json.loads((backup / "before.json").read_bytes())["frames"]
        path = backup / "restore.json"
        path.write_text(json.dumps(layout), encoding="utf-8")
        for window in state["windows"]:
            window.pop("title", None)
        (backup / "desk.json").write_text(json.dumps(state), encoding="utf-8")
        # Validate with the exact app that will read the file. Do this before
        # terminating a working manager, even during a staged upgrade.
        subprocess.run([app / "Contents/MacOS/AirframeApp", "--check-config", "--trial",
                        "--restore-layout", path], check=True, timeout=10, capture_output=True)
    except (subprocess.SubprocessError, ValueError, KeyError, TypeError, IndexError, AttributeError) as error:
        raise RuntimeError("Unable to capture and validate the layout. Airframe stayed open. "
                           "Finish any drag or desk switch and check the candidate build.") from error
    count = sum(len(desk["snapshot"]["windows"]) for desk in layout["desks"])
    print(f"Saved {count} windows across {len(layout['desks'])} desk(s) at {path}", flush=True)
    return path


def stop_previous(root, app):
    managers, companions = instances(MANAGER), instances(HELPER)
    helper = app / "Contents/Helpers/AirframeCompanion.app/Contents/MacOS" / HELPER
    if companions:
        control = subprocess.run([helper, "identity"], check=True, capture_output=True, text=True, timeout=4)
        if control.stdout.strip() != HELPER_ID + ".control":
            raise RuntimeError("Unable to verify the bundled Airframe companion. No quit requested.")
    restore = save_windows(root, app, managers)
    if not managers and not companions:
        return
    print("Waiting for Airframe to restore parked windows and quit…", flush=True)
    for pid in managers:
        # SIGTERM is handled on Airframe's main queue and runs beforeTermination.
        # Recheck after the backup, before addressing a possibly recycled PID.
        if process_bundle(pid, MANAGER) == BUNDLE:
            try:
                os.kill(pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
    if companions:
        subprocess.run([helper, "quit"], check=True, timeout=4)
    deadline = time.monotonic() + 15
    # During teardown ps can return just the executable name for a process
    # already verified above. Wait for those PIDs to disappear. require_idle()
    # then verifies the identity of any newcomers before installing anything.
    while set(managers).intersection(matching_pids(MANAGER)) or set(companions).intersection(matching_pids(HELPER)):
        if time.monotonic() >= deadline:
            raise RuntimeError("Airframe did not finish quitting. No force-quit or build replacement was attempted.")
        time.sleep(0.1)
    return restore


def merge_config(current, base, proposed):
    # Preserve edits made during a trial. Never print conflict markers with private settings.
    if current.read_bytes() == proposed.read_bytes():
        return current.read_bytes()
    result = subprocess.run(["/usr/bin/diff3", "-m", current, base, proposed], capture_output=True)
    if result.returncode:
        raise RuntimeError(f"Your new edits overlap the staged profile. Compare {current} with {proposed}. "
                           "Both files and the existing app are untouched.")
    return result.stdout


def validate(app, profile=None):
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", app], check=True)
    client = app / "Contents/MacOS/airframe"
    args = ["--config-path", profile] if profile else []
    subprocess.run([client, "doctor", *args], check=True)


def install(stage, current, profile, original, updated):
    # Rename the whole staging directory into a private rollback location. Both
    # bundles stay on the same volume and the dist command symlinks remain valid.
    previous = Path(tempfile.mkdtemp(prefix="previous-", dir=stage.parent))
    pending = previous / "staging"
    backup = previous / "airframe.json5"
    backup.write_bytes(original)
    backup.chmod(0o600)
    with ExitStack() as cleanup:
        with tempfile.NamedTemporaryFile(dir=profile.parent, delete=False) as temp:
            replacement = Path(temp.name)
            cleanup.callback(replacement.unlink, missing_ok=True)
            temp.write(updated)
        if profile.is_symlink() or profile.read_bytes() != original:
            raise RuntimeError("Configuration changed during validation. Run the trial again.")

        # Register each inverse only after its forward operation succeeds.
        with ExitStack() as rollback:
            stage.rename(pending)
            rollback.callback(pending.rename, stage)
            current.rename(previous / APP)
            rollback.callback((previous / APP).rename, current)
            (pending / APP).rename(current)
            rollback.callback(current.rename, pending / APP)
            replacement.replace(profile)
            rollback.pop_all()
    print(f"Activated the signed trial. Previous app and profile saved in {previous}")


def wait_for_restore(app, restore):
    saved = json.loads(restore.read_bytes())["desks"]
    previous = saved[0]["snapshot"]["status"]["instance"]
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline:
        try:
            state = query_snapshot(app, "--json", timeout=2)
            if state["status"]["instance"] != previous and state["status"]["role"] == "managing":
                break
        except (subprocess.SubprocessError, ValueError, KeyError, TypeError):
            pass
        time.sleep(0.15)
    else:
        raise RuntimeError(f"Airframe has not confirmed startup yet. Check Accessibility. Layout saved in {restore}")
    active = (state.get("desks") or {}).get("active")
    old = next((d["snapshot"] for d in saved if (d["snapshot"].get("desks") or {}).get("active") == active), None)
    if old is None:
        print("Airframe opened on a different desk. Saved native desks restore on first visit.")
        return
    def indexed(snapshot):
        return {(w["pid"], w["nativeId"], w["bundleId"]): w["workspace"] for w in snapshot["windows"] if w.get("nativeId")}
    before, after = indexed(old), indexed(state)
    mismatched = sum(before[key] != after[key] for key in before.keys() & after.keys())
    if mismatched:
        raise RuntimeError(f"{mismatched} surviving window(s) did not return to their workspace. Check {restore}")
    print(f"Verified {len(before.keys() & after.keys())}/{len(before)} saved window assignments on the active desk.")
    if len(saved) > 1:
        print("Other native desks restore when macOS makes them available.")


def launch(app, restore=None):
    print("Allow Airframe in System Settings → Privacy & Security → Accessibility if prompted.")
    print("Use the Airframe menu bar item to pause or quit.")
    extra = ["--restore-layout", restore] if restore else []
    subprocess.run(["/usr/bin/open", app, "--args", "--trial", *extra], check=True)
    if restore:
        wait_for_restore(app, restore)


def promote(root, profile, check_only=False, *, restart=False):
    stage, current = root / ".build/next", root / "dist" / APP
    with (root / ".build/trial.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        staged = stage.exists()
        candidate = stage / APP if staged else current
        if staged:
            if profile.is_symlink() or not profile.is_file():
                raise RuntimeError(f"Expected an ordinary configuration file at {profile}. No changes made.")
            if any(p.is_symlink() or not p.is_dir() for p in (stage, current, candidate)):
                raise RuntimeError("Expected complete, local app bundles in dist and .build/next.")
            original = profile.read_bytes()
            updated = merge_config(profile, stage / "source.json5", stage / "airframe.json5")
            with tempfile.TemporaryDirectory(dir=root / ".build") as directory:
                preview = Path(directory) / "airframe.json5"
                preview.write_bytes(updated)
                validate(candidate, preview)
            if profile.is_symlink() or profile.read_bytes() != original:
                raise RuntimeError("Configuration changed during validation. Run the trial again.")
        else:
            validate(current)

        with (candidate / "Contents/Info.plist").open("rb") as file:
            info = plistlib.load(file)
        version = info.get("CFBundleShortVersionString", "?")
        build = info.get("CFBundleVersion", "?")
        source = "Staged update" if staged else "Current trial (no staged update)"
        print(f"{source} · Airframe {version} · build {build}", flush=True)
        if check_only:
            print("Trial build and config passed. No activation requested.")
            return

        if restart:
            restore = stop_previous(root, candidate)
        require_idle()
        if staged:
            install(stage, current, profile, original, updated)
        if restart:
            launch(current, restore)


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true")
    mode.add_argument("--restart", action="store_true")
    args = parser.parse_args()
    try:
        promote(ROOT, PROFILE, args.check, restart=args.restart)
    except (OSError, RuntimeError, subprocess.SubprocessError, plistlib.InvalidFileException) as error:
        raise SystemExit(str(error))
