#!/usr/bin/env python3
"""Use the packaged module from an independent consumer, locally or from MoonCakes."""

import argparse
import base64
import gzip
import math
import re
from pathlib import Path
import shutil
import struct
import subprocess
from tempfile import TemporaryDirectory
import zipfile

ROOT = Path(__file__).resolve().parents[1]


def run(command, cwd):
    result = subprocess.run(command, cwd=cwd, encoding="utf-8", errors="replace",
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=240)
    if result.returncode:
        raise RuntimeError(f"{' '.join(map(str, command))} failed\n{result.stdout}{result.stderr}")
    return result.stdout


def write_archive_example(package, consumer, name):
    """Embed a real record so that the same consumer runs on all four backends without filesystem I/O."""
    example = consumer / "single"
    example.mkdir()
    (example / "moon.pkg").write_text(
        f'import {{ "{name}" @station, "{name}/mseed" @archive, "{name}/sac", }}\npkgtype(kind: "executable")\n',
        encoding="utf-8",
    )
    fixtures = package / "tests" / "reference"
    xml = "\n".join("    #|" + line for line in (fixtures / "anmo.xml").read_text(encoding="utf-8").splitlines())
    # In this archived miniSEED 2 sample the record size is 512 bytes.
    first_record = (fixtures / "anmo.mseed").read_bytes()[:512]
    values = ", ".join(f"0x{byte:02x}" for byte in first_record)
    program = f"""fn main {{
  let xml =
{xml}
  let inventory = @station.parse(xml).unwrap()
  let record = Bytes::from_array([{values}])
  let trace = @archive.calibrate(
    inventory, record, {{ low_stop: 0.0, low_pass: 0.5, high_pass: 4.0, high_stop: 8.0 }},
    until="2010-02-27T06:30:01Z",
  ).unwrap()
  println(trace.source_id)
  println(trace.values.length())
  println(trace.times[0])
  println(trace.times[trace.times.length() - 1])
  let split = @archive.calibrate_archive(
    inventory, record,
    {{ low_stop: 0.0, low_pass: 0.5, high_pass: 4.0, high_stop: 8.0 }},
    until="2010-02-27T06:30:01Z",
  ).unwrap()
  assert_eq(split.length(), 1)
  assert_eq(split[0].times, trace.times)
  assert_eq(split[0].values, trace.values)
  println("batch API agrees sample for sample")
  let inspection = @archive.inspect_archive(inventory, record,
    until="2010-02-27T06:30:01Z",
  ).unwrap()
  assert_false(inspection.has_errors)
  assert_eq(inspection.record_count, 1)
  assert_eq(inspection.sample_count, 20L)
  assert_eq(inspection.spans.length(), 1)
  assert_eq(inspection.spans[0].first_time, trace.times[0])
  assert_eq(inspection.spans[0].last_time, trace.times[19])
  assert_eq(inspection.spans[0].channel_id, Some("IU.ANMO.00.BHZ"))
  assert_eq(inspection.issues.length(), 0)
  println("archive inspection matches calibrated sample coverage")
  let sacs = @archive.calibrate_sac(@station.parse_oriented(xml).unwrap(), record,
    {{ low_stop: 0.0, low_pass: 0.5, high_pass: 4.0, high_stop: 8.0 }},
    until="2010-02-27T06:30:01Z",
  ).unwrap()
  let encoded = @sac.encode(
    {{ network: "IU", station: "ANMO", location: "00", channel: "BHZ", sample_rate: 20.0,
       azimuth: Some(0.0), dip: Some(-90.0) }}, trace.times, trace.values, Velocity,
  ).unwrap()
  assert_eq(sacs.length(), 1)
  assert_eq(sacs[0].data, encoded.data)
  assert_eq(sacs[0].data.unsafe_read_uint32_le(76 * 4), 6U)
  assert_eq(sacs[0].data.length(), 712)
  println("SAC library and archive export agree")
  let band : @station.Band = {{ low_stop: 0.0, low_pass: 0.5, high_pass: 4.0, high_stop: 8.0 }}
  let expanded = @archive.calibrate(inventory, record, band,
    from="2010-02-27T06:30:00Z", until="2010-02-27T06:30:03Z",
  ).unwrap()
  let event = @archive.calibrate(inventory, record, band,
    from="2010-02-27T06:30:01Z", until="2010-02-27T06:30:02Z", context_seconds=1.0,
  ).unwrap()
  assert_eq(event.times, expanded.times[20:40].to_owned())
  assert_eq(event.values, expanded.values[20:40].to_owned())
  let event_sac = @archive.calibrate_sac(@station.parse_oriented(xml).unwrap(), record, band,
    from="2010-02-27T06:30:01Z", until="2010-02-27T06:30:02Z", context_seconds=1.0,
  ).unwrap()
  let event_encoded = @sac.encode(
    {{ network: "IU", station: "ANMO", location: "00", channel: "BHZ", sample_rate: 20.0,
       azimuth: Some(0.0), dip: Some(-90.0) }}, event.times, event.values, Velocity,
  ).unwrap()
  assert_eq(event_sac[0].data, event_encoded.data)
  println("event context and SAC match expanded calibration")
}}
"""
    (example / "main.mbt").write_text(program, encoding="utf-8")


