"""Activate a staged trial and profile only after the previous instance has quit."""

import argparse
from contextlib import ExitStack
import fcntl
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
PROFILE = Path.home() / ".config/airframe/airframe.json5"
APP = "Airframe.app"


def require_idle():
    result = subprocess.run(["/usr/bin/pgrep", "-x", "AirframeApp"], stdout=subprocess.DEVNULL)
    if result.returncode != 1:
        raise RuntimeError("Airframe may still be running. Quit it before activating a new build.")


def merge_config(current, base, proposed):
    # Preserve edits made during a trial. Never print conflict markers with private settings.
    if current.read_bytes() == proposed.read_bytes():
        return current.read_bytes()
    result = subprocess.run(["/usr/bin/diff3", "-m", current, base, proposed], capture_output=True)
    if result.returncode:
        raise RuntimeError(f"Your new edits overlap the staged profile. Compare {current} with {proposed}. "
                           "Both files and the existing app are untouched.")
    return result.stdout


def validate(app, profile):
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", app], check=True)
    client = app / "Contents/MacOS/airframe"
    subprocess.run([client, "doctor", "--config-path", profile], check=True)


def promote(root, profile, check_only=False):
    stage = root / ".build/next"
    current, candidate = root / "dist" / APP, stage / APP
    if profile.is_symlink() or not profile.is_file():
        raise RuntimeError(f"Expected an ordinary configuration file at {profile}. No changes made.")
    if any(p.is_symlink() or not p.is_dir() for p in (stage, current, candidate)):
        raise RuntimeError("Expected complete, local app bundles in dist and .build/next.")
    with (root / ".build/trial.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        original = profile.read_bytes()
        updated = merge_config(profile, stage / "source.json5", stage / "airframe.json5")
        with tempfile.TemporaryDirectory(dir=root / ".build") as directory:
            preview = Path(directory) / "airframe.json5"
            preview.write_bytes(updated)
            validate(candidate, preview)
        if check_only:
            print("Staged build and merged profile passed. No activation requested.")
            return

        # Rename the whole staging directory into a private rollback location. Both
        # bundles stay on the same volume and the dist command symlinks remain valid.
        require_idle()
        previous = Path(tempfile.mkdtemp(prefix="previous-", dir=root / ".build"))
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


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    try:
        promote(ROOT, PROFILE, parser.parse_args().check)
    except (OSError, RuntimeError, subprocess.CalledProcessError) as error:
        raise SystemExit(str(error))
