"""Exercise trial activation without touching the actual profile, apps, or desktop."""

from io import StringIO
import json
import os
from pathlib import Path
import plistlib
import signal
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import promote_trial as trial


class OfflineTest(unittest.TestCase):
    def setUp(self):
        # Do not print simulated quit and launch instructions in the test log.
        output = patch("sys.stdout", new_callable=StringIO)
        self.addCleanup(output.stop)
        output.start()


class TrialTests(OfflineTest):
    def setUp(self):
        super().setUp()
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.stage = self.root / ".build/next"
        self.profile = self.root / "current.json5"
        self.current = self.root / "dist" / trial.APP
        self.candidate = self.stage / trial.APP
        self.current.mkdir(parents=True)
        self.candidate.mkdir(parents=True)
        (self.current / "version").write_text("v1")
        (self.candidate / "version").write_text("v2")
        for app, build in [(self.current, "12"), (self.candidate, "13")]:
            (app / "Contents").mkdir()
            (app / "Contents/Info.plist").write_bytes(plistlib.dumps({
                "CFBundleShortVersionString": "0.2.3", "CFBundleVersion": build
            }))
        self.base = "{\n  mode: 1,\n  // preserve this\n  key: 'T',\n}\n"
        self.profile.write_text(self.base)
        (self.stage / "source.json5").write_text(self.base)
        (self.stage / "airframe.json5").write_text(self.base.replace("mode: 1", "mode: 2"))
        for name in ("validate", "require_idle", "stop_previous", "launch"):
            mock = patch.object(trial, name)
            self.addCleanup(mock.stop)
            setattr(self, name, mock.start())

    def assert_original(self, expected):
        self.assertEqual(self.profile.read_text(), expected)
        self.assertEqual((self.current / "version").read_text(), "v1")
        self.assertEqual((self.candidate / "version").read_text(), "v2")

    def test_identifies_the_actual_candidate_even_if_both_versions_are_the_same(self):
        with patch("sys.stdout", new_callable=StringIO) as message:
            trial.promote(self.root, self.profile, check_only=True)
            self.assertIn("Staged update · Airframe 0.2.3 · build 13", message.getvalue())
        self.stage.rename(self.root / "inactive")
        with patch("sys.stdout", new_callable=StringIO) as message:
            trial.promote(self.root, self.profile, check_only=True)
            self.assertIn("Current trial (no staged update) · Airframe 0.2.3 · build 12", message.getvalue())
        self.stop_previous.assert_not_called()
        self.launch.assert_not_called()

    def test_check_validates_without_activating(self):
        trial.promote(self.root, self.profile, check_only=True)
        self.validate.assert_called_once()
        self.require_idle.assert_not_called()
        self.stop_previous.assert_not_called()
        self.launch.assert_not_called()
        self.assert_original(self.base)

    def test_restart_promotes_only_after_exit_and_opens_the_new_signed_path_once(self):
        def stop(root, candidate):
            self.validate.assert_called_once()
            self.assertEqual(root, self.root)
            self.assertEqual(candidate, self.candidate)
            self.assert_original(self.base)

            return self.root / "restore.json"

        def launch(current, restore):
            self.assertEqual(restore, self.root / "restore.json")
            self.require_idle.assert_called_once()
            self.assertEqual((current / "version").read_text(), "v2")
            self.assertIn("mode: 2", self.profile.read_text())

        self.stop_previous.side_effect = stop
        self.launch.side_effect = launch
        trial.promote(self.root, self.profile, restart=True)
        self.stop_previous.assert_called_once()
        self.launch.assert_called_once_with(self.current, self.root / "restore.json")

    def test_restart_without_a_staged_update_uses_the_installed_profile(self):
        self.stage.rename(self.root / "inactive")
        self.stop_previous.return_value = None
        trial.promote(self.root, self.profile, check_only=True)
        self.validate.assert_called_once_with(self.current)
        self.stop_previous.assert_not_called()
        self.launch.assert_not_called()
        trial.promote(self.root, self.profile, restart=True)
        self.stop_previous.assert_called_once_with(self.root, self.current)
        self.launch.assert_called_once_with(self.current, None)
        self.assertEqual(self.profile.read_text(), self.base)

    def test_interrupted_quit_does_not_promote_or_launch(self):
        self.stop_previous.side_effect = RuntimeError("timeout")
        with self.assertRaisesRegex(RuntimeError, "timeout"):
            trial.promote(self.root, self.profile, restart=True)
        self.launch.assert_not_called()
        self.assert_original(self.base)

    def test_edit_while_quitting_never_gets_overwritten(self):
        edited = self.base + "// saved while quitting\n"
        self.stop_previous.side_effect = lambda *_: self.profile.write_text(edited)
        with self.assertRaisesRegex(RuntimeError, "during validation"):
            trial.promote(self.root, self.profile, restart=True)
        self.launch.assert_not_called()
        self.assert_original(edited)

    def test_activation_preserves_user_edits_and_backs_up_prior_bundle(self):
        edited = self.base.replace("'T'", "'R'")
        self.profile.write_text(edited)
        trial.promote(self.root, self.profile)
        self.require_idle.assert_called_once()
        self.assertFalse(self.stage.exists())
        self.assertEqual((self.current / "version").read_text(), "v2")
        self.assertEqual(self.profile.read_text(), edited.replace("mode: 1", "mode: 2"))
        self.assertEqual(self.profile.stat().st_mode & 0o777, 0o600)
        previous, = (self.root / ".build").glob("previous-*")
        self.assertEqual((previous / trial.APP / "version").read_text(), "v1")
        self.assertEqual((previous / "airframe.json5").read_text(), edited)

    def test_running_manager_leaves_everything_untouched(self):
        self.require_idle.side_effect = RuntimeError("running")
        with self.assertRaisesRegex(RuntimeError, "running"):
            trial.promote(self.root, self.profile)
        self.assert_original(self.base)

    def test_conflicting_changes_stop_before_replacement(self):
        edited = self.base.replace("mode: 1", "mode: 3")
        self.profile.write_text(edited)
        with self.assertRaisesRegex(RuntimeError, "overlap"):
            trial.promote(self.root, self.profile, restart=True)
        self.stop_previous.assert_not_called()
        self.assert_original(edited)

    def test_profile_changed_during_validation(self):
        edited = self.base + "// saving\n"
        self.validate.side_effect = lambda *_: self.profile.write_text(edited)
        with self.assertRaisesRegex(RuntimeError, "during validation"):
            trial.promote(self.root, self.profile)
        self.assert_original(edited)

    def test_invalid_signature_or_profile_keeps_originals(self):
        self.validate.side_effect = RuntimeError("invalid")
        with self.assertRaisesRegex(RuntimeError, "invalid"):
            trial.promote(self.root, self.profile, restart=True)
        self.stop_previous.assert_not_called()
        self.launch.assert_not_called()
        self.assert_original(self.base)

    def test_late_disk_error_restores_both_bundles(self):
        with patch.object(Path, "replace", side_effect=OSError("disk full")):
            with self.assertRaisesRegex(OSError, "disk full"):
                trial.promote(self.root, self.profile)
        self.assert_original(self.base)


