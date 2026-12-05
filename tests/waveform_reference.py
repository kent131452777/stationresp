#!/usr/bin/env python3
"""Compare corrected ANMO counts with an independent five-minute ground-velocity trace."""

import argparse
import csv
from datetime import datetime, timedelta
import gzip
import hashlib
import io
import json
import math
from pathlib import Path
import shutil
import struct
import subprocess
import sys
from tempfile import TemporaryDirectory

from reference_check import REFERENCE, ROOT


def read_vector(entry, count, dtype):
    data = gzip.decompress((REFERENCE / entry["file"]).read_bytes())
    if hashlib.sha256(data).hexdigest() != entry["sha256_uncompressed"]:
        raise ValueError(f"{entry['file']}: SHA-256 mismatch in uncompressed data")
    if len(data) != count * struct.calcsize(dtype):
        raise ValueError(f"{entry['file']}: expected {count} samples")
    return struct.unpack(f"<{count}{dtype}", data)


def timestamps(trace):
    step_ns = 1_000_000_000 // trace["sample_rate_hz"]
    records = trace.get("records", [trace])
    if sum(record["sample_count"] for record in records) != trace["sample_count"]:
        raise ValueError("record sample counts disagree with the trace length")
    for record in records:
        seconds, fraction = record["start_utc"][:-1].split(".")
        epoch = datetime.strptime(seconds, "%Y-%m-%dT%H:%M:%S")
        first_ns = int(fraction.ljust(9, "0"))
        for i in range(record["sample_count"]):
            elapsed, ns = divmod(first_ns + step_ns * i, 1_000_000_000)
            instant = epoch + timedelta(seconds=elapsed)
            yield f"{instant:%Y-%m-%dT%H:%M:%S}.{ns:09d}Z"


def write_counts(path, trace, counts):
    with path.open("w", encoding="utf-8", newline="") as file:
        csv_out = csv.writer(file, lineterminator="\n")
        csv_out.writerow(("source_id", "time_utc", "value"))
        for time, value in zip(timestamps(trace), counts):
            csv_out.writerow((trace["source_id"], time, value))


def numpy_velocity(trace, counts, xml):
    # Optional dependencies used only to regenerate the reference trace.
    import numpy as np
    import seismic_response as sr

    values = np.asarray(counts, dtype=np.float64)
    n = len(values)
    nfft = 1 << (2 * n - 1).bit_length()
    edge = math.floor(trace["taper_fraction"] * (n - 1))
    window = np.ones(n)
    if edge:
        ramp = np.sin(np.pi / 2 * np.arange(edge) / edge) ** 2
        window[:edge] = ramp
        window[-edge:] = ramp[::-1]
    spectrum = np.fft.rfft((values - values.mean()) * window, nfft)
    frequencies = np.fft.rfftfreq(nfft, 1 / trace["sample_rate_hz"])

    f1, f2, f3, f4 = trace["prefilter_hz"]
    keep = (frequencies > f1) & (frequencies < f4)
    keep[0] = keep[-1] = False
    f = frequencies[keep]
    weight = np.ones_like(f)
    low, high = f < f2, f > f3
    weight[low] = np.sin(np.pi / 2 * (f[low] - f1) / (f2 - f1)) ** 2
    weight[high] = np.cos(np.pi / 2 * (f[high] - f3) / (f4 - f3)) ** 2

    when = datetime.fromisoformat(trace["start_utc"].replace("Z", "+00:00"))
    channel = sr.select_channel(sr.read_response(xml), trace["source_id"], time=when)
    response = np.asarray(channel.evaluate(f.tolist(), unit="vel").values)
    corrected = np.zeros_like(spectrum)
    corrected[keep] = spectrum[keep] * weight / response
    return np.fft.irfft(corrected, nfft)[:n].astype("<f8").tobytes()


