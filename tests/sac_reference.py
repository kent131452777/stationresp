#!/usr/bin/env python3
"""Read exported SAC headers and samples from real records, optionally with ObsPy."""

import argparse
import calendar
import csv
from datetime import datetime, timedelta, timezone
import io
import json
import math
from pathlib import Path
from cli_command import cli_command
import struct
import subprocess
from tempfile import TemporaryDirectory

from archive_reference import inputs, archive_bytes
from reference_check import REFERENCE, ROOT


def utc_ns(label):
    seconds, _, fraction = label.removesuffix("Z").partition(".")
    stamp = datetime.strptime(seconds, "%Y-%m-%dT%H:%M:%S")
    return calendar.timegm(stamp.timetuple()) * 10**9 + int(fraction.ljust(9, "0"))


def run(args):
    result = subprocess.run(cli_command(ROOT / "bin/stationresp.cjs") + list(map(str, args)),
                            capture_output=True, text=True, encoding="utf-8", timeout=60)
    if result.returncode:
        raise ValueError(result.stderr)
    return result.stdout


def check_file(path, entry, rows, motion, axes, obspy):
    raw = path.read_bytes()
    count = len(rows)
    assert len(raw) == 632 + 4 * count, path
    floats = struct.unpack_from("<70f", raw)
    ints = struct.unpack_from("<40i", raw, 280)
    text = lambda slot: raw[440 + slot * 8:448 + slot * 8].decode("ascii").strip()
    data = struct.unpack_from(f"<{count}f", raw, 632)
    assert ints[6] == 6 and ints[9] == count and ints[15] == 1 and ints[35] == 1
    assert ints[16] == {"displacement": 6, "velocity": 7, "acceleration": 8}[motion]
    assert text(17) == {"displacement": "nm", "velocity": "nm/s", "acceleration": "nm/s^2"}[motion]
    assert entry["sample_count"] == count
    identity = ".".join(text(slot) for slot in (21, 0, 3, 20))
    assert identity == entry["channel"]
    assert entry["first_time"] == rows[0][0] and entry["last_time"] == rows[-1][0]
    assert floats[0] == struct.unpack("<f", struct.pack("<f", 1 / entry["sample_rate_hz"]))[0]
    assert (floats[57], floats[58]) == axes
    for sample, (_, physical) in zip(data, rows):
        assert sample == struct.unpack("<f", struct.pack("<f", physical * 1e9))[0]
    assert floats[1] == min(data) and floats[2] == max(data)
    expected_mean = struct.unpack("<f", struct.pack("<f", math.fsum(data) / count))[0]
    assert floats[56] == expected_mean
    # Calendar construction is independent of the MoonBit epoch implementation.
    ref = datetime(ints[0], 1, 1, tzinfo=timezone.utc) + timedelta(
        days=ints[1] - 1, hours=ints[2], minutes=ints[3], seconds=ints[4])
    reference_ns = calendar.timegm(ref.timetuple()) * 10**9 + ints[5] * 10**6
    error = max(abs(floats[5] + i * floats[0] - (utc_ns(t) - reference_ns) / 1e9)
                for i, (t, _) in enumerate(rows))
    assert abs(error - entry["max_time_error_seconds"]) < 1e-12
    assert error < 0.05 / entry["sample_rate_hz"]
    assert abs(floats[6] - (floats[5] + (count - 1) * floats[0])) <= 1e-4
    if obspy:
        from obspy import read, UTCDateTime
        from obspy.io.sac import SACTrace
        sac = SACTrace.read(str(path), checksize=True)
        # ObsPy 1.5.2's reltime validator does not handle valid IUNKN (5).
        # Its data_hdrs validator accumulates the mean in float32, which loses
        # accuracy on the nearly cancelling Maule displacement waveform.
        # Statistics, reference fields and B/E are checked independently above.
        sac.validate("delta", "logicals", "enums", "reftime")
        assert sac.idep == {"displacement": "idisp", "velocity": "ivel", "acceleration": "iacc"}[motion]
        trace, = read(str(path), format="SAC")
        assert trace.id == identity and trace.stats.npts == count
        assert list(trace.data) == list(data)
        assert trace.stats.sac.kuser0 == text(17)
        assert (trace.stats.sac.cmpaz, trace.stats.sac.cmpinc) == axes
        assert abs(trace.stats.starttime.ns - utc_ns(rows[0][0])) <= 1000
        # ObsPy rounds a binary32 sampling interval to a practical decimal rate.
        for i, (t, _) in enumerate(rows):
            assert abs((trace.stats.starttime + i * trace.stats.delta).ns - UTCDateTime(t).ns) <= error * 1e9 + 1000
    return count, error


