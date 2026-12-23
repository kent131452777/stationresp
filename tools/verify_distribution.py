"""CI entry point: build an archive, reuse a CI artifact or download a public release."""
import hashlib
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys
from urllib.request import urlopen

ROOT = Path(__file__).resolve().parents[1]
version = re.search(r'^version\s*=\s*"([^"]+)"', (ROOT / "moon.mod").read_text(), re.M)[1]
system = {"win32": "windows", "darwin": "macos", "linux": "linux"}[sys.platform]
arch = {"amd64": "x64", "x86_64": "x64", "arm64": "arm64", "aarch64": "arm64"}[platform.machine().lower()]
if (os.environ.get("STATIONRESP_EXPECT_PLATFORM", system) != system or
        os.environ.get("STATIONRESP_EXPECT_ARCH", arch) != arch):
    raise ValueError("Python platform/architecture does not match the requested artifact")
name = f"stationresp-v{version}-{system}-{arch}"
archive = ROOT / "dist" / (name + (".zip" if system == "windows" else ".tar.gz"))
tag = os.environ.get("STATIONRESP_RELEASE_TAG")
reuse = os.environ.get("STATIONRESP_REUSE_ARCHIVE") == "1"
if tag:
    if tag != "v" + version:
        raise ValueError("Check out the release tag being verified")
    base = f"https://github.com/kent131452777/stationresp/releases/download/{tag}/"
    with urlopen(base + "SHA256SUMS", timeout=60) as response:
        sums = dict(line.split("  ", 1)[::-1] for line in response.read().decode("ascii").splitlines())
    archive.parent.mkdir(exist_ok=True)
    with urlopen(base + archive.name, timeout=120) as response, archive.open("xb") as output:
        shutil.copyfileobj(response, output)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != sums[archive.name]:
        raise ValueError("Public archive checksum differs from SHA256SUMS")
elif reuse:
    if not archive.is_file():
        raise FileNotFoundError(f"Expected the original build in {archive}")
else:
    subprocess.run([shutil.which("node"), str(ROOT / "tools/build-executable.cjs")], check=True)
    subprocess.run([sys.executable, str(ROOT / "tools/package_executable.py"), str(archive.parent / name)], check=True)
subprocess.run([sys.executable, str(ROOT / "tests/distribution_check.py"), str(archive)], check=True)
if sys.platform == "darwin":
    executable = ROOT / "dist" / name / "stationresp"
    # The first check removes its temporary extraction. Reopen the same
    # archive to run both volume suites without relying on a build tree.
    if tag or reuse:
        import tarfile
        executable.parent.mkdir()
        with tarfile.open(archive) as source:
            member = source.getmember("stationresp")
            if not member.isfile():
                raise ValueError("Expected a regular executable")
            source.extract(member, executable.parent, filter="data")
    env = {**os.environ, "STATIONRESP_EXECUTABLE": str(executable)}
    subprocess.run([sys.executable, str(ROOT / "tests/macos_filesystems.py")], env=env, check=True)
if os.environ.get("GITHUB_OUTPUT"):
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
        output.write(f"archive={archive.as_posix()}\n")
