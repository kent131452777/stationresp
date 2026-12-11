"""Run CLI file operations on real APFS volumes with both case behaviours."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
if sys.platform != "darwin":
    raise SystemExit("Run this check on macOS")

with TemporaryDirectory(prefix="stationresp-apfs-") as tmp:
    base = Path(tmp)
    for sensitive in (False, True):
        fs = "Case-sensitive APFS" if sensitive else "APFS"
        image = base / ("sensitive.dmg" if sensitive else "insensitive.dmg")
        mount = base / ("Sensitive Volume" if sensitive else "Insensitive Volume")
        mount.mkdir()
        subprocess.run(["hdiutil", "create", "-size", "256m", "-fs", fs,
                        "-volname", "StationResp", str(image)], check=True)
        subprocess.run(["hdiutil", "attach", str(image), "-nobrowse", "-mountpoint", str(mount)], check=True)
        try:
            env = {**os.environ, "STATIONRESP_TEST_TMPDIR": str(mount),
                   "STATIONRESP_CASE_SENSITIVE": "1" if sensitive else "0"}
            subprocess.run([shutil.which("node"), "--test", "tests/cli.test.cjs"],
                           cwd=ROOT, env=env, check=True, timeout=240)
        finally:
            detached = subprocess.run(["hdiutil", "detach", str(mount)])
            if detached.returncode:
                # All test processes have exited. macOS may still hold a system
                # handle on this disposable, test-owned image; never target any
                # user volume or recursively delete a still-mounted directory.
                subprocess.run(["hdiutil", "detach", "-force", str(mount)], check=True)
        print(f"PASS real {fs} volume")
