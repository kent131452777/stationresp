"""Unpack the actual release archive and run all CLI/scientific checks on its executable."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys
import tarfile
import zipfile

from runtime_cleanup import RetryingTemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    args = parser.parse_args()
    node = shutil.which("node")
    if not node:
        raise ValueError("The test driver needs Node.js; the tested executable does not")
    exe_name = "stationresp.exe" if sys.platform == "win32" else "stationresp"
    expected = {exe_name, "build-info.json", "LICENSES.txt", "README.md"}
    with RetryingTemporaryDirectory(prefix="stationresp 下载 测试 ") as tmp:
        extracted = Path(tmp) / "解压"
        extracted.mkdir()
        if args.archive.suffix == ".zip":
            with zipfile.ZipFile(args.archive) as archive:
                assert set(archive.namelist()) == expected and len(archive.namelist()) == 4
                archive.extractall(extracted)
        else:
            with tarfile.open(args.archive) as archive:
                members = archive.getmembers()
                assert {m.name for m in members} == expected and len(members) == 4
                assert all(m.isfile() for m in members)
                archive.extractall(extracted, filter="data")
        info = json.loads((extracted / "build-info.json").read_text(encoding="utf-8"))
        version = re.search(r'^version\s*=\s*"([^"]+)"', (ROOT / "moon.mod").read_text(), re.M)[1]
        architecture = {"amd64": "x64", "x86_64": "x64", "arm64": "arm64", "aarch64": "arm64"}[platform.machine().lower()]
        assert info["platform"] == {"win32": "windows", "linux": "linux", "darwin": "macos"}[sys.platform]
        assert info["architecture"] == architecture and info["version"] == version
        assert info["runtime"] == "Node.js 26.15.0" and info["executable"] == exe_name
        if sys.platform == "linux":
            dependencies = subprocess.run(["ldd", str(extracted / exe_name)], check=True,
                                          capture_output=True, text=True)
            print(dependencies.stdout, flush=True)
            assert "not found" not in dependencies.stdout, "Missing system shared library"
        digest = lambda file: hashlib.sha256(file.read_bytes()).hexdigest()
        assert digest(extracted / exe_name) == info["sha256"]
        assert digest(extracted / "LICENSES.txt") == info["licenses_sha256"]
        assert digest(ROOT / "bin/stationresp.cjs") == info["cli_sha256"]
        if sys.platform != "win32":
            assert (extracted / exe_name).stat().st_mode & 0o111, "Archive lost executable permission"
        isolated = Path(tmp) / "只有 程序"
        isolated.mkdir()
        executable = isolated / ("地震 StationResp.exe" if sys.platform == "win32" else "地震 StationResp")
        shutil.copy2(extracted / exe_name, executable)
        env = {**os.environ, "STATIONRESP_EXECUTABLE": str(executable)}
        offline = {k: v for k, v in env.items() if k.upper() != "PATH"}
        offline.update(PATH="", NODE_OPTIONS="--stationresp-must-ignore-node-options")
        for option, expected_text in [("--version", version + "\n"),
                                      ("--licenses", (extracted / "LICENSES.txt").read_text(encoding="utf-8"))]:
            result = subprocess.run([executable, option], env=offline, capture_output=True,
                                    text=True, encoding="utf-8", timeout=60, check=True)
            assert result.stdout == expected_text and not result.stderr
        subprocess.run([node, "--test", "tests/cli.test.cjs"], cwd=ROOT, env=env, check=True, timeout=240)
        for test in ("reference_check", "waveform_reference", "mseed_reference", "zne_reference",
                     "archive_reference", "sac_reference", "context_reference", "inspection_reference",
                     "zne_archive_reference", "multifile_reference"):
            subprocess.run([sys.executable, str(ROOT / "tests" / (test + ".py"))],
                           cwd=ROOT, env=offline, check=True, timeout=240)
        print(f"PASS unpacked {info['name']}: Unicode paths, empty PATH, embedded licenses, CLI and ten scientific checks")


if __name__ == "__main__":
    main()