def compare_trace(output, trace, expected):
    records = csv.reader(io.StringIO(output), strict=True)
    header = ["source_id", "time_utc", "velocity_m_s"]
    if next(records, None) != header:
        raise ValueError(f"expected CSV header {','.join(header)}")
    rows = list(records)
    if len(rows) != len(expected):
        raise ValueError(f"expected {len(expected)} velocity samples, got {len(rows)}")
    peak = max(map(abs, expected))
    squared_error = 0.0
    worst_error = 0.0
    for i, (row, instant, reference) in enumerate(zip(rows, timestamps(trace), expected)):
        if len(row) != 3 or row[0] != trace["source_id"]:
            raise ValueError(f"sample {i}: expected three columns for {trace['source_id']}, got {row!r}")
        # UTC fractions can omit trailing zeros without changing the instant.
        supplied = row[1]
        if supplied != instant:
            second, dot, fraction = supplied.removesuffix("Z").partition(".")
            if (not supplied.endswith("Z") or not dot or not fraction.isdigit()
                    or not 1 <= len(fraction) <= 9 or f"{second}.{fraction:0<9}Z" != instant):
                raise ValueError(f"sample {i}: expected {instant}, got {supplied}")
        actual = float(row[2])
        if not math.isfinite(actual):
            raise ValueError(f"sample {i} at {instant}: non-finite velocity {actual}")
        error = abs(actual - reference)
        limit = 1e-10 * peak + 1e-8 * abs(reference)
        if error > limit:
            raise ValueError(f"sample {i} at {instant}: {actual:.12g} vs {reference:.12g} m/s, "
                             f"absolute error {error:.3g} exceeds {limit:.3g} m/s")
        worst_error = max(worst_error, error)
        squared_error += error ** 2
    rms = math.sqrt(squared_error / len(rows))
    print(f"PASS {trace['source_id']}  {len(rows)} samples and timestamps  "
          f"max error {worst_error:.3g} m/s  RMS error {rms:.3g} m/s  peak {peak:.6g} m/s")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, default=ROOT / "bin" / "stationresp.cjs")
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--write-counts", metavar="CSV", type=Path,
                       help="export the archived counts and nanosecond timestamps to CSV")
    modes.add_argument("--write-oracle", metavar="F64LE.GZ", type=Path,
                       help="recompute the reference using NumPy and seismic-response")
    args = parser.parse_args()
    try:
        trace = json.loads((REFERENCE / "waveform.json").read_text(encoding="utf-8"))
        counts = read_vector(trace["counts"], trace["sample_count"], "i")
        if args.write_counts:
            write_counts(args.write_counts, trace, counts)
            print(f"Wrote {len(counts)} samples to {args.write_counts}.")
            return

        xml = REFERENCE / trace["stationxml"]["file"]
        if hashlib.sha256(xml.read_bytes()).hexdigest() != trace["stationxml"]["sha256"]:
            raise ValueError(f"{xml.name}: station metadata changed since the waveform reference was computed")
        if args.write_oracle:
            data = numpy_velocity(trace, counts, xml)
            args.write_oracle.write_bytes(gzip.compress(data, compresslevel=9, mtime=0))
            print(f"Wrote {len(data) // 8} velocities. Uncompressed SHA-256 {hashlib.sha256(data).hexdigest()}")
            return

        expected = read_vector(trace["velocity"], trace["sample_count"], "d")
        node = shutil.which("node")
        if not node or not args.cli.is_file():
            raise ValueError("put node on PATH and supply the JavaScript entry point with --cli")
        with TemporaryDirectory() as temp:
            path = Path(temp) / "counts.csv"
            write_counts(path, trace, counts)
            command = [node, str(args.cli.resolve()), "correct-wave", str(xml), "--input", str(path),
                       "--unit", "velocity", "--band", ",".join(map(str, trace["prefilter_hz"]))]
            result = subprocess.run(command, capture_output=True, text=True, encoding="utf-8", timeout=120)
        if result.returncode:
            raise ValueError(f"CLI exited {result.returncode}: {result.stderr.strip()}")
        compare_trace(result.stdout, trace, expected)
    except (OSError, EOFError, ValueError, KeyError, csv.Error, ImportError, subprocess.TimeoutExpired) as exc:
        parser.exit(1, f"Waveform reference check failed: {exc}\n")


if __name__ == "__main__":
    sys.exit(main())
