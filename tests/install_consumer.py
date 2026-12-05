#!/usr/bin/env python3
"""Use the packaged module from an independent consumer, locally or from MoonCakes."""

import argparse
import math
import re
from pathlib import Path
import shutil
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
    """Embed a real record so that the same consumer runs on JS and Wasm-GC without filesystem I/O."""
    example = consumer / "archive"
    example.mkdir()
    (example / "moon.pkg").write_text(
        f'import {{ "{name}" @station, "{name}/mseed" @archive, }}\npkgtype(kind: "executable")\n',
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
}}
"""
    (example / "main.mbt").write_text(program, encoding="utf-8")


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
        for target in ("js", "wasm-gc"):
            output = run([moon, "run", ".", "--target", target, "--frozen", "--deny-warn"], consumer)
            match = re.fullmatch(
                r"XX\.LAB\.00\.BHZ\s+response = ([-0-9.eE+]+) \+ \(([-0-9.eE+]+)\)i counts/\(m/s\)\s*",
                output,
            )
            if not match or not all(math.isclose(float(x), y, abs_tol=1e-12)
                                    for x, y in zip(match.groups(), (1, -1))):
                raise ValueError(f"unexpected consumer output on {target}: {output!r}")
            print(f"PASS {name}@{version} in an independent {target} consumer: H = 1 - i")
            output = run([moon, "run", "archive", "--target", target, "--frozen", "--deny-warn"], consumer)
            expected = ["FDSN:IU_ANMO_00_B_H_Z", "20", "2010-02-27T06:30:00.019538000Z",
                        "2010-02-27T06:30:00.969538000Z"]
            if output.splitlines() != expected:
                raise ValueError(f"unexpected archive consumer output on {target}: {output!r}")
            print(f"PASS {name}/mseed on {target}: selected 20 timestamped samples from the ANMO archive")


if __name__ == "__main__":
    main()
