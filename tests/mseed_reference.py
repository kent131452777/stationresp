#!/usr/bin/env python3
"""Verify raw miniSEED calibration against EarthScope records and independent velocities."""

import argparse
import csv
from datetime import datetime, timedelta, timezone
import gzip
import hashlib
import io
import json
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

from reference_check import REFERENCE, ROOT
from waveform_reference import compare_trace, numpy_velocity, read_vector, timestamps, write_counts


def checked_bytes(entry):
    data = (REFERENCE / entry["file"]).read_bytes()
    if hashlib.sha256(data).hexdigest() != entry["sha256"]:
        raise ValueError(f"{entry['file']}: SHA-256 mismatch")
    return data


def iso_ns(ns):
    sec, fraction = divmod(ns, 1_000_000_000)
    time = datetime(1970, 1, 1, tzinfo=timezone.utc) + timedelta(seconds=sec)
    return f"{time:%Y-%m-%dT%H:%M:%S}.{fraction:09d}Z"


def vector_file(directory, name, data):
    (directory / name).write_bytes(gzip.compress(data, compresslevel=9, mtime=0))
    return {"file": name, "unit": "m/s", "sha256_uncompressed": hashlib.sha256(data).hexdigest()}


def regenerate(directory, anmo):
    """Read and encode with libmseed; obtain the velocity from NumPy and seismic-response."""
    from importlib.metadata import version

    import numpy as np
    import pymseed
    from pymseed import MS3Record, sample_time

    directory.mkdir(parents=True, exist_ok=True)
    counts = []
    for record in MS3Record.from_buffer(checked_bytes(anmo["archive"]), unpack_data=True):
        counts.extend(record.datasamples)
    pcm = np.asarray(counts, dtype="<i4").tobytes()
    if hashlib.sha256(pcm).hexdigest() != anmo["counts"]["sha256_uncompressed"]:
        raise ValueError("libmseed's decoded ANMO counts differ from the archived reference")
    checked_bytes(anmo["stationxml"])
    first, end = 2400, 2600
    window_bytes = numpy_velocity(anmo, counts[first:end], REFERENCE / anmo["stationxml"]["file"])
    window = {"first_sample": first, "end_sample": end,
              "velocity": vector_file(directory, "anmo-window-velocity.f64le.gz", window_bytes)}

    name = "cola.mseed"
    raw = (REFERENCE / name).read_bytes()
    archive = {"file": name, "format": "miniSEED 2", "sha256": hashlib.sha256(raw).hexdigest(),
               "url": "https://service.earthscope.org/fdsnws/dataselect/1/query?"
                      "net=IU&sta=COLA&loc=00&cha=BHZ&start=2010-02-27T06:30:00.000&end=2010-02-27T06:35:00.000"}
    if archive["sha256"] != "5066e858a7bf932e9f2d2d58c6ddcbbea87be200c5fef47dad3b08aed3e9948f":
        raise ValueError("unexpected COLA input archive")
    counts = []
    records = []
    labels = []
    v3 = bytearray()
    sid = "FDSN:IU_COLA_00_B_H_Z"
    for record in MS3Record.from_buffer(raw, unpack_data=True):
        if record.sourceid != sid or record.samprate != 20 or record.formatversion != 2:
            raise ValueError("unexpected COLA record identity, sample rate or format")
        values = np.asarray(record.datasamples).copy()
        counts.extend(values)
        labels.extend(iso_ns(sample_time(record.starttime, i, record.samprate)) for i in range(len(values)))
        records.append({"start_utc": iso_ns(record.starttime), "sample_count": len(values)})
        output = MS3Record(reclen=8192, encoding=5)
        output.formatversion = 3
        output.sourceid, output.starttime, output.samprate = sid, record.starttime, record.samprate
        block, = output.generate(data_samples=values.astype(np.float64), sample_type="d")
        v3.extend(block)
    restored = []
    restored_labels = []
    for record in MS3Record.from_buffer(bytes(v3), unpack_data=True, validate_crc=True):
        if record.formatversion != 3 or record.encoding != 5 or record.sourceid != sid:
            raise ValueError("unexpected regenerated miniSEED 3 metadata")
        restored.extend(record.datasamples)
        restored_labels.extend(iso_ns(sample_time(record.starttime, i, record.samprate))
                               for i in range(record.samplecnt))
    if restored != counts or restored_labels != labels:
        raise ValueError("libmseed's float64 conversion changed COLA samples or their time labels")

    v3_name = "cola-f64-v3.mseed"
    (directory / v3_name).write_bytes(v3)
    xml = REFERENCE / "cola.xml"
    cola = {"source_id": sid, "start_utc": records[0]["start_utc"], "sample_rate_hz": 20,
            "sample_count": len(counts), "records": records, "taper_fraction": anmo["taper_fraction"],
            "prefilter_hz": anmo["prefilter_hz"], "archive": archive,
            "float64_v3": {"file": v3_name, "sha256": hashlib.sha256(v3).hexdigest()},
            "stationxml": {"file": xml.name, "sha256": hashlib.sha256(xml.read_bytes()).hexdigest()},
            "counts_sha256_i32le": hashlib.sha256(np.asarray(counts, dtype="<i4").tobytes()).hexdigest()}
    if list(timestamps(cola)) != labels:
        raise ValueError("COLA record clock descriptions differ from libmseed's per-sample times")
    cola["velocity"] = vector_file(directory, "cola-velocity.f64le.gz", numpy_velocity(cola, counts, xml))
    manifest = {"software": {key: version(key) for key in ("numpy", "seismic-response", "pymseed")},
                "libmseed_version": pymseed.libmseed_version, "cola": cola, "anmo_window": window}
    (directory / "mseed.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(f"Generated independent references for {len(counts)} COLA samples and {end-first} ANMO samples.")


def check(cli, anmo):
    manifest = json.loads((REFERENCE / "mseed.json").read_text(encoding="utf-8"))
    cola = manifest["cola"]
    anmo_raw = checked_bytes(anmo["archive"])
    checked_bytes(cola["archive"])
    cola_v3 = checked_bytes(cola["float64_v3"])
    for trace in (anmo, cola):
        checked_bytes(trace["stationxml"])
    node = shutil.which("node")
    if not node or not cli.is_file():
        raise ValueError("put Node.js on PATH and supply the built CLI with --cli")

    def invoke(command, trace, path, *opts, data=None, status=0):
        args = [node, str(cli), command, str(REFERENCE / trace["stationxml"]["file"]),
                "--band", ",".join(map(str, trace["prefilter_hz"])), "--unit", "velocity",
                "--input", str(path), *opts]
        result = subprocess.run(args, input=data, capture_output=True, timeout=120)
        if result.returncode != status:
            raise ValueError(f"{command} exited {result.returncode}, expected {status}: "
                             f"{result.stderr.decode('utf-8', errors='replace').strip()}")
        return result

    for trace in (anmo, cola):
        archive = REFERENCE / trace["archive"]["file"]
        print(f"miniSEED 2: {archive.name}")
        result = invoke("correct-mseed", trace, archive)
        expected = read_vector(trace["velocity"], trace["sample_count"], "d")
        compare_trace(result.stdout.decode("utf-8"), trace, expected)

    # Present the intact records in reverse acquisition order to exercise sorting.
    blocks = [anmo_raw[i:i + 512] for i in range(0, len(anmo_raw), 512)]
    mixed = cola_v3 + b"".join(reversed(blocks))
    ambiguous = invoke("correct-mseed", cola, "-", data=mixed, status=1)
    if ambiguous.stdout or not all(station.encode() in ambiguous.stderr for station in ("ANMO", "COLA")):
        raise ValueError("mixed channels should produce a selection diagnostic naming both stations")
    print("miniSEED 3 float64: selected COLA from mixed-format stdin")
    result = invoke("correct-mseed", cola, "-", "--id", cola["source_id"], data=mixed)
    compare_trace(result.stdout.decode("utf-8"), cola, read_vector(cola["velocity"], cola["sample_count"], "d"))

    window = manifest["anmo_window"]
    first, end = window["first_sample"], window["end_sample"]
    labels = list(timestamps(anmo))
    expected = read_vector(window["velocity"], end - first, "d")
    local = {**anmo, "start_utc": labels[first], "sample_count": end-first}
    result = invoke("correct-mseed", anmo, "-", "--id", "IU.ANMO.00.BHZ", "--from", labels[first],
                    "--until", labels[end], data=mixed)
    binary_text = result.stdout.decode("utf-8")
    print(f"miniSEED event window: [{labels[first]}, {labels[end]})")
    compare_trace(binary_text, local, expected)
    counts = read_vector(anmo["counts"], anmo["sample_count"], "i")
    with TemporaryDirectory() as tmp:
        csv_path = Path(tmp) / "event.csv"
        write_counts(csv_path, local, counts[first:end])
        via_csv = invoke("correct-wave", anmo, csv_path).stdout.decode("utf-8")
    by_csv = [float(row["velocity_m_s"]) for row in csv.DictReader(io.StringIO(via_csv))]
    by_mseed = [float(row["velocity_m_s"]) for row in csv.DictReader(io.StringIO(binary_text))]
    if by_csv != by_mseed:
        raise ValueError("the binary and CSV paths produced different velocities on the same event window")
    print("PASS mixed-source selection, out-of-order records, half-open time bounds and CSV agreement")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, default=ROOT / "bin" / "stationresp.cjs")
    parser.add_argument("--regenerate", type=Path, metavar="DIR",
                        help="use libmseed, NumPy and seismic-response to rebuild the derived fixtures in DIR")
    args = parser.parse_args()
    anmo = json.loads((REFERENCE / "waveform.json").read_text(encoding="utf-8"))
    try:
        if args.regenerate:
            regenerate(args.regenerate, anmo)
        else:
            check(args.cli.resolve(), anmo)
    except (OSError, ValueError, KeyError, EOFError, csv.Error, ImportError, subprocess.TimeoutExpired) as exc:
        parser.exit(1, f"miniSEED reference check failed: {exc}\n")


if __name__ == "__main__":
    main()
