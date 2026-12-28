#!/usr/bin/env python3
"""Verify CI's actual compiler, bundled core and distributed license notices."""

import os
from pathlib import Path
import re
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]


def main():
    compiler = shutil.which("moonc")
    if not compiler:
        raise RuntimeError("moonc is required")
    home = Path(os.environ.get("MOON_HOME") or Path(compiler).resolve().parents[1])
    core = home / "lib/core"
    version = subprocess.check_output([compiler, "-v"], encoding="utf-8", stderr=subprocess.STDOUT).strip()
    expected = os.environ["STATIONRESP_MOON_VERSION"]
    if version.split()[0].lstrip("v") != expected:
        raise RuntimeError(f"expected moonc {expected}, got {version}")
    if not re.search(rf'^version\s*=\s*"{re.escape(expected)}"\s*$',
                     (core / "moon.mod").read_text(encoding="utf-8"), re.M):
        raise RuntimeError(f"{core} must match moonc {expected}")
    print(f"PASS moonc and moonbitlang/core {expected}")
    for name, dependency in [("moonbit-core", core),
                             ("xml", ROOT / ".mooncakes/Milky2018/xml"),
                             ("steimpack", ROOT / ".mooncakes/kent131452777/steimpack")]:
        for filename in ("LICENSE", "NOTICE"):
            source = dependency / filename
            bundled = ROOT / "third_party" / name / filename
            if filename == "NOTICE" and not source.exists() and not bundled.exists():
                continue
            if source.read_text(encoding="utf-8") != bundled.read_text(encoding="utf-8"):
                raise ValueError(f"refresh {bundled} from {source}")
            print(f"PASS {name}/{filename}")


if __name__ == "__main__":
    main()
