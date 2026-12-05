#!/usr/bin/env python3
"""Download a fresh copy of the EarthScope reference queries for comparison."""

import argparse
from datetime import datetime, timezone
import hashlib
import json
import math
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from urllib.parse import parse_qs, urlsplit
from urllib.request import Request, urlopen
from xml.etree import ElementTree

from reference_check import REFERENCE, ROOT, parse_fap


def validate(name, data, url):
    query = parse_qs(urlsplit(url).query)
    if name.endswith(".xml"):
        ns = {"s": "http://www.fdsn.org/xml/station/1"}
        document = ElementTree.fromstring(data)
        channels = document.findall(
            f"s:Network[@code='{query['net'][0]}']/s:Station[@code='{query['sta'][0]}']/"
            f"s:Channel[@locationCode='{query['loc'][0]}'][@code='{query['cha'][0]}']", ns,
        )
        if not channels or any(c.find("s:Response/s:Stage", ns) is None for c in channels):
            raise ValueError(f"{name}: the requested channel or its response stages are missing")
    else:
        points = parse_fap(data.decode("ascii"), name)
        if (len(points) != int(query["nfreq"][0])
                or not math.isclose(points[0][0], float(query["minfreq"][0]))
                or not math.isclose(points[-1][0], float(query["maxfreq"][0]))):
            raise ValueError(f"{name}: returned FAP grid differs from the requested grid")


def download_snapshot(output):
    manifest = json.loads((REFERENCE / "manifest.json").read_text(encoding="utf-8"))
    manifest["retrieved_utc"] = datetime.now(timezone.utc).date().isoformat()
    output.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix=".stationresp-", dir=output.parent) as temp:
        staged = Path(temp)
        for name, source in manifest["files"].items():
            url = source["url"]
            print(f"Fetching {name}", flush=True)
            request = Request(url, headers={"User-Agent": "stationresp-reference/1"})
            try:
                with urlopen(request, timeout=60) as response:
                    data = response.read()
                validate(name, data, url)
            except (OSError, ValueError, ElementTree.ParseError) as exc:
                raise ValueError(f"{name} from {url}\n  {exc}") from exc
            (staged / name).write_bytes(data)
            source["sha256"] = hashlib.sha256(data).hexdigest()

        (staged / "manifest.json").write_bytes((json.dumps(manifest, indent=2) + "\n").encode("utf-8"))
        output.mkdir(parents=True, exist_ok=True)
        # Publish complete files after all requests succeed, with the new manifest last.
        for name in [*manifest["files"], "manifest.json"]:
            (staged / name).replace(output / name)
    print(f"Downloaded {len(manifest['files'])} reference files to {output}.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / ".reference",
                        help="destination directory (default: .reference)")
    args = parser.parse_args()
    try:
        download_snapshot(args.output.resolve())
    except (OSError, ValueError) as exc:
        parser.exit(1, f"Download failed: {exc}\n")


if __name__ == "__main__":
    sys.exit(main())
