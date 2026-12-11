# Node.js runtime

Only the standalone executables embed Node.js. `bin/stationresp.cjs` and the MoonCakes library do not include a Node.js runtime.

Pinned runtime: **26.15.0** from the [official distribution](https://nodejs.org/dist/v26.15.0/).
`LICENSE` is the full upstream license file, including the runtime's bundled third-party notices. Line endings are normalized to LF; its SHA-256 is `8e603aa87c70d36e497004f0dec63111511cb61b7d65ace12e10ea791599286c`.

The executable embeds these notices, exposes them through `--licenses`, and includes them in the archive's `LICENSES.txt`.
