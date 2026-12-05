# The 2010 Maule earthquake recorded at Albuquerque

The magnitude 8.8 Maule earthquake occurred on 27 February 2010 at 06:34:11.530 UTC. The IU.ANMO station in New Mexico recorded the three minutes from 06:52 to 06:55 UTC in this fixture. Its epicentral distance was 77.64°. At that distance and the reported depth of 22.9 km, ObsPy's iasp91 model predicts P at about 06:46:06 and S at 06:55:57 UTC. [USGS event](https://earthquake.usgs.gov/earthquakes/eventpage/official20100227063411530_30/technical) · [ObsPy travel-time calculation](https://docs.obspy.org/packages/obspy.taup.html)

`anmo.mseed` and `anmo.xml` preserve the EarthScope service response bodies retrieved on 5 December 2026. The station metadata applies from June 2008 to February 2011. Each channel supplies 3,600 counts at 20 Hz. Across the three channels, 3,039 sample positions have a 1 µs spread in their recorded times. Output uses the BH1 clock, including its record-to-record offsets. The first sample is 06:52:00.019538000 UTC and the last is 06:54:59.969539000 UTC. [EarthScope waveform request](https://service.earthscope.org/fdsnws/dataselect/1/query?net=IU&sta=ANMO&loc=00&cha=BH1,BH2,BHZ&start=2010-02-27T06:52:00&end=2010-02-27T06:55:00) · [StationXML request](https://service.earthscope.org/fdsnws/station/1/query?net=IU&sta=ANMO&loc=00&cha=BH1,BH2,BHZ&start=2010-02-27T06:52:00&end=2010-02-27T06:55:00&level=response&format=xml) · [Source and reference SHA-256 digests](manifest.json)

| Channel | Azimuth clockwise from north | Dip down from horizontal | miniSEED records | Counts, min to max |
| --- | ---: | ---: | ---: | ---: |
| IU.ANMO.00.BH1 | 328° | 0° | 17 | 225,783 to 431,435 |
| IU.ANMO.00.BH2 | 58° | 0° | 16 | −36,437 to 68,409 |
| IU.ANMO.00.BHZ | 0° | −90° | 18 | −214,291 to 86,646 |

After calibration and rotation, the absolute peak velocities are 39.4646 µm/s up, 22.7540 µm/s north and 18.8554 µm/s east. The strongest horizontal motion is 26.1300 µm/s at 06:54:05.569539 UTC, toward azimuth 330.55°. Treating BH1 as north and BH2 as east would report 2.55° for the same motion, a 32° clockwise error. Over the full recording the RMS magnitude of this horizontal error is 55.13% of the reference horizontal vector's RMS magnitude.

## Reproduce the comparison

With Python 3.9 or newer and Node.js on the path, the offline check compares every timestamp and all three velocity columns against the frozen references. It runs the full archive with two different channel orders.

```sh
python tests/zne_reference.py
```

A second comparison passes eight original records to the CLI in mixed acquisition order. On the full recording's zero-based sample grid, BH1 covers `[514, 1204)`, BH2 covers `[816, 1274)` and BHZ covers `[456, 1105)`. Their common 289 samples have their own mean, taper and Fourier transform. This checks that all three channels are trimmed to common coverage before calibration.

## Rebuild the independent references

The reference uses EarthScope's libmseed to decode counts and timestamps. For each channel, NumPy removes its mean over the common window, applies a 5% half-cosine taper at each end and zero-pads the signal for a real FFT. The full window has 179 tapered samples at each end and an 8,192-point FFT. Each passband coefficient receives the 0.02, 0.04, 4, 8 Hz cosine prefilter and is divided by its own channel's complex response from EarthScope's seismic-response. The inverse FFT gives sensor-axis velocities in m/s. ObsPy reads each channel's azimuth and dip from this StationXML epoch and its `rotate2zne` returns up, north and east. [Calibration calculation](../../waveform_reference.py) · [EarthScope libmseed bindings](https://pypi.org/project/pymseed/1.1.0/) · [EarthScope seismic-response](https://pypi.org/project/seismic-response/0.2.0/) · [ObsPy rotation implementation](https://github.com/obspy/obspy/blob/1.5.2/obspy/signal/rotate.py)

To regenerate both gzip files in a separate directory, use Python 3.11 or newer with the pinned packages.

```sh
python -m pip install pymseed==1.1.0 numpy==2.3.5 seismic-response==0.2.0 obspy==1.5.2
python tests/zne_reference.py --regenerate .reference/zne-oracle
```

Each decompressed file contains 32-byte rows in Python `struct` format `<qddd`. The first value is the signed 64-bit Unix timestamp in nanoseconds, followed by three little-endian binary64 velocities in up, north, east order. Floating-point libraries can differ in their least significant bits. The offline comparison accepts an absolute error up to `1e-10 × component_peak + 1e-8 × abs(reference_sample)` m/s independently on each axis.

Waveform and station metadata credit goes to the Albuquerque Seismological Laboratory/USGS, Global Seismograph Network (GSN – IRIS/USGS), 1988. EarthScope Consortium supplied the archive through the NSF National Geophysical Facility. [Network DOI](https://doi.org/10.7914/SN/IU) · [EarthScope citation guidance](https://www.earthscope.org/how-to-cite/) · [Data-use details](../README.md#credit-and-data-use)
