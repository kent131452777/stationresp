'use strict';
const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const root = path.resolve(__dirname, '..');
const build = spawnSync(
  'moon',
  ['build', 'bridge', '--target', 'js', '--release', '--deny-warn', '--output-json'],
  { cwd: root, encoding: 'utf8' },
);
if (build.error) throw build.error;
if (build.stderr) process.stderr.write(build.stderr);
if (build.status !== 0) {
  process.stderr.write(build.stdout || '');
  process.exit(build.status ?? 1);
}
const records = build.stdout
  .trim()
  .split(/\r?\n/)
  .filter(Boolean)
  .map((l) => JSON.parse(l));
const artifact = records.find(
  (item) =>
    item.$message_type === 'artifact' &&
    item.target_backend === 'js' &&
    item.path.endsWith('.js'),
);
if (!artifact) throw Error('MoonBit did not report its JavaScript artifact');
const read = (p) => fs.readFileSync(path.resolve(root, p), 'utf8').replace(/\r\n/g, '\n');
const version = /^version\s*=\s*"([^"]+)"/m.exec(read('moon.mod'));
if (!version) throw Error('Missing module version in moon.mod');
const notices = [
  'LICENSE',
  'third_party/moonbit-core/LICENSE',
  'third_party/moonbit-core/NOTICE',
  'third_party/xml/LICENSE',
  'third_party/steimpack/LICENSE',
]
  .map((p) => p + '\n' + read(p))
  .join('\n');
const bundle =
  '#!/usr/bin/env node\n/*\n' +
  notices.replaceAll('*/', '* /') +
  '\n*/\n' +
  "'use strict';\nfunction load(factory){const m={exports:{}};factory(m,m.exports);return m.exports;}\n" +
  'const core=load(function(module,exports){\n' +
  read(artifact.path) +
  '\n});\n' +
  'const run=load(function(module,exports){\n' +
  read('cli/run.cjs') +
  '\n});\n' +
  "if(require.main===module){process.stdout.on('error',e=>{if(e.code==='EPIPE')process.exit(0);throw e;});try{run(process.argv.slice(2),core," +
  JSON.stringify(version[1]) +
  ",require('node:sea').isSea()?require('node:sea').getAsset('licenses','utf8'):" +
  JSON.stringify(notices + '\n') +
  ");}catch(e){process.stderr.write('stationresp: '+e.message+'\\n');process.exitCode=1;}}\n";
fs.mkdirSync(path.join(root, 'bin'), { recursive: true });
fs.writeFileSync(path.join(root, 'bin', 'stationresp.cjs'), bundle, { mode: 0o755 });