def verify(work, obspy):
    _, records, xml = inputs()
    (work / "stations.xml").write_bytes(xml)
    (work / "recordings.mseed").write_bytes(archive_bytes(records, "missing-records"))
    channels = "IU.ANMO.00.BH1,IU.ANMO.00.BH2,IU.ANMO.00.BHZ"
    cases = [
        ("single", ["correct-mseed", REFERENCE / "anmo.xml", "--input", REFERENCE / "anmo.mseed"]),
        ("gaps", ["correct-archive", work / "stations.xml", "--input", work / "recordings.mseed"]),
        ("zne", ["correct-zne", REFERENCE / "zne/anmo.xml", "--input", REFERENCE / "zne/anmo.mseed",
                 "--channels", channels, "--from", "2010-02-27T06:52:00Z", "--until", "2010-02-27T06:55:00Z"]),
    ]
    total_samples = total_files = 0
    max_error = 0.0
    for motion in ("velocity", "displacement", "acceleration"):
        for name, command in cases:
            args = [*command, "--band", "0.02,0.04,4,8", "--unit", motion]
            rows = list(csv.reader(io.StringIO(run(args))))[1:]
            output = work / f"{name}-{motion}"
            assert run([*args, "--format", "sac", "-o", output]) == ""
            manifest = json.loads((output / "manifest.json").read_text(encoding="utf-8"))
            assert manifest["motion"] == motion
            assert len(manifest["files"]) == {"single": 1, "gaps": 4, "zne": 3}[name]
            count = 0
            for i, entry in enumerate(manifest["files"]):
                if name == "zne":
                    expected = [(r[0], float(r[1 + i])) for r in rows]
                    axes = [(0, 0), (0, 90), (90, 90)][i]
                elif name == "gaps":
                    selected = [r for r in rows if int(r[1]) == i + 1]
                    assert all(r[0] == entry["source"] for r in selected)
                    expected = [(r[2], float(r[3])) for r in selected]
                    axes = (0, 0)
                else:
                    assert all(r[0] == entry["source"] for r in rows)
                    expected = [(r[1], float(r[2])) for r in rows]
                    axes = (0, 0)
                n, error = check_file(output / entry["file"], entry, expected, motion, axes, obspy)
                count += n
                max_error = max(max_error, error)
            total_files += len(manifest["files"])
            total_samples += count
            print(f"PASS {name} {motion}: {len(manifest['files'])} SAC files, {count} samples, NSLC, UTC, units and orientation")
    print(f"PASS {total_files} SAC files / {total_samples} samples; maximum clock difference {max_error * 1e6:.6f} us")
    if obspy:
        import obspy as package
        print(f"PASS ObsPy {package.__version__}: read, validate and compare every exported sample")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--obspy", action="store_true", help="also read and validate files with installed ObsPy")
    parser.add_argument("--keep", type=Path, help="retain the verified example files in a new directory")
    args = parser.parse_args()
    if args.keep:
        args.keep.mkdir(parents=True, exist_ok=False)
        verify(args.keep, args.obspy)
    else:
        with TemporaryDirectory(prefix="stationresp-sac-") as work:
            verify(Path(work), args.obspy)


if __name__ == "__main__":
    main()
