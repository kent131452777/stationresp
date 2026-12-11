#!/usr/bin/env python3
"""Verify real event windows against independently calibrated, then cropped records."""

import argparse
from collections import defaultdict
import csv
from decimal import Decimal
import gzip
import hashlib
import io
import json
import math
from pathlib import Path
from cli_command import cli_command
import struct
import subprocess
from tempfile import TemporaryDirectory

from mseed_reference import iso_ns
from reference_check import REFERENCE, ROOT
from sac_reference import check_file, utc_ns
from waveform_reference import numpy_velocity

FIXTURES = REFERENCE / "context"


def inputs():
    zne = json.loads((REFERENCE / "zne/manifest.json").read_text(encoding="utf-8"))
    anmo = json.loads((REFERENCE / "waveform.json").read_text(encoding="utf-8"))
    cola = json.loads((REFERENCE / "mseed.json").read_text(encoding="utf-8"))["cola"]
    sources = {"maule": (REFERENCE / "zne", zne), "anmo": (REFERENCE, anmo), "cola": (REFERENCE, cola)}
    for directory, manifest in sources.values():
        for key in ("archive", "stationxml"):
            entry = manifest[key]
            raw = (directory / entry["file"]).read_bytes()
            if hashlib.sha256(raw).hexdigest() != entry["sha256"]:
                raise ValueError(f"{entry['file']}: source SHA-256 mismatch")
    return sources


