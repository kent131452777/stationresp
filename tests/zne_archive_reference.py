#!/usr/bin/env python3
"""Rebuild independent interrupted ANMO references, or check CSV and SAC against them."""

import argparse
import csv
import gzip
import hashlib
import io
import json
import math
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from cli_command import cli_command
from mseed_reference import iso_ns
from reference_check import ROOT
from sac_reference import check_file
from waveform_reference import numpy_velocity
from zne_reference import FIXTURES, HEADER, SAMPLE, checked_raw, check_peaks

OUT = FIXTURES.parent / "zne-archive"
CASES = {
    "separate": ([4, 24, 46], [726, 552, 884, 738]),
    "overlapping": ([4, 21, 37], [664, 2552]),
}


def interrupted(archive, removed):
    assert len(archive) == 51 * 512
    return b"".join(archive[512*i:512*(i+1)] for i in reversed(range(51)) if i not in removed)


def regenerate(dest, archive, manifest, xml):
    """Assign every retained sample to a 50 ms tick independently of StationResp."""
    import numpy as np
    from obspy import UTCDateTime, read_inventory
    from obspy.signal.rotate import rotate2zne
    from pymseed import MS3Record, sample_time

    dest.mkdir(parents=True, exist_ok=True)
    inventory = read_inventory(str(xml))
    names = sorted(manifest["channels"])
    rate = manifest["sample_rate_hz"]
    step = 1_000_000_000 // rate
    origin = UTCDateTime(manifest["window"]["from"]).ns + 19_538_000
    result = {}
    for case, (removed, expected) in CASES.items():
        data = interrupted(archive, removed)
        axes = {manifest["channels"][name]["source_id"]: {} for name in names}
        for record in MS3Record.from_buffer(data, unpack_data=True):
            assert record.reclen == 512 and record.samprate == rate and record.encoding == 11
            samples = axes[record.sourceid]
            for i, count in enumerate(record.datasamples):
                ns = int(sample_time(record.starttime, i, rate))
                tick = (ns - origin + step // 2) // step
                assert 0 <= tick < 3600 and tick not in samples
                assert abs(ns - origin - tick * step) <= 1000
                samples[tick] = (ns, int(count))

        runs = []
        for tick in sorted(set.intersection(*(set(samples) for samples in axes.values()))):
            if not runs or tick != runs[-1][-1] + 1:
                runs.append([])
            runs[-1].append(tick)
        assert list(map(len, runs)) == expected, list(map(len, runs))
        raw = bytearray()
        spans = []
        for run in runs:
            args = []
            for name in names:
                source = manifest["channels"][name]["source_id"]
                times, counts = zip(*(axes[source][i] for i in run))
                if not args:
                    clock = times
                when = iso_ns(times[0])
                metadata = {**manifest, "source_id": source, "start_utc": when}
                velocity = numpy_velocity(metadata, np.array(counts, dtype="<i4"), xml)
                sensor = inventory.get_orientation(name, UTCDateTime(when))
                args.extend((np.frombuffer(velocity, dtype="<f8"), sensor["azimuth"], sensor["dip"]))
            for row in zip(clock, *rotate2zne(*args)):
                raw.extend(SAMPLE.pack(*row))
            spans.append(dict(first_time=iso_ns(clock[0]), last_time=iso_ns(clock[-1]), count=len(run)))
        result[case] = dict(removed=removed, archive_sha256=hashlib.sha256(data).hexdigest(),
                            segments=spans, sha256_uncompressed=hashlib.sha256(raw).hexdigest())
        (dest / f"{case}.bin.gz").write_bytes(gzip.compress(bytes(raw), mtime=0))
        print(case, expected, result[case]["sha256_uncompressed"])
    (dest / "manifest.json").write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")


def check_case(cli, case, info, data, xml, manifest, obspy, *, paths=None):
    raw = gzip.decompress((OUT / f"{case}.bin.gz").read_bytes())
    assert hashlib.sha256(raw).hexdigest() == info["sha256_uncompressed"]
    expected = list(SAMPLE.iter_unpack(raw))
    lengths = [s["count"] for s in info["segments"]]
    assert lengths == CASES[case][1] and sum(lengths) == len(expected)
    files = [value for path in paths for value in ("--input", str(path))] if paths else ["--input", "-"]
    args = cli_command(cli) + ["correct-zne-archive", str(xml), *files,
                              "--channels", ",".join(sorted(manifest["channels"], reverse=True)),
                              "--band", ",".join(map(str, manifest["prefilter_hz"]))]
    segments = []
    begin = 0
    for length in lengths:
        segments.append(expected[begin:begin+length])
        begin += length
    check_peaks(args, data, segments, split=True)
    output = subprocess.run(args, input=data, stdout=subprocess.PIPE, check=True, timeout=120)
    reader = csv.reader(io.StringIO(output.stdout.decode("utf-8")), strict=True)
    assert next(reader) == ["segment", *HEADER]
    worst = timing = 0.0
    start = 0
    with TemporaryDirectory() as work:
        dest = Path(work) / "SAC"
        subprocess.run([*args, "--format", "sac", "-o", str(dest)], input=data, check=True, timeout=120)
        sac = json.loads((dest / "manifest.json").read_text(encoding="utf-8"))
        assert len(sac["files"]) == 3 * len(lengths) and sac["unit"] == "nm/s"
        for number, length in enumerate(lengths, 1):
            block = expected[start:start+length]
            start += length
            peaks = [max(abs(row[i]) for row in block) for i in (1, 2, 3)]
            values = [[], [], []]
            for ns, *vector in block:
                row = next(reader)
                assert len(row) == 5 and row[:2] == [str(number), iso_ns(ns)], (case, number, ns, row)
                for i, target in enumerate(vector):
                    actual = float(row[i+2])
                    error = abs(actual - target)
                    if not math.isfinite(actual) or error > 1e-10 * peaks[i] + 1e-8 * abs(target):
                        raise ValueError(f"{case} {row[1]} {HEADER[i+1]}: {actual} vs {target}")
                    worst = max(worst, error)
                    values[i].append((row[1], actual))
            for i, angles in enumerate(((0, 0), (0, 90), (90, 90))):
                entry = sac["files"][3*(number-1)+i]
                assert entry["channel"] == "IU.ANMO.00." + "ZNE"[i] and entry["segment"] == number
                _, err = check_file(dest / entry["file"], entry, values[i], "velocity", angles, obspy)
                timing = max(timing, err)
    assert next(reader, None) is None
    print(f"PASS {case}: {lengths}, {start} UTCs, {start*3} velocities, max error {worst:.4g} m/s, "
          f"{3*len(lengths)} SAC files, max clock difference {timing*1e6:.6f} us, ObsPy={obspy}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--regenerate", type=Path, metavar="DIR")
    mode.add_argument("--write-example", type=Path, metavar="DIR")
    parser.add_argument("--cli", type=Path, default=ROOT / "bin/stationresp.cjs")
    parser.add_argument("--obspy", action="store_true")
    args = parser.parse_args()
    manifest = json.loads((FIXTURES / "manifest.json").read_text(encoding="utf-8"))
    archive = checked_raw(manifest["archive"])
    station = checked_raw(manifest["stationxml"])
    xml = FIXTURES / manifest["stationxml"]["file"]
    if args.regenerate:
        return regenerate(args.regenerate, archive, manifest, xml)
    info = json.loads((OUT / "manifest.json").read_text(encoding="utf-8"))
    for case, (removed, _) in CASES.items():
        data = interrupted(archive, removed)
        assert removed == info[case]["removed"]
        assert hashlib.sha256(data).hexdigest() == info[case]["archive_sha256"]
        if args.write_example:
            args.write_example.mkdir(parents=True, exist_ok=False)
            (args.write_example / "anmo.xml").write_bytes(station)
            (args.write_example / "gapped.mseed").write_bytes(data)
            return
        check_case(args.cli, case, info[case], data, xml, manifest, args.obspy)


if __name__ == "__main__":
    main()
