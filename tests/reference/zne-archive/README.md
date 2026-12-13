# Interrupted three-component recording at IU.ANMO.00

These experiments start with the [unaltered Maule event recording and StationXML](../zne/). The gaps are controlled omissions from the original 51 records, **not** outages reported by the station. Keep each surviving 512-byte Steim-2 record intact and reverse the record order. The [manifest](manifest.json) lists the SHA-256 of each modified input, the UTC bounds of every output segment and the digest of its uncompressed reference.

| Experiment | Removed record indexes, zero based | Common sample counts at 20 Hz | Geographic SAC files |
| --- | --- | --- | --- |
| Separate gaps | 4, 24, 46 | 726 + 552 + 884 + 738 = 2,900 | 12 |
| Overlapping gaps | 4, 21, 37 | 664 + 2,552 = 3,216 | 6 |

## Run the first experiment

From the repository root, use a new directory for the input files. The release also includes `zne-archive-example.zip` with these inputs, the resulting CSV, the SAC files and their manifest.

```sh
python tests/zne_archive_reference.py --write-example interrupted
node bin/stationresp.cjs correct-zne-archive interrupted/anmo.xml --input interrupted/gapped.mseed --channels IU.ANMO.00.BH1,IU.ANMO.00.BH2,IU.ANMO.00.BHZ --band 0.02,0.04,4,8 -o segments.csv
node bin/stationresp.cjs correct-zne-archive interrupted/anmo.xml --input interrupted/gapped.mseed --channels IU.ANMO.00.BH1,IU.ANMO.00.BH2,IU.ANMO.00.BHZ --band 0.02,0.04,4,8 --format sac -o segments-sac
```

## Check both experiments offline

```sh
python tests/zne_archive_reference.py
```

The check compares segment numbers, every BH1 UTC and every Z/N/E velocity against the independent references. Each decompressed row uses the [same layout](../zne/#rebuild-the-independent-references) as the continuous experiment. The absolute tolerance in m/s is `1e-10 × segment component peak + 1e-8 × abs(reference sample)`. Each SAC trace must agree with the CSV converted to nm/s and rounded to binary32. The check also verifies header timing, orientation, statistics and channel identity. Add `--obspy` to read each file with ObsPy.

## Recompute the reference without StationResp

Install the [pinned scientific packages](../zne/#rebuild-the-independent-references), then run the following command.

```sh
python tests/zne_archive_reference.py --regenerate .reference/zne-archive
```

libmseed decodes each time and count. The independent calculation maps the three clocks to the nearest 50 ms positions, checking that each timestamp is within 1 µs of its assigned position on this recording. It intersects the sets of occupied positions and partitions the result into contiguous runs. Within each run and for each axis, NumPy removes the mean, tapers both ends and performs the Fourier transforms. EarthScope seismic-response supplies the complex response. ObsPy reads the orientations and rotates the velocities. The output carries the measured BH1 times, including their microsecond changes. This grid assignment is specific to this reference recording.

Waveforms and station metadata courtesy of Albuquerque Seismological Laboratory/USGS, Global Seismograph Network (GSN – IRIS/USGS), 1988, via EarthScope Consortium and the NSF National Geophysical Facility. [Network DOI](https://doi.org/10.7914/SN/IU) · [Data use](../README.md#credit-and-data-use)
