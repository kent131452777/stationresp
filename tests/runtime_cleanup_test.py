"""Regress the system-lock failures observed on Windows ARM and APFS runners."""
from pathlib import Path
import tempfile
import unittest
from unittest.mock import call, patch

import macos_filesystems as mac
from runtime_cleanup import RetryingTemporaryDirectory


class CleanupTests(unittest.TestCase):
    def test_transient_windows_lock_is_retried(self):
        error = PermissionError("executable is still in use")
        error.winerror = 32
        candidate = RetryingTemporaryDirectory()
        (Path(candidate.name) / "program.exe").write_bytes(b"test fixture")
        cleanup = tempfile.TemporaryDirectory.cleanup
        locked = True

        def finish(instance):
            nonlocal locked
            if locked:
                locked = False
                raise error
            cleanup(instance)

        try:
            with patch.object(tempfile.TemporaryDirectory, "cleanup", finish), patch("runtime_cleanup.time.sleep"):
                candidate.__exit__(None, None, None)
            self.assertFalse(Path(candidate.name).exists())
        finally:
            cleanup(candidate)

    def test_persistent_windows_lock_is_reported(self):
        error = PermissionError("persistent lock")
        error.winerror = 32
        with RetryingTemporaryDirectory() as directory:
            candidate = RetryingTemporaryDirectory(dir=directory)
            with patch.object(tempfile.TemporaryDirectory, "cleanup", side_effect=error), patch("runtime_cleanup.time.sleep"):
                with self.assertRaises(PermissionError):
                    candidate.cleanup()
            candidate.cleanup()

    def test_access_denied_is_not_retried(self):
        error = PermissionError("wrong permissions")
        error.winerror = 5
        candidate = RetryingTemporaryDirectory()
        try:
            with patch.object(tempfile.TemporaryDirectory, "cleanup", side_effect=error), patch("runtime_cleanup.time.sleep") as delay:
                with self.assertRaises(PermissionError):
                    candidate.cleanup()
                delay.assert_not_called()
        finally:
            candidate.cleanup()

    def test_apfs_busy_device_eventually_detaches(self):
        busy = {"system-entities": [{"dev-entry": "/dev/disk5"}]}
        with patch.object(mac, "attached_image", side_effect=[busy, busy, busy, busy, None]), patch.object(mac.subprocess, "run") as run, patch.object(mac.time, "sleep"):
            mac.detach_image(Path("fixture.dmg"), "/dev/disk5")
            self.assertIn(call(["hdiutil", "detach", "-force", "/dev/disk5"]), run.call_args_list)

    def test_apfs_changed_device_is_never_forced(self):
        wrong = {"system-entities": [{"dev-entry": "/dev/disk8"}]}
        with patch.object(mac, "attached_image", return_value=wrong), patch.object(mac.subprocess, "run") as run, patch.object(mac.time, "sleep"):
            with self.assertRaisesRegex(ValueError, "identity changed"):
                mac.detach_image(Path("fixture.dmg"), "/dev/disk5")
            run.assert_not_called()

    def test_apfs_persistent_attachment_is_reported(self):
        busy = {"system-entities": [{"dev-entry": "/dev/disk5"}]}
        with patch.object(mac, "attached_image", return_value=busy), patch.object(mac.subprocess, "run"), patch.object(mac.time, "sleep"):
            with self.assertRaisesRegex(ValueError, "remains attached"):
                mac.detach_image(Path("fixture.dmg"), "/dev/disk5")


if __name__ == "__main__":
    unittest.main()
