"""Run CLI file operations on real APFS volumes with both case behaviours."""
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
from tempfile import mkdtemp
import time

ROOT = Path(__file__).resolve().parents[1]

def attached_image(image):
    state = subprocess.run(["hdiutil", "info", "-plist"], check=True, capture_output=True)
    matches = [item for item in plistlib.loads(state.stdout).get("images", [])
               if Path(item["image-path"]).resolve() == image.resolve()]
    if len(matches) > 1:
        raise ValueError("Ambiguous test image attachment")
    return matches[0] if matches else None


def detach_image(image, device):
    # Detach can unmount the volume and still report its device busy. The mount
    # path is then gone, so retry by the whole device returned by attach.
    for attempt in range(9):
        state = attached_image(image)
        if not state:
            return
        devices = [entity.get("dev-entry") for entity in state["system-entities"]]
        if device not in devices:
            raise ValueError("Test image device identity changed")
        command = ["hdiutil", "detach"] + (["-force"] if attempt else []) + [device]
        subprocess.run(command)
        # Give Disk Arbitration time to finish before rechecking the exact
        # image/device mapping. Persistent attachment remains a test failure.
        if attempt < 8:
            time.sleep(min(0.5 * 2**attempt, 4))
    if attached_image(image):
        raise ValueError("Test image remains attached")


def main():
    if sys.platform != "darwin":
        raise SystemExit("Run this check on macOS")
    # Do not recursively clean a directory that might contain a still-mounted
    # image on failure. Hosted runners reclaim the diagnostic directory.
    base = Path(mkdtemp(prefix="stationresp-apfs-"))
    for sensitive in (False, True):
        fs = "Case-sensitive APFS" if sensitive else "APFS"
        image = base / ("sensitive.dmg" if sensitive else "insensitive.dmg")
        mount = base / ("Sensitive Volume" if sensitive else "Insensitive Volume")
        mount.mkdir()
        subprocess.run(["hdiutil", "create", "-size", "256m", "-fs", fs,
                        "-volname", "StationResp", str(image)], check=True)
        attached = subprocess.run(["hdiutil", "attach", str(image), "-nobrowse", "-mountpoint", str(mount), "-plist"],
                                  check=True, capture_output=True)
        entities = plistlib.loads(attached.stdout)["system-entities"]
        device = entities[0]["dev-entry"]
        if not re.fullmatch(r"/dev/disk\d+", device):
            raise ValueError("Expected attach to report its whole disk device")
        try:
            env = {**os.environ, "STATIONRESP_TEST_TMPDIR": str(mount),
                   "STATIONRESP_CASE_SENSITIVE": "1" if sensitive else "0"}
            subprocess.run([shutil.which("node"), "--test", "tests/cli.test.cjs"],
                           cwd=ROOT, env=env, check=True, timeout=240)
        finally:
            detach_image(image, device)
        image.unlink()
        if mount.exists():
            mount.rmdir()
        print(f"PASS real {fs} volume")
    base.rmdir()


if __name__ == "__main__":
    main()
