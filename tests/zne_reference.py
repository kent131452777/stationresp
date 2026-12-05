#!/usr/bin/env python3
"""Check StationResp's three-component velocities against the Maule earthquake recording."""

import argparse
from collections import defaultdict
import csv
import gzip
import hashlib
import io
import json
import math
from pathlib import Path
import shutil
import struct
import subprocess

from mseed_reference import iso_ns
from reference_check import REFERENCE, ROOT
from waveform_reference import numpy_velocity


FIXTURES = REFERENCE / "zne"
SAMPLE = struct.Struct("<qddd")  # Unix nanoseconds, up, north, east (m/s)
HEADER = ["time_utc", "up_m_s", "north_m_s", "east_m_s"]


def checked_raw(entry):
    data = (FIXTURES / entry["file"]).read_bytes()
    if hashlib.sha256(data).hexdigest() != entry["sha256"]:
        raise ValueError(f"{entry['file']}: source SHA-256 mismatch")
    return data


def case_bytes(archive, case):
    if "record_indexes" not in case:
        return archive
    # These upstream miniSEED 2 records are all 512 bytes. Preserve their headers and data.
    return b"".join(archive[i * 512:(i + 1) * 512] for i in case["record_indexes"])


def make_oracle(manifest, case, archive, xml):
    """Decode each sensor's clock, calibrate common raw samples and orient them with ObsPy."""
    import numpy as np
    from obspy import UTCDateTime, read_inventory
    from obspy.signal.rotate import rotate2zne
    from pymseed import MS3Record, sample_time

    rate = manifest["sample_rate_hz"]
    by_source = defaultdict(list)
    for record in MS3Record.from_buffer(case_bytes(archive, case), unpack_data=True):
        if (record.formatversion, record.reclen, record.encoding, record.samprate) != (2, 512, 11, rate):
            raise ValueError("unexpected record format, length, encoding or sample rate")
        clock = np.array([sample_time(record.starttime, i, rate) for i in range(record.samplecnt)])
        by_source[record.sourceid].append((clock, np.array(record.datasamples, dtype="<i4")))

    channels = sorted(manifest["channels"])
    traces = []
    lower = UTCDateTime(manifest["window"]["from"]).ns
    upper = UTCDateTime(manifest["window"]["until"]).ns
    for name in channels:
        metadata = manifest["channels"][name]
        records = sorted(by_source.pop(metadata["source_id"]), key=lambda pair: pair[0][0])
        clock = np.concatenate([times for times, _ in records])
        counts = np.concatenate([values for _, values in records])
        if not lower <= clock[0] <= clock[-1] < upper:
            raise ValueError(f"{name}: acquisition falls outside the reference window")
        if "record_indexes" not in case:
            checksum = hashlib.sha256(counts.astype("<i4").tobytes()).hexdigest()
            if len(records) != metadata["records"] or checksum != metadata["counts_sha256_i32le"]:
                raise ValueError(f"{name}: record count or decoded integer counts differ")
        traces.append((clock, counts))
    if by_source:
        raise ValueError(f"unexpected source IDs in archive: {list(by_source)}")

    # Assign the three recorded clocks to the nearest 50 ms sample positions.
    # Verify every assignment against its original libmseed timestamp before pairing counts.
    step_ns = 1_000_000_000 // rate
    origin = int(traces[0][0][0])
    offsets = []
    for clock, _ in traces:
        first = (int(clock[0]) - origin + step_ns // 2) // step_ns
        nominal = origin + (first + np.arange(len(clock))) * step_ns
        if np.max(np.abs(clock - nominal)) > 1000:
            raise ValueError("a record departs from the nominal ANMO clock by more than 1 µs")
        offsets.append(first)
    start = max(offsets)
    end = min(first + len(clock) for first, (clock, _) in zip(offsets, traces))
    if end - start != case["sample_count"]:
        raise ValueError(f"expected {case['sample_count']} common samples, found {end - start}")

    inventory = read_inventory(str(xml))
    args = []
    for name, (clock, counts), offset in zip(channels, traces, offsets):
        common = slice(start - offset, end - offset)
        metadata = manifest["channels"][name]
        when = iso_ns(int(clock[common.start]))
        trace = {**manifest, "source_id": metadata["source_id"], "start_utc": when}
        velocity = np.frombuffer(numpy_velocity(trace, counts[common], xml), dtype="<f8")
        orientation = inventory.get_orientation(name, UTCDateTime(when))
        angles = (orientation["azimuth"], orientation["dip"])
        if angles != (metadata["azimuth_deg"], metadata["dip_deg"]):
            raise ValueError(f"{name}: reported orientation differs from the fixture metadata")
        args.extend((velocity, *angles))
    up, north, east = rotate2zne(*args)
    clock = traces[0][0][start - offsets[0]:end - offsets[0]]
    return b"".join(SAMPLE.pack(*row) for row in zip(clock, up, north, east))


def regenerate(directory, manifest, archive, xml):
    from importlib.metadata import version
    from pymseed import libmseed_version

    directory.mkdir(parents=True, exist_ok=True)
    print(", ".join(f"{name} {libmseed_version if name == 'libmseed' else version(name)}"
                    for name in manifest["software"]))
    for case in manifest["cases"].values():
        raw = make_oracle(manifest, case, archive, xml)
        (directory / case["file"]).write_bytes(gzip.compress(raw, compresslevel=9, mtime=0))
        print(f"{case['file']}: {len(raw) // SAMPLE.size} samples, "
              f"uncompressed SHA-256 {hashlib.sha256(raw).hexdigest()}")


def compare_csv(output, case):
    raw = gzip.decompress((FIXTURES / case["file"]).read_bytes())
    if (len(raw) != SAMPLE.size * case["sample_count"]
            or hashlib.sha256(raw).hexdigest() != case["sha256_uncompressed"]):
        raise ValueError(f"{case['file']}: wrong reference size or SHA-256")
    expected = list(SAMPLE.iter_unpack(raw))
    csv_in = csv.reader(io.StringIO(output), strict=True)
    if next(csv_in, None) != HEADER:
        raise ValueError(f"expected CSV header {','.join(HEADER)}")
    rows = list(csv_in)
    if len(rows) != len(expected):
        raise ValueError(f"expected {len(expected)} data rows, got {len(rows)}")
    peaks = [max(abs(row[i]) for row in expected) for i in (1, 2, 3)]
    worst = [0.0, 0.0, 0.0]
    for index, (row, (ns, *velocities)) in enumerate(zip(rows, expected)):
        instant = iso_ns(ns)
        if len(row) != 4:
            raise ValueError(f"sample {index}: expected four columns")
        # Accept equivalent UTC fractions, preserving up to nine significant decimal places.
        seconds, dot, digits = row[0].removesuffix("Z").partition(".")
        if (not row[0].endswith("Z") or not dot or not digits.isdigit() or len(digits) > 9
                or f"{seconds}.{digits:0<9}Z" != instant):
            raise ValueError(f"sample {index}: expected {instant}, got {row[0]}")
        for axis, (value, reference, peak) in enumerate(zip(row[1:], velocities, peaks)):
            actual = float(value)
            error = abs(actual - reference)
            if not math.isfinite(actual) or error > 1e-10 * peak + 1e-8 * abs(reference):
                raise ValueError(f"{HEADER[axis + 1]} at {instant}: {actual:.12g} vs {reference:.12g} m/s")
            worst[axis] = max(worst[axis], error)
    print(f"PASS {len(rows)} UTCs and Z/N/E vectors, max absolute errors "
          + ", ".join(f"{error:.3g}" for error in worst) + " m/s")


def check(cli, manifest, archive, xml):
    node = shutil.which("node")
    if not node or not cli.is_file():
        raise ValueError("put Node.js on PATH and supply the built CLI with --cli")
    channels = sorted(manifest["channels"])
    for name, case in manifest["cases"].items():
        orders = [channels]
        via_stdin = "record_indexes" in case
        if not via_stdin:
            orders.append(channels[1:] + channels[:1])
        for order in orders:
            print(f"{name} ({', '.join(order)})")
            path = "-" if via_stdin else str(FIXTURES / manifest["archive"]["file"])
            command = [node, str(cli), "correct-zne", str(xml), "--input", path,
                       "--channels", ",".join(order), "--from", manifest["window"]["from"],
                       "--until", manifest["window"]["until"], "--unit", "velocity",
                       "--band", ",".join(map(str, manifest["prefilter_hz"]))]
            result = subprocess.run(command, input=case_bytes(archive, case) if via_stdin else None,
                                    capture_output=True, timeout=120)
            if result.returncode:
                raise ValueError(f"CLI exited {result.returncode}: {result.stderr.decode(errors='replace').strip()}")
            compare_csv(result.stdout.decode("utf-8"), case)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, default=ROOT / "bin" / "stationresp.cjs")
    parser.add_argument("--regenerate", type=Path, metavar="DIR",
                        help="recompute both references from their original records with the scientific packages")
    args = parser.parse_args()
    try:
        manifest = json.loads((FIXTURES / "manifest.json").read_text(encoding="utf-8"))
        archive = checked_raw(manifest["archive"])
        checked_raw(manifest["stationxml"])
        xml = FIXTURES / manifest["stationxml"]["file"]
        if args.regenerate:
            regenerate(args.regenerate, manifest, archive, xml)
        else:
            check(args.cli.resolve(), manifest, archive, xml)
    except (OSError, ValueError, KeyError, EOFError, ImportError, csv.Error, subprocess.TimeoutExpired) as exc:
        parser.exit(1, f"ZNE reference check failed: {exc}\n")


if __name__ == "__main__":
    main()