def make_oracle(case, sources):
    """libmseed clocks -> real context -> independent response/rotation -> UTC crop."""
    import numpy as np
    from obspy import UTCDateTime, read_inventory
    from obspy.signal.rotate import rotate2zne
    from pymseed import MS3Record, sample_time

    directory, metadata = sources[case["source"]]
    xml = directory / metadata["stationxml"]["file"]
    rate = metadata["sample_rate_hz"]
    duration = int(Decimal(str(case["context_seconds"])) * 10**9 + Decimal("0.5"))
    start, end = utc_ns(case["from"]), utc_ns(case["until"])
    lower, upper = start - duration, end + duration
    by_source = defaultdict(list)
    raw = (directory / metadata["archive"]["file"]).read_bytes()
    for record in MS3Record.from_buffer(raw, unpack_data=True):
        if record.samprate != rate:
            raise ValueError("unexpected sample rate")
        times = np.array([sample_time(record.starttime, i, rate) for i in range(record.samplecnt)], dtype=np.int64)
        by_source[record.sourceid].append((times, np.array(record.datasamples, dtype=np.int32)))
    names = sorted(metadata["channels"]) if case["source"] == "maule" else [metadata["source_id"]]
    traces = []
    for name in names:
        info = metadata["channels"][name] if case["source"] == "maule" else metadata
        records = sorted(by_source[info["source_id"]], key=lambda r: int(r[0][0]))
        times = np.concatenate([r[0] for r in records])
        counts = np.concatenate([r[1] for r in records])
        expected_hash = info.get("counts_sha256_i32le", info.get("counts", {}).get("sha256_uncompressed"))
        if hashlib.sha256(counts.astype("<i4").tobytes()).hexdigest() != expected_hash:
            raise ValueError(f"{name}: decoded counts differ")
        keep = (times >= lower) & (times < upper)
        traces.append((times[keep], counts[keep], info["source_id"]))
    step = 10**9 // rate
    origin = int(traces[0][0][0])
    keyed = []
    for times, counts, _ in traces:
        keys = (times - origin + step // 2) // step
        if np.max(np.abs(times - (origin + keys * step))) > 1000:
            raise ValueError("record clock differs from sample grid by more than 1 us")
        keyed.append({int(k): (int(t), int(c)) for k, t, c in zip(keys, times, counts)})
    common = sorted(set.intersection(*(set(k) for k in keyed)))
    if common != list(range(common[0], common[-1] + 1)):
        raise ValueError("gap in context")
    velocities, clocks = [], []
    for rows, (_, _, source_id) in zip(keyed, traces):
        times, counts = zip(*(rows[k] for k in common))
        if times[0] >= lower + step or times[-1] + step < upper:
            raise ValueError("insufficient independent context")
        trace = {**metadata, "source_id": source_id, "start_utc": iso_ns(times[0])}
        velocities.append(np.frombuffer(numpy_velocity(trace, counts, xml), dtype="<f8"))
        clocks.append(times)
    if len(names) == 3:
        inventory = read_inventory(str(xml))
        rotation = []
        for name, times, velocity in zip(names, clocks, velocities):
            angles = inventory.get_orientation(name, UTCDateTime(iso_ns(times[0])))
            rotation.extend((velocity, angles["azimuth"], angles["dip"]))
        velocities = rotate2zne(*rotation)
    codec = struct.Struct("<q" + "d" * len(velocities))
    return b"".join(codec.pack(t, *v) for t, *v in zip(clocks[0], *velocities) if start <= t < end)


def read_expected(case):
    raw = gzip.decompress((FIXTURES / case["file"]).read_bytes())
    codec = struct.Struct("<qddd" if case["source"] == "maule" else "<qd")
    if hashlib.sha256(raw).hexdigest() != case["sha256_uncompressed"] or len(raw) != case["sample_count"] * codec.size:
        raise ValueError(f"{case['file']}: reference hash or size differs")
    return list(codec.iter_unpack(raw))


def command(cli, case, sources):
    directory, metadata = sources[case["source"]]
    zne = case["source"] == "maule"
    result = cli_command(cli) + ["correct-zne" if zne else "correct-mseed",
              str(directory / metadata["stationxml"]["file"]), "--input", str(directory / metadata["archive"]["file"]),
              "--from", case["from"], "--until", case["until"], "--context", str(case["context_seconds"]),
              "--band", ",".join(map(str, metadata["prefilter_hz"])), "--taper", str(metadata["taper_fraction"])]
    result += ["--channels", ",".join(sorted(metadata["channels"]))] if zne else ["--id", metadata["source_id"]]
    return result


def run(command):
    result = subprocess.run(command, capture_output=True, text=True, encoding="utf-8", timeout=120)
    if result.returncode:
        raise ValueError(result.stderr.strip())
    return result.stdout


def verify(cli, cases, sources, work, obspy):
    files = samples = 0
    worst = 0.0
    for name, case in cases.items():
        expected = read_expected(case)
        zne = case["source"] == "maule"
        args = command(cli, case, sources)
        table = list(csv.reader(io.StringIO(run(args))))
        header = ["time_utc", "up_m_s", "north_m_s", "east_m_s"] if zne else ["source_id", "time_utc", "velocity_m_s"]
        if table[0] != header or len(table) - 1 != len(expected):
            raise ValueError(f"{name}: output columns or count differ")
        rows = table[1:]
        time_column = 0 if zne else 1
        peaks = [max(abs(r[j]) for r in expected) for j in range(1, len(expected[0]))]
        error = 0.0
        for actual, (t, *vector) in zip(rows, expected):
            if utc_ns(actual[time_column]) != t:
                raise ValueError(f"{name}: timestamp differs at {iso_ns(t)}")
            if not zne and actual[0] != sources[case["source"]][1]["source_id"]:
                raise ValueError(f"{name}: source ID differs")
            for value, ref, peak in zip(actual[time_column + 1:], vector, peaks):
                value = float(value)
                delta = abs(value - ref)
                if not math.isfinite(value) or delta > 1e-10 * peak + 1e-8 * abs(ref):
                    raise ValueError(f"{name}: velocity differs at {iso_ns(t)}: {value} vs {ref}")
                error = max(error, delta)
        output = work / name
        run([*args, "--format", "sac", "-o", str(output)])
        manifest = json.loads((output / "manifest.json").read_text(encoding="utf-8"))
        assert manifest["processing"]["context_seconds"] == case["context_seconds"]
        assert manifest["processing"]["from"] == case["from"] and manifest["processing"]["until"] == case["until"]
        assert len(manifest["files"]) == len(peaks)
        for axis, entry in enumerate(manifest["files"]):
            values = [(r[time_column], float(r[time_column + 1 + axis])) for r in rows]
            axes = [(0, 0), (0, 90), (90, 90)][axis] if zne else (0, 0)
            n, clock_error = check_file(output / entry["file"], entry, values, "velocity", axes, obspy)
            files += 1
            samples += n
            worst = max(worst, clock_error)
        print(f"PASS {name}: {len(rows)} exact UTCs, max independent velocity difference {error:.3g} m/s; SAC readback")
    print(f"PASS event context: {files} SAC files / {samples} samples, max clock difference {worst * 1e6:.6f} us")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, default=ROOT / "bin/stationresp.cjs")
    parser.add_argument("--regenerate", type=Path, help="write new independent references and their manifest to DIR")
    parser.add_argument("--obspy", action="store_true", help="also read exported SAC files using ObsPy")
    args = parser.parse_args()
    sources = inputs()
    manifest = json.loads((FIXTURES / "manifest.json").read_text(encoding="utf-8"))
    if args.regenerate:
        from importlib.metadata import version
        from pymseed import libmseed_version
        args.regenerate.mkdir(parents=True, exist_ok=True)
        for case in manifest["cases"].values():
            raw = make_oracle(case, sources)
            (args.regenerate / case["file"]).write_bytes(gzip.compress(raw, compresslevel=9, mtime=0))
            case["sample_count"] = len(raw) // (32 if case["source"] == "maule" else 16)
            case["sha256_uncompressed"] = hashlib.sha256(raw).hexdigest()
            print(f"{case['file']}: {case['sample_count']} samples, SHA-256 {case['sha256_uncompressed']}")
        manifest["software"] = {name: version(name) for name in ("numpy", "seismic-response", "pymseed", "obspy")}
        manifest["software"]["libmseed"] = libmseed_version
        (args.regenerate / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    else:
        with TemporaryDirectory(prefix="stationresp-context-") as temp:
            verify(args.cli.resolve(), manifest["cases"], sources, Path(temp), args.obspy)


if __name__ == "__main__":
    main()
