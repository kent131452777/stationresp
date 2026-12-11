# Node.js runtime

Only the standalone executables embed Node.js. `bin/stationresp.cjs` and the MoonCakes library do not include a Node.js runtime.

Pinned runtime: **26.15.0** from the [official distribution](https://nodejs.org/dist/v26.15.0/).
`LICENSE` is the full upstream license file, including the runtime's bundled third-party notices. Its SHA-256 is `cbc91dba25c546898544155e1c0fce897f00e3f1df0afc795b8da891d38f92d9`.

The executable embeds these notices, exposes them through `--licenses`, and includes them in the archive's `LICENSES.txt`.
