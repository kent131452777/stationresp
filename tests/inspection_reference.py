#!/usr/bin/env python3
"""Verify archive preflight against independently decoded EarthScope records."""
import argparse
from collections import defaultdict
import csv
import hashlib
import io
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import xml.etree.ElementTree as ET

from archive_reference import archive_bytes, inputs
from cli_command import cli_command
from mseed_reference import checked_bytes, iso_ns
from reference_check import REFERENCE, ROOT
from sac_reference import utc_ns

FIXTURE = REFERENCE / "inspection/manifest.json"


def cases():
    traces, records, xml = inputs()
    mseed = json.loads((REFERENCE / "mseed.json").read_text(encoding="utf-8"))
    v3 = checked_bytes(mseed["cola"]["float64_v3"])
    return xml, {
        "continuous": archive_bytes(records, "continuous"),
        "missing-records": archive_bytes(records, "missing-records"),
        "mixed-format": checked_bytes(traces["anmo"]["archive"]) + v3,
    }


def regenerate(destination, xml, archives):
    """Never invoke StationResp: derive the oracle from libmseed and ObsPy."""
    from importlib.metadata import version
    from pymseed import MS3Record, sample_time, libmseed_version
    from obspy import read
    manifest = {"software": {name: version(name) for name in ("pymseed", "obspy")},
                "libmseed_version": libmseed_version,
                "stationxml_sha256": hashlib.sha256(xml).hexdigest(), "cases": {}}
    for name, data in archives.items():
        by_source = defaultdict(list)
        offset, record_count = 0, 0
        for record in MS3Record.from_buffer(data, unpack_data=True, validate_crc=True):
            assert record.samplecnt == len(record.datasamples) and record.samprate == 20
            by_source[record.sourceid].append({
                "first": record.starttime,
                "last": sample_time(record.starttime, record.samplecnt - 1, record.samprate),
                "next": sample_time(record.starttime, record.samplecnt, record.samprate),
                "sample_count": record.samplecnt, "record_count": 1,
                "byte_offset": offset, "sample_rate_hz": record.samprate,
            })
            offset += record.reclen
            record_count += 1
        assert offset == len(data)
        spans, gaps = [], []
        for sid, records in sorted(by_source.items()):
            records.sort(key=lambda record: record["first"])
            groups = []
            previous = None
            for record in records:
                difference = record["first"] - previous["next"] if previous else 0
                # These upstream 20 Hz records carry microsecond clock updates.
                if not previous or abs(difference) > 2000:
                    groups.append({**record})
                    if previous:
                        assert difference > 0
                        gaps.append({"source_id": sid, "first_time": iso_ns(previous["next"]),
                                     "last_time": iso_ns(record["first"]), "duration_ns": difference,
                                     "byte_offset": record["byte_offset"]})
                else:
                    groups[-1]["last"] = record["last"]
                    groups[-1]["sample_count"] += record["sample_count"]
                    groups[-1]["record_count"] += 1
                previous = record
            for group in groups:
                spans.append({"source_id": sid, "first_time": iso_ns(group["first"]),
                              "last_time": iso_ns(group["last"]), "sample_rate_hz": group["sample_rate_hz"],
                              "sample_count": group["sample_count"], "record_count": group["record_count"]})
        if name != "mixed-format":
            # Upstream records are deliberately reversed. ObsPy's cleanup
            # merge joins adjacent records after sorting, without filling gaps.
            stream = read(io.BytesIO(data), format="MSEED").sort().merge(method=-1)
            assert len(stream) == len(spans)
            for trace, span in zip(stream, spans):
                assert trace.stats.npts == span["sample_count"]
                assert abs(trace.stats.starttime.ns - utc_ns(span["first_time"])) <= 2000
                assert abs(trace.stats.endtime.ns - utc_ns(span["last_time"])) <= 2000
            external_gaps = stream.get_gaps()
            assert len(external_gaps) == len(gaps)
            for gap, expected in zip(external_gaps, gaps):
                assert abs(gap[6] - expected["duration_ns"] / 1e9) <= 2e-6
                assert gap[7] == round(expected["duration_ns"] * 20 / 1e9)
        manifest["cases"][name] = {
            "archive_sha256": hashlib.sha256(data).hexdigest(),
            "record_count": record_count, "sample_count": sum(s["sample_count"] for s in spans),
            "spans": spans, "gaps": gaps,
        }
        print(f"Independent {name}: {record_count} records, {len(spans)} spans, {len(gaps)} gaps")
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")


def command(arguments, data=None, status=0):
    result = subprocess.run(cli_command(ROOT / "bin/stationresp.cjs") + arguments,
                            input=data, capture_output=True, timeout=90)
    assert result.returncode == status, result.stderr.decode("utf-8")
    assert not result.stderr, result.stderr.decode("utf-8")
    return result.stdout.decode("utf-8")


