# EarthScope response fixtures

These snapshots pair FDSN StationXML with frequency, amplitude and phase (FAP) tables computed by EarthScope's `evalresp` web service. EarthScope evaluates a SEED RESP representation from its archive. Evaluating the StationXML against those tables checks two independent paths from the archived metadata to a response. The exact request URL and SHA-256 digest for each file are in [manifest.json](manifest.json). [Station service](https://service.earthscope.org/fdsnws/station/1/) · [How the evalresp service works](https://service.earthscope.org/irisws/evalresp/docs/1/help/)

## Stations and epochs

| StationXML file | Channel and observation time (UTC) | What the curves exercise |
| --- | --- | --- |
| `anmo.xml` | `IU.ANMO.00.BHZ` on 2010-02-27 at 06:30:00 | Three stages, including a digital coefficient filter with a timing correction. |
| `cola.xml` | `IU.COLA.00.BHZ` on 2010-02-27 at 06:30:00 | Four stages, including two analog pole-zero stages and an FIR with a timing correction. The published velocity phase reaches −562.3016° at 9 Hz. |
| `anmo-epochs.xml` | `IU.ANMO.00.BHZ` on 2008-06-30 at 19:59:59 and 20:00:01 | A six-stage response gives way to a three-stage response at 20:00:00. At 0.1 Hz the velocity gain changes from 940,457,800 to 3,776,895,000 counts per m/s. |

The 2010 tables each contain 31 logarithmically spaced frequencies from 0.0001 to 9 Hz. Both channels sample at 20 Hz. The grid reaches from the low-frequency roll-off through the passband to just below the 10 Hz Nyquist frequency. EarthScope evaluated displacement, velocity and acceleration separately. Both instruments document native input in m/s, so their native and velocity responses share the same expected table. The two 2008 tables contain 0.01, 0.1 and 1 Hz.

## Reproduce the comparison

Run the offline check from the repository root with Python 3.9 or newer and Node.js on `PATH`. It uses `bin/stationresp.cjs` by default.

```sh
python tests/reference_check.py
```

The check verifies file hashes and compares frequency, amplitude, wrapped phase and complex response. Each FAP file contains seven significant digits per column. The tolerances are 0.0003% in amplitude, 0.0002° in phase modulo 360° and 0.0006% in complex error relative to the reference amplitude. These allow for rounding of both the published frequencies and the output values. The tabulated amplitudes are counts per requested unit of ground motion.

To retrieve the same service queries for comparison, run the following commands from the repository root. `refresh_reference.py` saves the responses and a new manifest under `.reference`. EarthScope includes a request timestamp in StationXML, and station operators may revise historical responses.

```sh
python tests/refresh_reference.py
python tests/reference_check.py --reference-dir .reference
```

## Five minutes of ground velocity

