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


def save_windows(root, app, running):
    directory = Path.home() / "Library/Application Support/Airframe/Backups"
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    backup = Path(tempfile.mkdtemp(prefix=time.strftime("%Y%m%dT%H%M%SZ-", time.gmtime()), dir=directory))
    subprocess.run([root / ".build/TrialWindows", "--inventory", backup / "before.json"], check=True)
    print(f"Saved visible window frames at {backup / 'before.json'}")
    if not running:
        return
    # A previous build may be starting or lack snapshot support. Its visible
    # frames are always saved above, even if the manager is unresponsive.
    try:
        result = subprocess.run([app / "Contents/MacOS/airframe", "snapshot", "--json"],
                                check=True, capture_output=True, timeout=4)
        state = json.loads(result.stdout)
        for window in state["windows"]:
            window.pop("title", None)
    except (subprocess.SubprocessError, ValueError, KeyError, TypeError, AttributeError):
        print("The active desk snapshot was unavailable. The frame backup is complete.")
        return
    (backup / "desk.json").write_text(json.dumps(state), encoding="utf-8")
    print(f"Saved the active desk without window titles at {backup / 'desk.json'}")


def stop_previous(root, app):
    managers, companions = instances(MANAGER), instances(HELPER)
    helper = app / "Contents/Helpers/AirframeCompanion.app/Contents/MacOS" / HELPER
    if companions:
        control = subprocess.run([helper, "identity"], check=True, capture_output=True, text=True, timeout=4)
        if control.stdout.strip() != HELPER_ID + ".control":
            raise RuntimeError("Unable to verify the bundled Airframe companion. No quit requested.")
    save_windows(root, app, managers)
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


def launch(app):
    print("Allow Airframe in System Settings → Privacy & Security → Accessibility if prompted.")
    print("Use the Airframe menu bar item to pause or quit.")
    subprocess.run(["/usr/bin/open", app, "--args", "--trial"], check=True)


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
        if check_only:
            print("Trial build and config passed. No activation requested.")
            return

        if restart:
            stop_previous(root, candidate)
        require_idle()
        if staged:
            install(stage, current, profile, original, updated)
        if restart:
            launch(current)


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
