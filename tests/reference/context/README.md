# Real context around an event window

These references calibrate a wider interval of real samples, then crop to the requested half-open UTC window. The original miniSEED records and StationXML files are reused without modification from [Maule at ANMO](../zne/), [ANMO and COLA](../README.md). Their source URLs and SHA-256 hashes are recorded in the parent manifests and checked before every run.

| Case | Output interval (UTC, 2010-02-27) | Context on each side | Output rows |
| --- | --- | --- | --- |
| Maule Z/N/E | 06:53:15–06:54:15 | 30 s | 1,200 |
| Maule, nanosecond bounds | 06:53:15.123456789–06:54:15.234567891 | 30.000000123 s | 1,202 |
| ANMO vertical | 06:32:00–06:32:10 | 30 s | 200 |
| COLA, record-clock change | 06:33:20.019538500–06:33:30.019538500 | 20 s | 199 |

COLA has 199 samples in this precise half-open interval: its record clock moves by one microsecond inside the selection. Membership is checked against each sample's original timestamp, rather than assuming that duration multiplied by nominal rate is the output count.

The independent calculation uses libmseed to decode counts and original nanosecond clocks, NumPy for demeaning, tapering and Fourier transforms, seismic-response for instrument response, and ObsPy for sensor orientations and `rotate2zne`. Each sensor's real expanded interval is selected before calibration. Common nominal sample positions align the three axes; every original timestamp must be within 1 µs of its nominal position. The output is cropped only after calibration and rotation.

The band is 0.02 / 0.04 / 4 / 8 Hz and the taper is 0.05 per end. The gzip files contain little-endian signed int64 Unix nanoseconds followed by one float64 velocity, or three float64 Z/N/E velocities, in m/s. [manifest.json](manifest.json) records output counts, uncompressed hashes, bounds, context and software versions.

```sh
# Node.js and Python standard library: compare every output UTC and velocity,
# then read back SAC headers, samples, units, orientation and time differences.
python tests/context_reference.py

# Recompute independently; no StationResp output is used to create these files.
python -m pip install numpy==2.3.5 seismic-response==0.2.0 pymseed==1.1.0 obspy==1.5.2
python tests/context_reference.py --regenerate independent-context
python tests/context_reference.py --obspy

# Plot the practical effect on the same minute of the Maule recording.
python -m pip install matplotlib
python examples/context/plot.py event-context.png
```

The checked event windows contain 2,801 UTC rows and 7,605 velocities. The maximum double-precision difference is 7.45 × 10⁻²⁰ m/s. The eight exported SAC files preserve the event windows and are read by ObsPy 1.5.2; their maximum clock difference from the original timestamps is 0.894 µs.

For the 1,200-row Maule window, compare with the same samples cropped from the full three-minute calibration:

| Component | RMS difference, no context (µm/s) | RMS difference, 30 s each side (µm/s) |
| --- | ---: | ---: |
| Up | 1.874993 | 0.160490 |
| North | 0.938624 | 0.135840 |
| East | 2.028109 | 0.105803 |

The longer calibration is the comparison baseline for this recording. Context length depends on the signal, filter band and available continuous data; increasing context and comparing the event samples provides a practical convergence check.
