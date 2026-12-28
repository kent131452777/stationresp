#!/usr/bin/env python3
"""Run the README's MoonBit example against the independent Maule reference."""

import json
import math
import shutil
import subprocess

from mseed_reference import iso_ns
from reference_check import ROOT
from zne_reference import FIXTURES, checked_raw, reference_rows


def main():
    moon = shutil.which("moon")
    if not moon:
        raise RuntimeError("moon is required")
    manifest = json.loads((FIXTURES / "manifest.json").read_text(encoding="utf-8"))
    checked_raw(manifest["archive"])
    checked_raw(manifest["stationxml"])
    samples = reference_rows(manifest["cases"]["full"])
    instant, _, n, e = max(samples, key=lambda s: math.hypot(s[2], s[3]))
    for target in ("js", "wasm-gc", "wasm", "native"):
        output = subprocess.check_output(
            [moon, "run", "examples/maule", "--target", target, "--deny-warn", "--frozen"],
            cwd=ROOT, encoding="utf-8", timeout=240,
        )
        fields = dict(line.split(" = ", 1) for line in output.splitlines())
        if (int(fields["samples"]) != len(samples) or fields["peak_utc"] != iso_ns(instant)
                or not math.isclose(float(fields["horizontal_m_s"]), math.hypot(n, e), rel_tol=1e-8)
                or not math.isclose(float(fields["azimuth_deg"]), math.degrees(math.atan2(e, n)) % 360,
                                    abs_tol=1e-7, rel_tol=0)):
            raise ValueError(f"{target} disagrees with the independent peak: {fields}")
        print(f"PASS Maule on {target}: {fields}")


if __name__ == "__main__":
    main()
