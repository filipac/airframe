"""Exercise trial activation without touching the actual profile, apps, or desktop."""

from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import promote_trial as trial


class TrialTests(unittest.TestCase):
    def setUp(self):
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
        self.base = "{\n  mode: 1,\n  // preserve this\n  key: 'T',\n}\n"
        self.profile.write_text(self.base)
        (self.stage / "source.json5").write_text(self.base)
        (self.stage / "airframe.json5").write_text(self.base.replace("mode: 1", "mode: 2"))
        for name in ("validate", "require_idle"):
            mock = patch.object(trial, name)
            self.addCleanup(mock.stop)
            setattr(self, name, mock.start())

    def assert_original(self, expected):
        self.assertEqual(self.profile.read_text(), expected)
        self.assertEqual((self.current / "version").read_text(), "v1")
        self.assertEqual((self.candidate / "version").read_text(), "v2")

    def test_check_validates_without_activating(self):
        trial.promote(self.root, self.profile, check_only=True)
        self.validate.assert_called_once()
        self.require_idle.assert_not_called()
        self.assert_original(self.base)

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
            trial.promote(self.root, self.profile)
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
            trial.promote(self.root, self.profile)
        self.assert_original(self.base)

    def test_late_disk_error_restores_both_bundles(self):
        with patch.object(Path, "replace", side_effect=OSError("disk full")):
            with self.assertRaisesRegex(OSError, "disk full"):
                trial.promote(self.root, self.profile)
        self.assert_original(self.base)


if __name__ == "__main__":
    unittest.main()
