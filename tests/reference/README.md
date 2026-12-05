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

From the repository root, with a built CLI and Node.js on `PATH`, run the offline check with Python 3.

```sh
python tests/reference_check.py
```

The check verifies file hashes and compares frequency, amplitude, wrapped phase and complex response. Each FAP file contains seven significant digits per column. The tolerances are 0.0003% in amplitude, 0.0002° in phase modulo 360° and 0.0006% in complex error relative to the reference amplitude. These allow for rounding of both the published frequencies and the output values. The tabulated amplitudes are counts per requested unit of ground motion.

To retrieve the same service queries for comparison, run the following commands from the repository root. `refresh_reference.py` saves the responses and a new manifest under `.reference`. EarthScope includes a request timestamp in StationXML, and station operators may revise historical responses.

```sh
python tests/refresh_reference.py
python tests/reference_check.py --reference-dir .reference
```

## Credit and data use

Albuquerque Seismological Laboratory/USGS (1988), *Global Seismograph Network (GSN – IRIS/USGS)*, International Federation of Digital Seismograph Networks. EarthScope Consortium supplied the archived metadata and evaluated response tables through the NSF National Geophysical Facility (NSF award 2435260). The files retain the service response bodies as retrieved on 2026-12-05 UTC. [Network DOI](https://doi.org/10.7914/SN/IU) · [EarthScope citation guidance](https://www.earthscope.org/how-to-cite/)

EarthScope distributes data under the network owner's declared terms, with CC BY 4.0 as the facility default when the owner specifies no license. The IU DOI record lists no separate license. Retain the network and facility credits when redistributing these fixtures. [Facility data policy](https://docs.earthscope.org/sponsored-open-data/#data-license-and-citation) · [IU registration](https://www.fdsn.org/networks/detail/IU/) · [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) · [EarthScope service terms](https://www.earthscope.org/terms-of-service/)
