# Multi-station calibration across missing records

The inputs are the original EarthScope ANMO and COLA miniSEED 2 records dated 2010-02-27 06:30–06:35 UTC, already preserved in the parent directory. Each station contributes 6,000 samples at 20 Hz. Their StationXML files are combined into one inventory. Record bytes, timing corrections and counts remain as supplied by EarthScope. The existing manifests record download URLs, SHA-256 digests and data credits. [Original source files and credits](../README.md) · [ANMO provenance](../waveform.json) · [COLA provenance](../mseed.json)

The complete case reverses all 31 records to present two interleaved sources out of acquisition order. The missing-records case removes zero-based record index 7 from each station before reversing. These are deliberate dropout reproductions using original waveforms. The removed ANMO and COLA records contain 409 and 411 samples, producing 20.45 s and 20.55 s gaps respectively.

| Output segment | Station | First UTC | Last UTC | Samples |
| --- | --- | --- | --- | --- |
| 1 | ANMO | 06:30:00.019538 | 06:32:21.769538 | 2,836 |
| 2 | ANMO | 06:32:42.269538 | 06:34:59.969538 | 2,755 |
| 3 | COLA | 06:30:00.019538 | 06:32:06.819538 | 2,537 |
| 4 | COLA | 06:32:27.419538 | 06:34:59.969539 | 3,052 |

## Run the delivered command

```sh
python tests/archive_reference.py --write-example recordings
node bin/stationresp.cjs correct-archive recordings/stations.xml --input recordings/recordings.mseed --band 0.02,0.04,4,8 -o calibrated.csv
python tests/archive_reference.py
```

The offline checker compares the complete case's 12,000 samples and the four dropout segments' 11,180 samples. Every source ID, segment number, nanosecond UTC and velocity must agree with the independent reference. Maximum observed absolute differences are 2.18 × 10⁻²⁰ m/s and 3.22 × 10⁻²⁰ m/s respectively. Acceptance per sample is `1e-10 * segment_peak + 1e-8 * abs(reference)` m/s. Optional `--cli FILE` checks a separately downloaded command.

Plot the CLI result with `python examples/archive/plot.py archive-gaps.png` after installing Matplotlib. The script draws each segment separately and marks the missing intervals. [Rendered plot](../../../docs/archive-gaps.png)

## Independent reference

EarthScope libmseed 3.6.0 via pymseed 1.1.0 decodes every original record, derives each sample UTC, sorts each source and finds its continuous runs. NumPy 2.3.5 and seismic-response 0.2.0 separately calculate each run's velocity using its station response. Each run is demeaned and cosine tapered with a 0.05 fraction per end, padded to the next power of two at least twice its length, and deconvolved with the 0.02, 0.04, 4, 8 Hz cosine prefilter. The reference generator runs without calling StationResp. It reuses the independently implemented numerical procedure described for the single-channel recordings. [Numerical procedure](../README.md#five-minutes-of-ground-velocity)

The gzip reference files contain little-endian pairs of signed 64-bit Unix nanoseconds and binary64 velocity. Segments appear in the order recorded in `manifest.json`. The manifest includes per-segment count hashes, lengths and UTC bounds, assembled archive hashes, reference hashes and software versions. These records do not cross a leap second; leap-second segmentation is covered separately by the MoonBit regressions.

```sh
python -m pip install numpy==2.3.5 seismic-response==0.2.0 pymseed==1.1.0
python tests/archive_reference.py --regenerate .reference/archive
```

Compare the regenerated uncompressed hashes to the committed manifest. Response changes within a record, shared and inherited configuration bounds, ambiguous metadata, rate handovers, recorder aliases, overlapping records and isolated single samples are exercised by `mseed/batch_wbtest.mbt`. Those cases use constructed records with analytically controlled configuration changes.
