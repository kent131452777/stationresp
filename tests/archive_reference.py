#!/usr/bin/env python3
"""Check independent batch calibration of original ANMO and COLA records."""

import argparse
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
from tempfile import TemporaryDirectory
import xml.etree.ElementTree as ET

from mseed_reference import checked_bytes, iso_ns
from reference_check import REFERENCE, ROOT
from waveform_reference import numpy_velocity


FIXTURES = REFERENCE / "archive"
SAMPLE = struct.Struct("<qd")
CASES = {"continuous": {}, "missing-records": {"anmo": [7], "cola": [7]}}


def inputs():
    anmo = json.loads((REFERENCE / "waveform.json").read_text(encoding="utf-8"))
    cola = json.loads((REFERENCE / "mseed.json").read_text(encoding="utf-8"))["cola"]
    root = ET.Element("FDSNStationXML", {"xmlns": "http://www.fdsn.org/xml/station/1",
                                       "schemaVersion": "1.2"})
    ET.SubElement(root, "Source").text = "StationResp example assembled from EarthScope metadata"
    ET.SubElement(root, "Created").text = "2026-12-08T00:00:00Z"
    records = {}
    traces = {"anmo": anmo, "cola": cola}
    for name, trace in traces.items():
        tree = ET.fromstring(checked_bytes(trace["stationxml"]))
        root.extend(tree.findall("{*}Network"))
        raw = checked_bytes(trace["archive"])
        if len(raw) % 512:
            raise ValueError("expected the fixed 512-byte upstream miniSEED records")
        records[name] = [raw[i:i + 512] for i in range(0, len(raw), 512)]
    return traces, records, ET.tostring(root, encoding="utf-8", xml_declaration=True)


def archive_bytes(records, case):
    # Reverse all retained original records, mixing sources and acquisition order.
    return b"".join(reversed([blocks[index]
                              for index in range(max(map(len, records.values())))
                              for name, blocks in records.items()
                              if index < len(blocks) and index not in CASES[case].get(name, [])]))


