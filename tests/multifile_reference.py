#!/usr/bin/env python3
"""Replay the Maule earthquake in separate sensor files and at shifted file boundaries."""

import argparse
import csv
import io
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from cli_command import cli_command
from inspection_reference import cases as inspection_cases
from reference_check import ROOT
from sac_reference import check_file
from zne_archive_reference import CASES, OUT, check_case
from zne_reference import FIXTURES, checked_raw, compare_csv

# Original 512-byte ANMO records grouped by sensor. Offset each split
# deliberately so that none of the three joins falls on the same UTC.
PARTS = (("BH1", 0, 6, 17), ("BH2", 17, 25, 33), ("BHZ", 33, 44, 51))


def split_files(dest, raw, *, split=True, removed=()):
    dest.mkdir(parents=True)
    paths = []
    assert len(raw) == 51 * 512
    for axis, start, cut, end in PARTS:
        groups = [("-1", start, cut), ("-2", cut, end)] if split else [("", start, end)]
        for suffix, a, b in groups:
            packets = [raw[i*512:(i+1)*512] for i in range(a, b) if i not in removed]
            assert all(record[15:18].decode("ascii") == axis for record in packets)
            file = dest / (axis + suffix + ".mseed")
            file.write_bytes(b"".join(packets))
            paths.append(file)
    if split:
        return [paths[i] for i in (5, 2, 1, 4, 3, 0)]
    assert b"".join(p.read_bytes() for p in paths) == raw
    return paths


def flags(paths):
    return [value for p in paths for value in ("--input", str(p))]


def run(args):
    result = subprocess.run(args, capture_output=True, timeout=120)
    if result.returncode or result.stderr:
        raise ValueError(f"{args}: {result.stderr.decode('utf-8', errors='replace')}")
    return result.stdout


def verify(cli, work, manifest, raw, obspy):
    program = cli_command(cli)
    paths = split_files(work / "三分量, 分卷", raw)
    station = FIXTURES / manifest["stationxml"]["file"]
    original = FIXTURES / manifest["archive"]["file"]
    channels = ["--channels", ",".join(sorted(manifest["channels"]))]
    band = ["--band", ",".join(map(str, manifest["prefilter_hz"]))]
    window = ["--from", manifest["window"]["from"], "--until", manifest["window"]["until"]]
    scope = [*window, *band, *channels]
    zne = [*program, "correct-zne", str(station)]
    csv_data = run([*zne, *flags(paths), *scope])
    compare_csv(csv_data.decode("utf-8"), manifest["cases"]["full"])
    assert csv_data == run([*zne, "--input", str(original), *scope])
    report = json.loads(run([*program, "inspect-mseed", str(station), *flags(paths), *window]))
    assert report["record_count"] == 51 and report["sample_count"] == 10800
    assert not report["issues"] and len(report["spans"]) == 3
    assert [item["name"] for item in report["inputs"]] == [p.name for p in paths]
    assert sum(item["byte_length"] for item in report["inputs"]) == len(raw)
    dest = work / "SAC"
    run([*zne, *flags(paths), *scope, "--format", "sac", "-o", str(dest)])
    sac = json.loads((dest / "manifest.json").read_text(encoding="utf-8"))
    assert sac["processing"]["inputs"] == report["inputs"] and len(sac["files"]) == 3
    rows = list(csv.reader(io.StringIO(csv_data.decode("utf-8"))))[1:]
    for i, angles in enumerate(((0, 0), (0, 90), (90, 90))):
        entry = sac["files"][i]
        assert entry["channel"] == "IU.ANMO.00." + "ZNE"[i]
        values = [(r[0], float(r[i + 1])) for r in rows]
        check_file(dest / entry["file"], entry, values, "velocity", angles, obspy)
    print(f"PASS six shuffled files, exact one-file CSV, three SAC readbacks, ObsPy={obspy}")

    event = ["--from", "2010-02-27T06:53:15Z", "--until", "2010-02-27T06:54:15Z", "--context", "30"]
    for command, select, options in (
        ("correct-zne", channels, event),
        ("correct-mseed", ["--id", "IU.ANMO.00.BHZ"], event),
        ("correct-archive", [], window),
    ):
        for unit in ("displacement", "velocity", "acceleration"):
            args = [*program, command, str(station), *select, *band, *options, "--unit", unit]
            full = run([*args, "--input", str(original)])
            assert len(full.splitlines()) == (10801 if command == "correct-archive" else 1201)
            assert full == run([*args, *flags(paths[::-1])]), (command, unit)
    print("PASS 3 motion units, scalar and ZNE with real 30 s context, all-channel batch")

    info = json.loads((OUT / "manifest.json").read_text(encoding="utf-8"))
    for name, (removed, _) in CASES.items():
        parts = split_files(work / name, raw, removed=removed)
        check_case(cli, name, info[name], None, station, manifest, obspy, paths=parts)

    # Independent stations in separate v2 Steim and v3 float64 files.
    metadata, cases = inspection_cases()
    combined = cases["mixed-format"]
    legacy = (FIXTURES.parent / "anmo.mseed").read_bytes()
    assert combined.startswith(legacy)
    files = [work / "ANMO.ms2", work / "COLA.ms3"]
    files[0].write_bytes(legacy)
    files[1].write_bytes(combined[len(legacy):])
    catalog = work / "stations.xml"
    catalog.write_bytes(metadata)
    single = work / "both.mseed"
    single.write_bytes(combined)
    for command in ("inspect-mseed", "correct-archive"):
        args = [*program, command, str(catalog)]
        if command == "correct-archive":
            args += band
        multi = run([*args, *flags(files[::-1])])
        one = run([*args, "--input", str(single)])
        if command == "inspect-mseed":
            report = json.loads(multi)
            assert len(report.pop("inputs")) == 2 and not report["issues"]
            assert report == json.loads(one)
        else:
            assert multi == one
    print("PASS separate ANMO miniSEED 2 and COLA miniSEED 3, inventory and waveform equality")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, default=ROOT / "bin/stationresp.cjs")
    parser.add_argument("--obspy", action="store_true")
    parser.add_argument("--write-example", type=Path, metavar="DIR")
    args = parser.parse_args()
    manifest = json.loads((FIXTURES / "manifest.json").read_text(encoding="utf-8"))
    raw = checked_raw(manifest["archive"])
    station = checked_raw(manifest["stationxml"])
    if args.write_example:
        split_files(args.write_example, raw, split=False)
        (args.write_example / "anmo.xml").write_bytes(station)
        return
    with TemporaryDirectory() as work:
        verify(args.cli, Path(work), manifest, raw, args.obspy)


if __name__ == "__main__":
    main()
