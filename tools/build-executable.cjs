'use strict';
// Build on the target OS/architecture using the pinned official Node.js runtime.
const fs = require('node:fs');
const path = require('node:path');
const { createHash } = require('node:crypto');
const { spawnSync } = require('node:child_process');
const root = path.resolve(__dirname, '..');
const runtime = '26.15.0';
if (process.version !== 'v' + runtime) throw Error('Build with official Node.js ' + runtime);
const platform = { win32: 'windows', linux: 'linux', darwin: 'macos' }[process.platform];
if (!platform || !['x64', 'arm64'].includes(process.arch)) throw Error('Unsupported build platform');
if ((process.env.STATIONRESP_EXPECT_PLATFORM && process.env.STATIONRESP_EXPECT_PLATFORM !== platform) ||
    (process.env.STATIONRESP_EXPECT_ARCH && process.env.STATIONRESP_EXPECT_ARCH !== process.arch)) {
  throw Error('Node.js platform/architecture does not match the requested artifact');
}
function run(command, args) {
  const result = spawnSync(command, args, { encoding: 'utf8' });
  if (result.error) throw result.error;
  if (result.status !== 0) throw Error(result.stderr || result.stdout || 'Command failed: ' + command);
  return result.stdout;
}
const cli = path.join(root, 'bin', 'stationresp.cjs');
const version = /^version\s*=\s*"([^"]+)"/m.exec(fs.readFileSync(path.join(root, 'moon.mod'), 'utf8'))[1];
if (run(process.execPath, [cli, '--version']).trim() !== version) throw Error('Rebuild the CJS before packaging');
const name = 'stationresp-v' + version + '-' + platform + '-' + process.arch;
const output = path.join(root, 'dist', name);
fs.mkdirSync(path.dirname(output), { recursive: true });
fs.mkdirSync(output); // An existing release directory must not be overwritten.
const notices = run(process.execPath, [cli, '--licenses']) + '\nNode.js ' + runtime + '\n' +
  fs.readFileSync(path.join(root, 'third_party', 'node', 'LICENSE'), 'utf8').replace(/\r\n/g, '\n');
fs.writeFileSync(path.join(output, 'LICENSES.txt'), notices);
fs.copyFileSync(path.join(root, 'docs', 'distribution.md'), path.join(output, 'README.md'));
const executable = path.join(output, process.platform === 'win32' ? 'stationresp.exe' : 'stationresp');
const config = path.join(output, 'sea-config.json');
fs.writeFileSync(config, JSON.stringify({
  main: cli,
  output: executable,
  disableExperimentalSEAWarning: true,
  useCodeCache: false,
  useSnapshot: false,
  execArgvExtension: 'none',
  assets: { licenses: path.join(output, 'LICENSES.txt') },
}, null, 2));
try {
  run(process.execPath, ['--build-sea', config]);
  if (process.platform === 'darwin') run('codesign', ['--sign', '-', '--force', executable]);
  if (process.platform !== 'win32') fs.chmodSync(executable, 0o755);
} finally {
  fs.unlinkSync(config);
}
const sha256 = file => createHash('sha256').update(fs.readFileSync(file)).digest('hex');
fs.writeFileSync(path.join(output, 'build-info.json'), JSON.stringify({
  name, version, platform, architecture: process.arch,
  runtime: 'Node.js ' + runtime,
  runtime_source: 'https://nodejs.org/dist/v' + runtime + '/',
  runtime_sha256: sha256(process.execPath),
  cli_sha256: sha256(cli),
  executable: path.basename(executable),
  sha256: sha256(executable),
  licenses_sha256: sha256(path.join(output, 'LICENSES.txt')),
}, null, 2) + '\n');
process.stdout.write(output + '\n');