class RestartTests(OfflineTest):
    """A fake process table and signed-helper control port. No actual signals or launches."""

    def setUp(self):
        super().setUp()
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name) / "Testing with spaces"
        self.app = self.root / "dist/Airframe.app"
        self.processes = {}
        self.events = []
        self.control = trial.HELPER_ID + ".control"
        for target, replacement in [(subprocess, "run"), (os, "kill"), (Path, "home")]:
            mock = patch.object(target, replacement)
            self.addCleanup(mock.stop)
            setattr(self, "mock_" + replacement, mock.start())
        self.mock_run.side_effect = self.command
        self.mock_home.return_value = self.root

    def add_process(self, pid, name, bundle_id, uid=None):
        contents = self.root / f"{pid}.app/Contents"
        contents.mkdir(parents=True)
        (contents / "Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": bundle_id, "CFBundleExecutable": name}))
        self.processes[pid] = (os.getuid() if uid is None else uid, contents / "MacOS" / name)

    def command(self, args, **kwargs):
        if args[0] == "/usr/bin/pgrep":
            self.assertEqual(args[1:4], ["-u", str(os.getuid()), "-x"])
            output = "\n".join(str(pid) for pid, (_, exe) in self.processes.items() if exe.name == args[-1])
            return subprocess.CompletedProcess(args, 0 if output else 1, output)
        if args[0] == "/bin/ps":
            uid, path = self.processes[int(args[3])]
            return subprocess.CompletedProcess(args, 0, f" {uid} {path}\n")
        if args[1] == "--inventory":
            self.events.append("frames")
            args[2].write_text('{"frames":[]}')
        elif args[1] == "snapshot":
            self.events.append("desk")
            state = {"status": {"instance": "test", "role": "managing"},
                     "windows": [{"title": "private", "id": 9}]}
            return subprocess.CompletedProcess(args, 0, json.dumps(state))
        elif args[1] == "--check-config":
            self.assertEqual(list(args[2:4]), ["--trial", "--restore-layout"])
            self.assertNotIn("private", args[4].read_text())
            self.events.append("preflight")
        elif args[1] in ("identity", "quit"):
            self.assertEqual(args[0], self.app / "Contents/Helpers/AirframeCompanion.app/Contents/MacOS/aerospace-companion")
            if args[1] == "identity":
                return subprocess.CompletedProcess(args, 0, self.control)
            self.events.append("helper quit")
            self.processes.pop(23)
        else:
            self.fail(f"Unexpected command {args}")
        return subprocess.CompletedProcess(args, 0)

    def test_only_airframe_quits_and_titles_are_removed(self):
        self.add_process(22, trial.MANAGER, trial.BUNDLE)
        self.add_process(23, trial.HELPER, trial.HELPER_ID)
        self.add_process(24, trial.HELPER, "dev.aerospace-companion")

        def exit_manager(pid, sig):
            self.events.append("manager quit")
            self.processes.pop(pid)

        self.mock_kill.side_effect = exit_manager
        trial.stop_previous(self.root, self.app)
        self.mock_kill.assert_called_once_with(22, signal.SIGTERM)
        self.assertEqual(self.events, ["frames", "desk", "preflight", "manager quit", "helper quit"])
        self.assertEqual(list(self.processes), [24])
        backup, = self.root.rglob("desk.json")
        self.assertEqual(json.loads(backup.read_text())["windows"], [{"id": 9}])
        self.assertNotIn("private", (backup.parent / "restore.json").read_text())
        self.assertEqual(backup.parent.stat().st_mode & 0o777, 0o700)

    def test_no_running_copy_only_saves_frames(self):
        trial.stop_previous(self.root, self.app)
        self.assertEqual(self.events, ["frames"])
        self.mock_kill.assert_not_called()

    def test_stale_helper_without_manager_also_exits(self):
        self.add_process(23, trial.HELPER, trial.HELPER_ID)
        trial.stop_previous(self.root, self.app)
        self.assertEqual(self.events, ["frames", "helper quit"])
        self.mock_kill.assert_not_called()

    def test_rejects_an_unrelated_manager_or_foreign_uid(self):
        for pid, bundle_id, uid in [(25, "other.app", os.getuid()), (26, trial.BUNDLE, os.getuid() + 1)]:
            self.processes.clear()
            self.add_process(pid, trial.MANAGER, bundle_id, uid)
            with self.assertRaisesRegex(RuntimeError, "verify Airframe"):
                trial.stop_previous(self.root, self.app)
            self.mock_kill.assert_not_called()

    def test_unverified_companion_port_aborts_before_quitting_anything(self):
        self.add_process(22, trial.MANAGER, trial.BUNDLE)
        self.add_process(23, trial.HELPER, trial.HELPER_ID)
        self.control = "dev.aerospace-companion.control"
        with self.assertRaisesRegex(RuntimeError, "verify the bundled"):
            trial.stop_previous(self.root, self.app)
        self.mock_kill.assert_not_called()
        self.assertEqual(self.events, [])

    def test_exit_can_drop_the_executable_path_before_the_pid_disappears(self):
        self.add_process(22, trial.MANAGER, trial.BUNDLE)

        def exiting(pid, sig):
            self.processes[pid] = (os.getuid(), Path(trial.MANAGER))

        self.mock_kill.side_effect = exiting
        with patch.object(trial.time, "sleep", side_effect=lambda _: self.processes.pop(22)) as wait:
            trial.stop_previous(self.root, self.app)
            trial.require_idle()
        wait.assert_called_once()
        self.mock_kill.assert_called_once_with(22, signal.SIGTERM)

    def test_new_copy_during_quit_is_never_signalled_or_replaced(self):
        self.add_process(22, trial.MANAGER, trial.BUNDLE)

        def replaced(pid, sig):
            self.processes.pop(pid)
            self.add_process(26, trial.MANAGER, trial.BUNDLE)

        self.mock_kill.side_effect = replaced
        trial.stop_previous(self.root, self.app)
        with self.assertRaisesRegex(RuntimeError, "still running"):
            trial.require_idle()
        self.mock_kill.assert_called_once_with(22, signal.SIGTERM)

    def test_timeout_never_escalates_to_force_quit(self):
        self.add_process(22, trial.MANAGER, trial.BUNDLE)
        with patch.object(trial.time, "monotonic", side_effect=[0, 16]):
            with self.assertRaisesRegex(RuntimeError, "did not finish quitting"):
                trial.stop_previous(self.root, self.app)
        self.mock_kill.assert_called_once_with(22, signal.SIGTERM)

    def test_failure_to_validate_layout_keeps_current_manager(self):
        self.add_process(22, trial.MANAGER, trial.BUNDLE)
        def run(args, **kw):
            if args[1] == "--check-config":
                raise subprocess.CalledProcessError(2, args)
            return self.command(args, **kw)
        self.mock_run.side_effect = run
        with self.assertRaisesRegex(RuntimeError, "stayed open"):
            trial.stop_previous(self.root, self.app)
        self.mock_kill.assert_not_called()

    def test_inactive_preview_is_pinned_and_redacted(self):
        state = {"status": {"instance": "old", "capabilities": ["desk-preview"]},
                 "desks": {"active": "Home", "names": ["Home", "Work"]}, "windows": []}
        other = dict(state, desks={"active": "Work"}, windows=[{"title": "Secret"}])
        with patch.object(trial, "query_snapshot", return_value=other) as query:
            result = trial.restart_layout(self.app, state)
            query.assert_called_once_with(self.app, "--desk", "Work", "--json", "--instance", "old")
        self.assertEqual(len(result["desks"]), 2)
        self.assertNotIn("Secret", json.dumps(result))

    def test_atomic_snapshot_preferred_and_rejects_replaced_instance(self):
        state = {"status": {"instance": "old", "capabilities": ["trial-layout"]}}
        data = {"desks": [{"snapshot": {"status": {"instance": "new"}, "windows": []}}]}
        with patch.object(trial, "query_snapshot", return_value=data) as query:
            with self.assertRaisesRegex(RuntimeError, "No quit requested"):
                trial.restart_layout(self.app, state)
            query.assert_called_once_with(self.app, "--restart", "--json", "--instance", "old")

    def test_launch_waits_for_matching_native_windows_only(self):
        window = dict(id=14, nativeId=22, pid=3001, bundleId="test.app", workspace="Z")
        self.root.mkdir(parents=True, exist_ok=True)
        path = self.root / "restore.json"
        path.write_text(json.dumps({"desks": [{"snapshot": {"status": {"instance": "a"}, "windows": [window]}}]}))
        live = {"status": {"instance": "b", "role": "managing"}, "windows": [dict(window, id=1)]}
        self.mock_run.side_effect = None
        with patch.object(trial, "query_snapshot", return_value=live):
            trial.launch(self.app, path)
            self.mock_run.assert_called_once_with(["/usr/bin/open", self.app, "--args", "--trial", "--restore-layout", path], check=True)
            live["windows"][0]["workspace"] = "C"
            with self.assertRaisesRegex(RuntimeError, "did not return"):
                trial.wait_for_restore(self.app, path)
            live["windows"][0]["pid"] += 1
            trial.wait_for_restore(self.app, path)

    def test_launch_command_uses_the_supplied_bundle_and_trial_mode(self):
        self.mock_run.side_effect = None
        trial.launch(self.app)
        self.mock_run.assert_called_once_with(["/usr/bin/open", self.app, "--args", "--trial"], check=True)


if __name__ == "__main__":
    unittest.main()