The waveform check starts with 6,000 integer counts recorded at `IU.ANMO.00.BHZ`, sampled at 20 Hz from 2010-02-27 06:30:00.019538000 through 06:34:59.969538000 UTC. SteimPack decoded the 15 archived miniSEED 2 records. Their original start times agree with a continuous 50 ms sample interval. `anmo-counts.i32le.gz` contains the decoded little-endian signed 32-bit counts. `anmo-velocity.f64le.gz` contains the independent ground-velocity reference as little-endian binary64 in m/s. The archive URL, original miniSEED SHA-256, uncompressed array digests and StationXML digest are in [waveform.json](waveform.json). [EarthScope waveform query](https://service.earthscope.org/fdsnws/dataselect/1/query?net=IU&sta=ANMO&loc=00&cha=BHZ&start=2010-02-27T06:30:00.000&end=2010-02-27T06:35:00.000)

To compare all 6,000 timestamps and velocities offline, run the first command. The following commands export the recorded counts as a SteimPack CSV and write the calibrated trace to `velocity.csv`.

```sh
python tests/waveform_reference.py
python tests/waveform_reference.py --write-counts counts.csv
node bin/stationresp.cjs correct-wave tests/reference/anmo.xml --input counts.csv --unit velocity --band 0.02,0.04,4,8 > velocity.csv
```

The independent calculation subtracts the sample mean, tapers 299 samples at each end with a half cosine and pads the trace to 16,384 samples. NumPy takes a real FFT. A four-corner cosine weight admits frequencies between 0.02 and 8 Hz, with unit weight from 0.04 to 4 Hz. Each retained bin is divided by the complex velocity response from `seismic-response`, evaluated directly from `anmo.xml`. An inverse real FFT with zero DC and Nyquist bins gives the first 6,000 velocity samples. The largest absolute velocity is 8.72257844 × 10⁻⁷ m/s. Each sample must agree within `1e-10 * peak + 1e-8 * abs(reference_sample)` m/s. [NumPy real FFT](https://numpy.org/doc/stable/reference/generated/numpy.fft.rfft.html) · [EarthScope seismic-response 0.2.0](https://pypi.org/project/seismic-response/0.2.0/)

To regenerate the independent velocity array, use Python 3.11 or newer in an environment with the recorded package versions. Floating-point libraries can differ in their last few bits across platforms.

```sh
python -m pip install numpy==2.3.5 seismic-response==0.2.0
python tests/waveform_reference.py --write-oracle anmo-velocity.f64le.gz
```

## Calibrate raw miniSEED records

`anmo.mseed` and `cola.mseed` contain the original five-minute miniSEED 2 responses delivered by EarthScope. Each holds 6,000 integer samples at 20 Hz. In the 16 COLA records the received timestamps move one microsecond ahead of the nominal grid at sample 4144, return to it at 4548 and move one microsecond ahead again at 4968. Sample numbers start at zero. The reference keeps the timestamp supplied by each record. [COLA archive request](https://service.earthscope.org/fdsnws/dataselect/1/query?net=IU&sta=COLA&loc=00&cha=BHZ&start=2010-02-27T06:30:00.000&end=2010-02-27T06:35:00.000) · [Record times and SHA-256 digests](mseed.json)

EarthScope libmseed 3.6.0 independently decoded both archives and re-encoded COLA as miniSEED 3 with IEEE float64 samples in `cola-f64-v3.mseed`. It read that file back with CRC checking and compared every count and timestamp. The velocity reference for COLA uses its own StationXML and the same NumPy and seismic-response procedure as ANMO. Its absolute peak is 7.81702489 × 10⁻⁷ m/s. [EarthScope Python bindings](https://pypi.org/project/pymseed/1.1.0/) · [FDSN miniSEED 3 record layout](https://docs.fdsn.org/projects/miniseed3/en/latest/definition.html)

The offline check calibrates both original files, selects the float64 COLA channel from a mixed archive supplied on standard input and extracts a ten-second ANMO window from records presented in reverse order. That window begins at 06:32:00.019538000 UTC and ends just before 06:32:10.019538000 UTC. Its 200 samples have their own mean, taper and FFT, and are compared with an independently calculated time-window reference and the matching CSV input.

```sh
node bin/stationresp.cjs correct-mseed tests/reference/cola.xml --input tests/reference/cola.mseed --unit velocity --band 0.02,0.04,4,8 -o cola-velocity.csv
python tests/mseed_reference.py
```

To regenerate the derived miniSEED 3 file, COLA velocities and ANMO window velocities from the original records, use the pinned Python packages in a separate environment.

```sh
python -m pip install numpy==2.3.5 seismic-response==0.2.0 pymseed==1.1.0
python tests/mseed_reference.py --regenerate .reference/derived
```

## Credit and data use

Albuquerque Seismological Laboratory/USGS (1988), *Global Seismograph Network (GSN – IRIS/USGS)*, International Federation of Digital Seismograph Networks. EarthScope Consortium supplied the archived waveform, station metadata and evaluated response tables through the NSF National Geophysical Facility (NSF award 2435260). The StationXML and FAP files preserve the service response bodies retrieved on 2026-12-05 UTC. [Network DOI](https://doi.org/10.7914/SN/IU) · [EarthScope citation guidance](https://www.earthscope.org/how-to-cite/)

EarthScope distributes data under the network owner's declared terms, with CC BY 4.0 as the facility default when the owner specifies no license. The IU DOI record lists no separate license. Retain the network and facility credits when redistributing these fixtures. [Facility data policy](https://docs.earthscope.org/sponsored-open-data/#data-license-and-citation) · [IU registration](https://www.fdsn.org/networks/detail/IU/) · [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) · [EarthScope service terms](https://www.earthscope.org/terms-of-service/)