def verify(xml, archives):
    expected = json.loads(FIXTURE.read_text(encoding="utf-8"))
    assert hashlib.sha256(xml).hexdigest() == expected["stationxml_sha256"]
    with TemporaryDirectory(prefix="stationresp-inspection-") as directory:
        root = Path(directory)
        metadata = root / "stations.xml"
        metadata.write_bytes(xml)
        for name, data in archives.items():
            reference = expected["cases"][name]
            assert hashlib.sha256(data).hexdigest() == reference["archive_sha256"]
            report = json.loads(command(["inspect-mseed", str(metadata), "--input", "-"], data))
            assert report["schema_version"] == 1 and report["has_errors"] is False
            for key in ("record_count", "sample_count"):
                assert report[key] == reference[key], (name, key)
            assert len(report["spans"]) == len(reference["spans"])
            for span, ref in zip(report["spans"], reference["spans"]):
                assert {key: span[key] for key in ref} == ref, (span, ref)
                parts = span["source_id"].removeprefix("FDSN:").split("_")
                assert span["channel_id"] == ".".join(parts[:3] + ["".join(parts[3:])])
                # Use the reported inclusive last sample to select precisely
                # those samples for the real single-channel calibration API.
                output = command(["correct-mseed", str(metadata), "--input", "-", "--id", span["source_id"],
                                  "--from", span["first_time"], "--until", iso_ns(utc_ns(span["last_time"]) + 1),
                                  "--band", "0.02,0.04,4,8"], data)
                rows = list(csv.reader(io.StringIO(output)))[1:]
                assert len(rows) == span["sample_count"]
                assert rows[0][1] == span["first_time"] and rows[-1][1] == span["last_time"]
            assert len(report["issues"]) == len(reference["gaps"])
            for issue, gap in zip(report["issues"], reference["gaps"]):
                assert issue["kind"] == "gap" and issue["severity"] == "warning"
                for key in ("source_id", "first_time", "last_time", "byte_offset"):
                    assert issue[key] == gap[key], (name, key, issue[key], gap[key])
                assert abs(issue["duration_seconds"] - gap["duration_ns"] / 1e9) < 1e-9
            print(f"PASS inspect {name}: {report['record_count']} records, {report['sample_count']} samples, "
                  f"{len(report['spans'])} spans; every reported span calibrates")
        # Deliberately break two independent metadata matches, preserving data.
        tree = ET.fromstring(xml)
        for network in tree.findall("{*}Network"):
            for station in list(network.findall("{*}Station")):
                if station.attrib["code"] == "ANMO":
                    network.remove(station)
                else:
                    for channel in station.findall("{*}Channel"):
                        channel.find("{*}SampleRate").text = "40"
        metadata.write_bytes(ET.tostring(tree))
        failed = json.loads(command(["inspect-mseed", str(metadata), "--input", "-"], archives["continuous"], status=2))
        assert failed["has_errors"] is True and failed["sample_count"] == 12000
        assert {issue["kind"] for issue in failed["issues"]} == {"metadata", "sample_rate"}
        assert len(failed["spans"]) == 2 and len(failed["issues"]) == 2
        print("PASS inspect two independent StationXML problems in one report")

        # A contradictory inherited interval is still a source-specific
        # metadata error; it must not discard the independent COLA problem.
        tree = ET.fromstring(xml)
        for station in tree.findall("{*}Network/{*}Station"):
            if station.attrib["code"] == "ANMO":
                station.set("endDate", "2007-01-01T00:00:00Z")
            else:
                station.find("{*}Channel/{*}SampleRate").text = "40"
        metadata.write_bytes(ET.tostring(tree))
        failed = json.loads(command(["inspect-mseed", str(metadata), "--input", "-"], archives["continuous"], status=2))
        assert failed["sample_count"] == 12000 and len(failed["spans"]) == 2
        assert {issue["kind"] for issue in failed["issues"]} == {"metadata", "sample_rate"}
        assert len(failed["issues"]) == 2

        # Controlled metadata reassignment on the original ANMO samples.
        anmo = (REFERENCE / "anmo.mseed").read_bytes()
        tree = ET.fromstring((REFERENCE / "anmo.xml").read_bytes())
        network = tree.find("{*}Network")
        station = network.find("{*}Station")
        moved = ET.fromstring(ET.tostring(station))
        moved.set("code", "NEXT")
        boundary = "2010-02-27T06:30:00.519538000Z"
        for channel in (station.find("{*}Channel"), moved.find("{*}Channel")):
            channel.set("sourceID", "FDSN:IU_ANMO_00_B_H_Z")
        station.find("{*}Channel").set("endDate", boundary)
        moved.find("{*}Channel").set("startDate", boundary)
        network.append(moved)
        metadata.write_bytes(ET.tostring(tree))
        for selected in ("IU.ANMO.00.BHZ", "IU.NEXT.00.BHZ"):
            report = json.loads(command(["inspect-mseed", str(metadata), "--input", "-", "--id", selected,
                                         "--until", "2010-02-27T06:30:01Z"], anmo))
            assert report["sample_count"] == 10 and len(report["spans"]) == 1
            assert report["spans"][0]["channel_id"] == selected

        # Remove exactly the second real record, and put a response handover
        # at the third record. The 368 missing old-epoch samples remain a gap.
        tree = ET.fromstring((REFERENCE / "anmo.xml").read_bytes())
        station = tree.find("{*}Network/{*}Station")
        old = station.find("{*}Channel")
        new = ET.fromstring(ET.tostring(old))
        boundary = "2010-02-27T06:30:39.369538000Z"
        old.set("endDate", boundary)
        new.set("startDate", boundary)
        station.append(new)
        metadata.write_bytes(ET.tostring(tree))
        report = json.loads(command(["inspect-mseed", str(metadata), "--input", "-"], anmo[:512] + anmo[1024:]))
        gaps = [issue for issue in report["issues"] if issue["kind"] == "gap"]
        assert len(gaps) == 1 and abs(gaps[0]["duration_seconds"] - 18.4) < 1e-9
        assert gaps[0]["first_time"] == "2010-02-27T06:30:20.969538000Z"
        assert gaps[0]["last_time"] == boundary
        print("PASS inspect inherited conflict, exact alias handover and 368 missing samples before replacement")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--regenerate", type=Path, help="derive an oracle using libmseed and ObsPy")
    args = parser.parse_args()
    xml, archives = cases()
    if args.regenerate:
        regenerate(args.regenerate, xml, archives)
    else:
        verify(xml, archives)


if __name__ == "__main__":
    main()