def write_zne_example(package, consumer, name):
    """Exercise the published three-axis API with the full Maule event fixture."""
    example = consumer / "zne"
    example.mkdir()
    (example / "moon.pkg").write_text(
        f'import {{ "{name}" @station, "{name}/mseed" @archive, "{name}/rotation", "moonbitlang/core/encoding/base64", }}\n'
        'pkgtype(kind: "executable")\n', encoding="utf-8",
    )
    fixture = package / "tests/reference/zne"
    xml = "\n".join("    #|" + line for line in (fixture / "anmo.xml").read_text(encoding="utf-8").splitlines())
    encoded = base64.b64encode((fixture / "anmo.mseed").read_bytes()).decode("ascii")
    program = f'''fn main {{
  let xml =
{xml}
  let inventory = @station.parse_oriented(xml).unwrap()
  let bytes = try! @base64.decode("{encoded}")
  let bh1 = bytes[:17*512].to_owned()
  let bh2 = bytes[17*512:33*512].to_owned()
  let bhz = bytes[33*512:].to_owned()
  let inspection = @archive.inspect_archive(@station.parse(xml).unwrap(), bh2, extra_inputs=[bhz,bh1],
    from="2010-02-27T06:52:00Z", until="2010-02-27T06:55:00Z",
  ).unwrap()
  assert_false(inspection.has_errors)
  assert_eq(inspection.sample_count, 10800L)
  assert_eq(inspection.spans.length(), 3)
  let partial = bytes[:4*512].to_owned() + bytes[5*512:24*512].to_owned() +
    bytes[25*512:46*512].to_owned() + bytes[47*512:].to_owned()
  let channels = ["IU.ANMO.00.BHZ", "IU.ANMO.00.BH1", "IU.ANMO.00.BH2"]
  let filter : @station.Band = {{ low_stop: 0.02, low_pass: 0.04, high_pass: 4.0, high_stop: 8.0 }}
  let runs = @archive.calibrate_zne_archive(inventory, partial, channels, filter).unwrap()
  assert_eq(runs.map(r => r.times.length()), [726, 552, 884, 738])
  assert_eq(runs[2].times[0], "2010-02-27T06:53:27.719539000Z")
  let files = @archive.calibrate_zne_archive_sac(inventory, partial, channels, filter).unwrap()
  assert_eq(files.length(), 12)
  for i, file in files {{
    let times = runs[i / 3].times
    assert_eq(file.sample_count, times.length())
    assert_eq(file.first_time, times[0])
    assert_eq(file.last_time, times[times.length()-1])
    assert_eq(file.channel_id, "IU.ANMO.00." + ["Z","N","E"][i % 3])
  }}
  println(runs[2].up[442])
  println(runs[2].north[442])
  println(runs[2].east[442])
  let trace = @archive.calibrate_zne(inventory, bytes,
    ["IU.ANMO.00.BH2", "IU.ANMO.00.BHZ", "IU.ANMO.00.BH1"],
    {{ low_stop: 0.02, low_pass: 0.04, high_pass: 4.0, high_stop: 8.0 }},
    from="2010-02-27T06:52:00Z", until="2010-02-27T06:55:00Z",
  ).unwrap()
  let separate = @archive.calibrate_zne(inventory, bhz,
    ["IU.ANMO.00.BH2", "IU.ANMO.00.BHZ", "IU.ANMO.00.BH1"], filter,
    extra_inputs=[bh1,bh2], from="2010-02-27T06:52:00Z", until="2010-02-27T06:55:00Z",
  ).unwrap()
  assert_eq(separate.times, trace.times)
  assert_eq(separate.up, trace.up)
  assert_eq(separate.north, trace.north)
  assert_eq(separate.east, trace.east)
  let peak = @rotation.horizontal_peak(separate.north[:], separate.east[:]).unwrap()
  assert_eq(separate.times[peak.index], "2010-02-27T06:54:05.569539000Z")
  assert_true((peak.magnitude - 2.61299920079e-5).abs() < 1.0e-13)
  assert_true((peak.azimuth_deg.unwrap() - 330.55173096).abs() < 1.0e-7)
  println(trace.times.length())
  println(trace.times[0])
  println(trace.times[trace.times.length() - 1])
  println(trace.times[1800])
  println(trace.up[1800])
  println(trace.north[1800])
  println(trace.east[1800])
  let event = @archive.calibrate_zne(inventory, bytes,
    ["IU.ANMO.00.BH2", "IU.ANMO.00.BHZ", "IU.ANMO.00.BH1"],
    {{ low_stop: 0.02, low_pass: 0.04, high_pass: 4.0, high_stop: 8.0 }},
    from="2010-02-27T06:53:15Z", until="2010-02-27T06:54:15Z", context_seconds=30.0,
  ).unwrap()
  println(event.times.length())
  println(event.times[0])
  println(event.times[event.times.length() - 1])
  println(event.times[600])
  println(event.up[600])
  println(event.north[600])
  println(event.east[600])
  let sacs = @archive.calibrate_zne_sac(inventory, bytes,
    ["IU.ANMO.00.BH2", "IU.ANMO.00.BHZ", "IU.ANMO.00.BH1"],
    {{ low_stop: 0.02, low_pass: 0.04, high_pass: 4.0, high_stop: 8.0 }},
    from="2010-02-27T06:53:15Z", until="2010-02-27T06:54:15Z", context_seconds=30.0,
  ).unwrap()
  assert_eq(sacs.length(), 3)
  for sac in sacs {{
    assert_eq(sac.sample_count, 1200)
    assert_eq(sac.first_time, event.times[0])
    assert_eq(sac.last_time, event.times[1199])
  }}
}}
'''
    (example / "main.mbt").write_text(program, encoding="utf-8")
    row = struct.Struct("<qddd")
    with gzip.open(fixture / "anmo-zne.bin.gz", "rb") as reference:
        reference.seek(1800 * row.size)
        full = row.unpack(reference.read(row.size))[1:]
    with gzip.open(package / "tests/reference/context/maule-30s.bin.gz", "rb") as reference:
        reference.seek(600 * row.size)
        event = row.unpack(reference.read(row.size))[1:]
    with gzip.open(package / "tests/reference/zne-archive/separate.bin.gz", "rb") as reference:
        reference.seek((726 + 552 + 442) * row.size)
        split = row.unpack(reference.read(row.size))[1:]
    return full, event, split


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--registry", action="store_true", help="install the version in moon.mod from MoonCakes")
    args = parser.parse_args()
    moon = shutil.which("moon")
    if not moon:
        raise SystemExit("Add the MoonBit toolchain to PATH.")
    manifest = (ROOT / "moon.mod").read_text(encoding="utf-8")
    name = re.search(r'^name = "([^"]+)"', manifest, re.M)[1]
    version = re.search(r'^version = "([^"]+)"', manifest, re.M)[1]

    with TemporaryDirectory(prefix="stationresp-consumer-") as tmp:
        work = Path(tmp)
        consumer = work / "consumer"
        consumer.mkdir()
        (consumer / "moon.mod").write_text(
            f'name = "local/downstream"\nversion = "0.1.0"\nimport {{ "{name}@{version}", }}\n',
            encoding="utf-8",
        )
        (consumer / "moon.pkg").write_text(
            f'import {{ "{name}" @station, }}\npkgtype(kind: "executable")\n',
            encoding="utf-8",
        )
        if args.registry:
            (consumer / "main.mbt").write_text('fn main { ignore(@station.parse("")) }\n', encoding="utf-8")
            run([moon, "update"], consumer)
            run([moon, "check", "--target", "js"], consumer)
            package = consumer / ".mooncakes" / name
            if not re.search(rf'^version\s*=\s*"{re.escape(version)}"\s*$',
                             (package / "moon.mod").read_text(encoding="utf-8"), re.M):
                raise ValueError(f"registry did not resolve {name}@{version}")
        else:
            run([moon, "package", "--frozen", "--target-dir", str(work / "build")], ROOT)
            archives = list((work / "build" / "publish").glob("*.zip"))
            if len(archives) != 1:
                raise ValueError(f"expected one packaged module, found {archives}")
            package = work / "stationresp"
            with zipfile.ZipFile(archives[0]) as archive:
                archive.extractall(package)
            shutil.copytree(ROOT / ".mooncakes", work / ".mooncakes")
            run([moon, "work", "init", "stationresp", "consumer"], work)
        shutil.copyfile(package / "examples" / "response" / "main.mbt", consumer / "main.mbt")
        write_archive_example(package, consumer, name)
        expected_zne = write_zne_example(package, consumer, name)
        for target in ("js", "wasm-gc", "wasm", "native"):
            output = run([moon, "run", ".", "--target", target, "--frozen", "--deny-warn"], consumer)
            match = re.fullmatch(
                r"XX\.LAB\.00\.BHZ\s+response = ([-0-9.eE+]+) \+ \(([-0-9.eE+]+)\)i counts/\(m/s\)\s*",
                output,
            )
            if not match or not all(math.isclose(float(x), y, abs_tol=1e-12)
                                    for x, y in zip(match.groups(), (1, -1))):
                raise ValueError(f"unexpected consumer output on {target}: {output!r}")
            print(f"PASS {name}@{version} in an independent {target} consumer: H = 1 - i")
            output = run([moon, "run", "single", "--target", target, "--frozen", "--deny-warn"], consumer)
            expected = ["FDSN:IU_ANMO_00_B_H_Z", "20", "2010-02-27T06:30:00.019538000Z",
                        "2010-02-27T06:30:00.969538000Z", "batch API agrees sample for sample",
                        "archive inspection matches calibrated sample coverage",
                        "SAC library and archive export agree", "event context and SAC match expanded calibration"]
            if output.splitlines() != expected:
                raise ValueError(f"unexpected archive consumer output on {target}: {output!r}")
            print(f"PASS {name}/mseed on {target}: selected 20 timestamped samples from the ANMO archive")
            output = run([moon, "run", "zne", "--target", target, "--frozen", "--deny-warn"], consumer)
            lines = output.splitlines()
            if (len(lines) != 17 or not all(math.isclose(float(got), want, rel_tol=1e-8, abs_tol=1e-13)
                                            for got, want in zip(lines[:3], expected_zne[2]))):
                raise ValueError(f"unexpected interrupted ZNE calibration on {target}: {output!r}")
            print(f"PASS {name}/mseed on {target}: 4 interrupted Maule segments, independent vector, 12 SAC files")
            lines = lines[3:]
            if (len(lines) != 14 or lines[:4] != ["3600", "2010-02-27T06:52:00.019538000Z",
                                                "2010-02-27T06:54:59.969539000Z",
                                                "2010-02-27T06:53:30.019539000Z"] or
                    not all(math.isclose(float(got), want, rel_tol=1e-8, abs_tol=1e-13)
                            for got, want in zip(lines[4:7], expected_zne[0]))):
                raise ValueError(f"unexpected ZNE calibration on {target}: {output!r}")
            print(f"PASS {name}/mseed on {target}: 3 separate files match 3,600 Maule rows, UTC bounds and independent midpoint vector")
            if (lines[7:11] != ["1200", "2010-02-27T06:53:15.019538000Z",
                               "2010-02-27T06:54:14.969539000Z", "2010-02-27T06:53:45.019538000Z"] or
                    not all(math.isclose(float(got), want, rel_tol=1e-8, abs_tol=1e-13)
                            for got, want in zip(lines[11:], expected_zne[1]))):
                raise ValueError(f"unexpected event context on {target}: {output!r}")
            print(f"PASS {name}/mseed on {target}: event context on all four public calibration APIs")


if __name__ == "__main__":
    main()
