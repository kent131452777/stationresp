"""Bounded cleanup for test executables briefly retained by Windows."""
import tempfile
import time


class RetryingTemporaryDirectory(tempfile.TemporaryDirectory):
    def cleanup(self):
        for attempt in range(8):
            try:
                return super().cleanup()
            except PermissionError as error:
                # A completed executable can remain locked while Windows scans
                # it. Do not hide access-denied errors or a persistent lock.
                if getattr(error, "winerror", None) not in (32, 33) or attempt == 7:
                    raise
                time.sleep(min(0.25 * 2**attempt, 2))
