#!/usr/bin/env python3
"""Run the README's MoonBit example against the independent Maule reference."""

import json
import math
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

from mseed_reference import iso_ns
from reference_check import ROOT
from zne_reference import FIXTURES, checked_raw, reference_rows


def main():
    moon = shutil.which("moon")
    formatter = shutil.which("moonfmt")
    if not moon or not formatter:
        raise RuntimeError("moon and moonfmt are required")
    manifest = json.loads((FIXTURES / "manifest.json").read_text(encoding="utf-8"))
    checked_raw(manifest["archive"])
    checked_raw(manifest["stationxml"])
    # Registry checks run without dev_build. The two portable inputs ship
    # with the example, and must be reproducible from the credited originals.
    with TemporaryDirectory() as work:
        for kind, symbol, key, name in (("--binary", "waveform", "archive", "waveform"),
                                        ("--text", "station_xml", "stationxml", "inventory")):
            source = FIXTURES / manifest[key]["file"]
            generated = ROOT / "examples/maule" / (name + ".generated.mbt")
            output = Path(work) / generated.name
            subprocess.run([moon, "tool", "embed", kind, "--name", symbol,
                            "-i", source, "-o", output], cwd=ROOT, check=True, timeout=60)
            subprocess.run([formatter, "-w", output], cwd=ROOT, check=True, timeout=60)
            if generated.read_text(encoding="utf-8") != output.read_text(encoding="utf-8"):
                raise ValueError(f"regenerate {generated} from {source} with moon tool embed")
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