def regenerate(directory, traces, records):
    """Derive grouping and samples from libmseed, without running StationResp."""
    from importlib.metadata import version
    from pymseed import MS3Record, sample_time, libmseed_version
    import numpy as np

    directory.mkdir(parents=True, exist_ok=True)
    manifest = {"software": {key: version(key) for key in ("numpy", "seismic-response", "pymseed")},
                "libmseed_version": libmseed_version, "cases": {}}
    for case in CASES:
        raw = archive_bytes(records, case)
        by_source = {}
        for r in MS3Record.from_buffer(raw, unpack_data=True):
            if r.formatversion != 2 or r.reclen != 512 or r.samprate != 20:
                raise ValueError("unexpected upstream record format or rate")
            times = [sample_time(r.starttime, i, r.samprate) for i in range(r.samplecnt)]
            by_source.setdefault(r.sourceid, []).append((times, list(r.datasamples)))
        segments, packed = [], bytearray()
        for sid, chunks in sorted(by_source.items()):
            groups = []
            for times, counts in sorted(chunks):
                if groups and abs(times[0] - groups[-1][0][-1] - 50_000_000) <= 2000:
                    groups[-1][0].extend(times)
                    groups[-1][1].extend(counts)
                else:
                    groups.append((times, counts))
            trace = next(t for t in traces.values() if t["source_id"] == sid)
            for times, counts in groups:
                spec = {**trace, "start_utc": iso_ns(times[0])}
                velocity = numpy_velocity(spec, counts, REFERENCE / trace["stationxml"]["file"])
                values = np.frombuffer(velocity, dtype="<f8")
                packed.extend(b"".join(SAMPLE.pack(t, v) for t, v in zip(times, values)))
                segments.append({"source_id": sid, "sample_count": len(times),
                                 "from": iso_ns(times[0]), "last": iso_ns(times[-1]),
                                 "counts_sha256_i32le": hashlib.sha256(np.asarray(counts, dtype="<i4").tobytes()).hexdigest()})
        filename = case + ".bin.gz"
        (directory / filename).write_bytes(gzip.compress(bytes(packed), compresslevel=9, mtime=0))
        manifest["cases"][case] = {"removed_record_indexes": CASES[case], "segments": segments,
                                    "archive_sha256": hashlib.sha256(raw).hexdigest(), "file": filename,
                                    "sha256_uncompressed": hashlib.sha256(packed).hexdigest()}
        print(f"{case}: {len(segments)} independent segments, {len(packed) // SAMPLE.size} samples")
    (directory / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")


def compare_csv(output, case):
    raw = gzip.decompress((FIXTURES / case["file"]).read_bytes())
    count = sum(s["sample_count"] for s in case["segments"])
    if len(raw) != count * SAMPLE.size or hashlib.sha256(raw).hexdigest() != case["sha256_uncompressed"]:
        raise ValueError("batch reference size or SHA-256 changed")
    reader = csv.reader(io.StringIO(output), strict=True)
    if next(reader, None) != ["source_id", "segment", "time_utc", "velocity_m_s"]:
        raise ValueError("unexpected batch CSV header")
    rows = list(reader)
    if len(rows) != count:
        raise ValueError(f"expected {count} samples, found {len(rows)}")
    expected = list(SAMPLE.iter_unpack(raw))
    offset, worst = 0, 0.0
    for index, segment in enumerate(case["segments"], 1):
        end = offset + segment["sample_count"]
        samples = expected[offset:end]
        peak = max(abs(value) for _, value in samples)
        for row, (ns, value) in zip(rows[offset:end], samples):
            if len(row) != 4 or row[:3] != [segment["source_id"], str(index), iso_ns(ns)]:
                raise ValueError(f"wrong source, segment or timestamp at {iso_ns(ns)}")
            error = abs(float(row[3]) - value)
            if not math.isfinite(error) or error > 1e-10 * peak + 1e-8 * abs(value):
                raise ValueError(f"segment {index} at {iso_ns(ns)}: {row[3]} vs {value} m/s")
            worst = max(worst, error)
        offset = end
    print(f"PASS {len(case['segments'])} segments, {count} UTCs and velocities; max error {worst:.3g} m/s")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, default=ROOT / "bin/stationresp.cjs")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--regenerate", type=Path, metavar="DIR")
    mode.add_argument("--write-example", type=Path, metavar="DIR",
                      help="write original records with one deliberate missing record per station, plus metadata")
    args = parser.parse_args()
    try:
        traces, records, xml = inputs()
        if args.regenerate:
            regenerate(args.regenerate, traces, records)
            return
        if args.write_example:
            args.write_example.mkdir(parents=True, exist_ok=True)
            (args.write_example / "stations.xml").write_bytes(xml)
            (args.write_example / "recordings.mseed").write_bytes(archive_bytes(records, "missing-records"))
            print(f"Wrote stations.xml and recordings.mseed to {args.write_example}")
            return
        manifest = json.loads((FIXTURES / "manifest.json").read_text(encoding="utf-8"))
        with TemporaryDirectory(prefix="stationresp-archive-") as tmp:
            stationxml = Path(tmp) / "stations.xml"
            stationxml.write_bytes(xml)
            for name, case in manifest["cases"].items():
                raw = archive_bytes(records, name)
                if hashlib.sha256(raw).hexdigest() != case["archive_sha256"]:
                    raise ValueError("example archive SHA-256 differs")
                result = subprocess.run([shutil.which("node") or "node", str(args.cli), "correct-archive",
                                         str(stationxml), "--input", "-", "--band", "0.02,0.04,4,8"],
                                        input=raw, capture_output=True, timeout=120)
                if result.returncode:
                    raise ValueError(result.stderr.decode("utf-8", errors="replace").strip())
                print(name)
                compare_csv(result.stdout.decode("utf-8"), case)
    except (OSError, ValueError, KeyError, EOFError, csv.Error, ImportError, subprocess.TimeoutExpired) as exc:
        parser.exit(1, f"Archive reference check failed: {exc}\n")


if __name__ == "__main__":
    main()
