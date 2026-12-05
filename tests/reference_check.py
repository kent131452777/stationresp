#!/usr/bin/env python3
"""Compare the public CLI against pinned EarthScope evalresp FAP tables offline."""

import argparse
import cmath
import csv
import hashlib
import io
import json
import math
from pathlib import Path
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
REFERENCE = ROOT / "tests" / "reference"
HEADER = ["frequency_hz", "real", "imaginary", "amplitude", "phase_deg"]
# The service prints frequencies, amplitudes and phases to seven significant digits.
LIMITS = (("relative amplitude", 3e-6), ("phase (deg)", 2e-4), ("relative complex", 6e-6))


def parse_fap(text, name):
    points = []
    for number, line in enumerate(text.splitlines(), 1):
        try:
            frequency, amplitude, phase = map(float, line.split())
        except ValueError as exc:
            raise ValueError(f"{name}, line {number}: expected frequency, amplitude and phase") from exc
        if not all(map(math.isfinite, (frequency, amplitude, phase))) or amplitude <= 0:
            raise ValueError(f"{name}, line {number}: invalid amplitude, frequency or phase")
        if frequency <= (points[-1][0] if points else 0):
            raise ValueError(f"{name}, line {number}: expected an increasing positive frequency")
        points.append((frequency, amplitude, phase))
    if not points:
        raise ValueError(f"{name}: empty FAP table")
    return points


def verify_files(directory, manifest):
    needed = {name for case in manifest["cases"] for name in (case["xml"], *case["units"].values())}
    if not needed or not all(case["units"] for case in manifest["cases"]):
        raise ValueError("manifest contains no reference curves for a channel")
    if needed != set(manifest["files"]):
        raise ValueError("file inventory differs from the files referenced by the test cases")
    for name, source in manifest["files"].items():
        digest = hashlib.sha256((directory / name).read_bytes()).hexdigest()
        if digest != source["sha256"]:
            raise ValueError(f"{name}: SHA-256 mismatch, got {digest}, expected {source['sha256']}")


def compare_csv(output, expected):
    reader = csv.reader(io.StringIO(output), strict=True)
    header = next(reader, None)
    if header != HEADER:
        raise ValueError(f"expected CSV header {','.join(HEADER)}, got {header!r}")
    records = list(reader)
    if len(records) != len(expected):
        raise ValueError(f"expected {len(expected)} frequency rows, got {len(records)}")

    errors = []
    for row_number, (record, point) in enumerate(zip(records, expected), 2):
        try:
            frequency, real, imaginary, amplitude, phase = map(float, record)
        except ValueError as exc:
            raise ValueError(f"CSV row {row_number}: expected five numeric columns, got {record!r}") from exc
        if not all(map(math.isfinite, (frequency, real, imaginary, amplitude, phase))):
            raise ValueError(f"CSV row {row_number}: non-finite output {record!r}")
        ref_frequency, ref_amplitude, ref_phase = point
        if not math.isclose(frequency, ref_frequency, rel_tol=1e-10):
            raise ValueError(f"CSV row {row_number}: expected {ref_frequency:g} Hz, got {frequency:g} Hz")

        ref_complex = cmath.rect(ref_amplitude, math.radians(ref_phase))
        errors.append((
            abs(amplitude - ref_amplitude) / ref_amplitude,
            abs(math.remainder(phase - ref_phase, 360.0)),
            abs(complex(real, imaginary) - ref_complex) / ref_amplitude,
            ref_frequency,
        ))

    peaks = []
    failures = []
    for index, (name, limit) in enumerate(LIMITS):
        worst = max(errors, key=lambda error: error[index])
        error = worst[index]
        peaks.append(error)
        if error > limit:
            failures.append(f"{name} error {error:.8g} at {worst[-1]:g} Hz exceeds {limit:g}")
    if failures:
        raise ValueError("\n  ".join(failures))
    return peaks


def run_curve(node, cli, directory, case, unit, fap):
    points = parse_fap((directory / fap).read_text(encoding="ascii"), fap)
    command = [node, str(cli), "eval", str(directory / case["xml"]),
               "--id", case["id"], "--time", case["time"],
               "--frequencies", ",".join(str(point[0]) for point in points), "--unit", unit]
    result = subprocess.run(command, capture_output=True, text=True, encoding="utf-8", timeout=60)
    if result.returncode:
        message = result.stderr.strip() or result.stdout.strip() or "no diagnostic output"
        raise ValueError(f"CLI exited {result.returncode}: {message}")
    return len(points), compare_csv(result.stdout, points)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, default=ROOT / "bin" / "stationresp.cjs",
                        help="path to the JavaScript CLI (default: bin/stationresp.cjs)")
    parser.add_argument("--reference-dir", type=Path, default=REFERENCE,
                        help="directory containing the fixtures and manifest.json")
    args = parser.parse_args()
    node = shutil.which("node")
    if not node:
        parser.exit(1, "Node.js is required to run the stationresp CLI. Put node on PATH.\n")
    cli = args.cli.resolve()
    if not cli.is_file():
        parser.exit(1, f"CLI entry point missing at {cli}. Supply its location with --cli.\n")

    directory = args.reference_dir.resolve()
    try:
        manifest = json.loads((directory / "manifest.json").read_text(encoding="utf-8"))
        verify_files(directory, manifest)
    except (OSError, ValueError, KeyError) as exc:
        parser.exit(1, f"Reference snapshot error: {exc}\n")

    checks = passed = total_points = 0
    for case in manifest["cases"]:
        for unit, fap in case["units"].items():
            checks += 1
            label = f"{case['id']} {case['time']} {unit}"
            try:
                count, (amplitude, phase, spectrum) = run_curve(node, cli, directory, case, unit, fap)
            except (OSError, ValueError, csv.Error, subprocess.TimeoutExpired) as exc:
                print(f"FAIL {label} ({fap})\n  {exc}", file=sys.stderr)
                continue
            print(f"PASS {label}  {count} points  max errors  amplitude {amplitude:.2g}"
                  f"  phase {phase:.2g} deg  complex {spectrum:.2g}")
            passed += 1
            total_points += count
    print(f"{passed}/{checks} curves passed, {total_points} frequency rows verified.")
    return int(passed != checks)


if __name__ == "__main__":
    sys.exit(main())
