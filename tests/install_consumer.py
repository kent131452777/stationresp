#!/usr/bin/env python3
"""Compile a separate consumer against the actual Moon package, completely offline."""

import math
import re
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory
import zipfile

ROOT = Path(__file__).resolve().parents[1]


def run(command, cwd):
    result = subprocess.run(command, cwd=cwd, encoding="utf-8", errors="replace",
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=240)
    if result.returncode:
        raise RuntimeError(f"{' '.join(map(str, command))} failed\n{result.stdout}{result.stderr}")
    return result.stdout


def main():
    moon = shutil.which("moon")
    if not moon:
        raise SystemExit("Add the MoonBit toolchain to PATH.")
    xml = ROOT / ".mooncakes" / "Milky2018" / "xml"
    if not xml.is_dir():
        raise SystemExit("Run moon check in the source tree first to resolve Milky2018/xml.")
    manifest = (ROOT / "moon.mod").read_text(encoding="utf-8")
    name = re.search(r'^name = "([^"]+)"', manifest, re.M)[1]
    version = re.search(r'^version = "([^"]+)"', manifest, re.M)[1]

    with TemporaryDirectory(prefix="stationresp-consumer-") as tmp:
        work = Path(tmp)
        run([moon, "package", "--frozen", "--target-dir", str(work / "build")], ROOT)
        archives = list((work / "build" / "publish").glob("*.zip"))
        if len(archives) != 1:
            raise ValueError(f"expected one packaged module, found {archives}")
        package = work / "stationresp"
        with zipfile.ZipFile(archives[0]) as archive:
            archive.extractall(package)
        (work / "consumer").mkdir()
        shutil.copytree(ROOT / ".mooncakes", work / ".mooncakes")
        consumer = work / "consumer"
        (consumer / "moon.mod").write_text(
            f'name = "local/downstream"\nversion = "0.1.0"\nimport {{ "{name}@{version}", }}\n',
            encoding="utf-8",
        )
        (consumer / "moon.pkg").write_text(
            f'import {{ "{name}" @station, }}\npkgtype(kind: "executable")\n',
            encoding="utf-8",
        )
        shutil.copyfile(package / "examples" / "response" / "main.mbt", consumer / "main.mbt")
        run([moon, "work", "init", "stationresp", "consumer"], work)
        for target in ("js", "wasm-gc"):
            output = run([moon, "run", ".", "--target", target, "--frozen", "--deny-warn"], consumer)
            match = re.fullmatch(
                r"XX\.LAB\.00\.BHZ\s+response = ([-0-9.eE+]+) \+ \(([-0-9.eE+]+)\)i counts/\(m/s\)\s*",
                output,
            )
            if not match or not all(math.isclose(float(x), y, abs_tol=1e-12)
                                    for x, y in zip(match.groups(), (1, -1))):
                raise ValueError(f"unexpected consumer output on {target}: {output!r}")
            print(f"PASS {name}@{version} in an independent {target} consumer: H = 1 - i")


if __name__ == "__main__":
    main()
