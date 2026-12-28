'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const { mkdtempSync, writeFileSync, readFileSync, rmSync, readdirSync, mkdirSync, existsSync, symlinkSync, rmdirSync, linkSync, openSync, closeSync } = require('node:fs');
const { tmpdir: osTmpdir } = require('node:os');
const tmpdir = () => process.env.STATIONRESP_TEST_TMPDIR || osTmpdir();
const path = require('node:path');
const home = path.resolve(__dirname, '..');
const program = path.join(home, 'bin', 'stationresp.cjs');
const xml = path.join(__dirname, 'reference', 'anmo.xml');
const date = '2010-02-27T06:30:00Z';
const id = 'IU.ANMO.00.BHZ';
const notch = `<FDSNStationXML xmlns="http://www.fdsn.org/xml/station/1" schemaVersion="1.2">
<Network code="XX"><Station code="LAB"><Channel code="BHZ" locationCode="00">
<SampleRate>4</SampleRate><Response><Stage number="1"><FIR>
<InputUnits><Name>M/S</Name></InputUnits><OutputUnits><Name>counts</Name></OutputUnits>
<Symmetry>ODD</Symmetry><NumeratorCoefficient i="0">0.5</NumeratorCoefficient>
<NumeratorCoefficient i="1">0</NumeratorCoefficient></FIR>
<Decimation><InputSampleRate>4</InputSampleRate><Factor>1</Factor><Offset>0</Offset>
<Delay>0</Delay><Correction>0</Correction></Decimation><StageGain><Value>1</Value>
<Frequency>0</Frequency></StageGain></Stage></Response></Channel></Station></Network>
</FDSNStationXML>`;
function run(args, input, stdinFd) {
  const exe = process.env.STATIONRESP_EXECUTABLE;
  const command = exe ? [exe, ...args] : [process.execPath, program, ...args];
  const env = { ...process.env };
  if (exe) {
    // A shipped executable must not rely on another installed runtime.
    for (const key of Object.keys(env)) if (key.toUpperCase() === 'PATH') env[key] = '';
    env.NODE_OPTIONS = '--stationresp-must-ignore-node-options';
  }
  return spawnSync(command[0], command.slice(1), {
    encoding: 'utf8', input, env,
    ...(stdinFd === undefined ? {} : { stdio: [stdinFd, 'pipe', 'pipe'] }),
  });
}

test('licenses are available offline, including every bundled dependency', () => {
  const result = run(['--licenses']);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stderr, '');
  for (const file of ['LICENSE', 'third_party/moonbit-core/LICENSE',
    'third_party/moonbit-core/NOTICE', 'third_party/xml/LICENSE',
    'third_party/steimpack/LICENSE']) {
    assert.ok(result.stdout.includes(readFileSync(path.join(home, file), 'utf8').replace(/\r\n/g, '\n')), file);
  }
  if (process.env.STATIONRESP_EXECUTABLE) {
    assert.ok(result.stdout.includes(readFileSync(path.join(home, 'third_party/node/LICENSE'), 'utf8').replace(/\r\n/g, '\n')));
  }
});
test('the distributed command advertises the release version and archive input', () => {
  const manifest = readFileSync(path.join(home, 'moon.mod'), 'utf8');
  const version = /^version\s*=\s*"([^"]+)"/m.exec(manifest)[1];
  assert.equal(run(['--version']).stdout.trim(), version);
  const help = run(['--help']);
  assert.equal(help.status, 0);
  assert.ok(help.stdout.includes('StationResp ' + version));
  assert.match(help.stdout, /correct-mseed/);
  assert.match(help.stdout, /correct-zne/);
  assert.match(help.stdout, /correct-archive/);
  assert.match(help.stdout, /--channels/);
});

test('inspect-mseed reports actual sample coverage without a filter band', () => {
  const raw = readFileSync(path.join(__dirname, 'reference/anmo.mseed'));
  const result = run(['inspect-mseed', xml, '--input', '-'], raw);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stderr, '');
  const report = JSON.parse(result.stdout);
  assert.equal(report.schema_version, 1);
  assert.equal(report.has_errors, false);
  assert.equal(report.record_count, 15);
  assert.equal(report.sample_count, 6000);
  assert.equal(report.spans.length, 1);
  assert.equal(report.spans[0].channel_id, id);
  assert.equal(report.spans[0].sample_rate_hz, 20);
  assert.equal(report.spans[0].sample_count, 6000);
  assert.deepEqual(report.issues, []);
  const selected = run(['inspect-mseed', xml, '--input', '-', '--id', id,
    '--from', '2010-02-27T06:30:01Z', '--until', '2010-02-27T06:30:02Z'], raw);
  assert.equal(selected.status, 0, selected.stderr);
  const slice = JSON.parse(selected.stdout);
  assert.equal(slice.sample_count, 20);
  assert.equal(slice.spans[0].first_time, '2010-02-27T06:30:01.019538000Z');
  assert.equal(slice.spans[0].last_time, '2010-02-27T06:30:01.969538000Z');
});

test('inspect-mseed preserves a usable JSON report when metadata or overlap checks fail', () => {
  const raw = readFileSync(path.join(__dirname, 'reference/anmo.mseed'));
  const missing = run(['inspect-mseed', path.join(__dirname, 'reference/cola.xml'), '--input', '-'], raw);
  assert.equal(missing.status, 2, missing.stderr);
  assert.equal(missing.stderr, '');
  const report = JSON.parse(missing.stdout);
  assert.equal(report.has_errors, true);
  assert.equal(report.sample_count, 6000);
  assert.equal(report.spans[0].channel_id, null);
  assert.equal(report.spans.length, 1);
  assert.equal(report.issues.length, 1);
  assert.equal(report.issues[0].last_time, '2010-02-27T06:34:59.969538000Z');
  assert.ok(report.issues.some(i => i.kind === 'metadata' && i.severity === 'error'));
  const overlap = run(['inspect-mseed', xml, '--input', '-'], Buffer.concat([raw, raw]));
  assert.equal(overlap.status, 2, overlap.stderr);
  const duplicate = JSON.parse(overlap.stdout);
  assert.equal(duplicate.sample_count, 12000);
  assert.ok(duplicate.issues.some(i => i.kind === 'overlap'));
});

test('inspect-mseed writes Unicode paths and never overwrites its inputs through an alias', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'stationresp 预检 '));
  try {
    const file = path.join(dir, '原始 波形.mseed');
    const raw = readFileSync(path.join(__dirname, 'reference/anmo.mseed'));
    writeFileSync(file, raw);
    const report = path.join(dir, '预检 结果.json');
    const written = run(['inspect-mseed', xml, '--input', file, '-o', report]);
    assert.equal(written.status, 0, written.stderr);
    assert.equal(written.stdout, '');
    assert.equal(JSON.parse(readFileSync(report, 'utf8')).sample_count, 6000);
    const alias = path.join(dir, 'alias.mseed');
    linkSync(file, alias);
    assert.equal(run(['inspect-mseed', xml, '--input', file, '-o', alias]).status, 1);
    assert.deepEqual(readFileSync(file), raw);
    const broken = run(['inspect-mseed', xml, '--input', '-', '-o', report], raw.subarray(0, 100));
    assert.equal(broken.status, 1);
    assert.equal(JSON.parse(readFileSync(report, 'utf8')).sample_count, 6000);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('redirected regular-file stdin cannot be replaced by a report or calibration', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'stationresp redirected '));
  try {
    const raw = readFileSync(path.join(__dirname, 'reference/anmo.mseed'));
    for (const [name, bytes, args] of [
      ['wave.mseed', raw, ['inspect-mseed', xml, '--input', '-']],
      ['station.xml', readFileSync(xml), ['inspect-mseed', '-', '--input', path.join(__dirname, 'reference/anmo.mseed')]],
      ['calibrate.mseed', raw, ['correct-mseed', xml, '--input', '-', '--band', '0.02,0.04,4,8']],
    ]) {
      const file = path.join(dir, name);
      writeFileSync(file, bytes);
      const linked = file + '.link';
      linkSync(file, linked);
      for (const destination of [file, linked]) {
        const fd = openSync(file, 'r');
        try {
          const result = run([...args, '-o', destination], undefined, fd);
          assert.equal(result.status, 1, result.stderr);
          assert.match(result.stderr, /output would replace an input file/);
          assert.equal(result.stdout, '');
          assert.deepEqual(readFileSync(file), bytes);
          assert.deepEqual(readFileSync(destination), bytes);
        } finally { closeSync(fd); }
      }
    }
    assert.equal(readdirSync(dir).some(name => name.startsWith('.stationresp-')), false);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('real filesystem aliases cannot overwrite inputs; Unicode and spaces survive', (t) => {
  const dir = mkdtempSync(path.join(tmpdir(), 'stationresp 路径 '));
  try {
    const metadata = path.join(dir, '台站 Input.xml');
    const bytes = readFileSync(xml);
    writeFileSync(metadata, bytes);
    const hardLink = path.join(dir, 'hard link.xml');
    linkSync(metadata, hardLink);
    const upper = path.join(dir, '台站 INPUT.XML');
    const sensitive = !existsSync(upper);
    t.diagnostic('filesystem is case-' + (sensitive ? 'sensitive' : 'insensitive'));
    if (process.env.STATIONRESP_CASE_SENSITIVE) {
      assert.equal(sensitive, process.env.STATIONRESP_CASE_SENSITIVE === '1');
    }
    for (const alias of [metadata, hardLink, ...(sensitive ? [] : [upper])]) {
      const result = run(['list', metadata, '-o', alias]);
      assert.equal(result.status, 1, result.stderr);
      assert.deepEqual(readFileSync(metadata), bytes);
      assert.deepEqual(readFileSync(alias), bytes);
    }
    const output = path.join(dir, '校准 结果.csv');
    const raw = readFileSync(path.join(__dirname, 'reference/anmo.mseed'));
    const args = ['correct-mseed', metadata, '--input', '-', '--band', '0.02,0.04,4,8'];
    const standard = run(args, raw);
    const written = run([...args, '-o', output], raw);
    assert.equal(standard.status, 0, standard.stderr);
    assert.equal(written.status, 0, written.stderr);
    assert.equal(written.stdout, '');
    assert.equal(readFileSync(output, 'utf8'), standard.stdout);
    assert.equal(readdirSync(dir).some(name => name.startsWith('.stationresp-')), false);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

const zneDir = path.join(__dirname, 'reference', 'zne');
const zneXml = path.join(zneDir, 'anmo.xml');
const zneSeed = path.join(zneDir, 'anmo.mseed');
const zneIds = 'IU.ANMO.00.BH1,IU.ANMO.00.BH2,IU.ANMO.00.BHZ';
function interruptedAnmo() {
  const raw = readFileSync(zneSeed);
  return Buffer.concat(Array.from({ length: 51 }, (_, i) => raw.subarray(512*i, 512*(i+1)))
    .filter((_, i) => ![4, 24, 46].includes(i)).reverse());
}

test('correct-zne-archive joins actual clocks from binary stdin and numbers SAC triplets', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'stationresp-zne-'));
  try {
    const raw = interruptedAnmo();
    const args = ['correct-zne-archive', zneXml, '--channels', zneIds.split(',').reverse().join(','),
      '--band', '0.02,0.04,4,8', '--input', '-', '--unit', 'acceleration'];
    const csv = run(args, raw);
    assert.equal(csv.status, 0, csv.stderr);
    const rows = csv.stdout.trim().split(/\r?\n/);
    assert.equal(rows.shift(), 'segment,time_utc,up_m_s2,north_m_s2,east_m_s2');
    assert.equal(rows.length, 2900);
    const out = path.join(dir, '分段 波形');
    const result = run([...args, '--format', 'sac', '-o', out], raw);
    assert.equal(result.status, 0, result.stderr);
    const manifest = JSON.parse(readFileSync(path.join(out, 'manifest.json'), 'utf8'));
    assert.equal(manifest.files.length, 12);
    assert.equal(manifest.processing.command, 'correct-zne-archive');
    assert.equal(manifest.unit, 'nm/s^2');
    for (const [index, file] of manifest.files.entries()) {
      const number = Math.floor(index / 3) + 1;
      assert.equal(file.segment, number);
      assert.equal(file.channel, 'IU.ANMO.00.' + 'ZNE'[index % 3]);
      const slice = rows.filter(r => r.startsWith(number + ',')).map(r => r.split(','));
      assert.equal(slice.length, [726, 552, 884, 738][number - 1]);
      assert.equal(file.sample_count, slice.length);
      assert.equal(file.first_time, slice[0][1]);
      assert.equal(file.last_time, slice[slice.length - 1][1]);
      const data = readFileSync(path.join(out, file.file));
      for (const [i, row] of slice.entries()) {
        assert.equal(data.readFloatLE(632 + 4*i), Math.fround(Number(row[2 + index % 3]) * 1e9));
      }
    }
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('correct-zne-archive reports the missing middle minute of an explicitly named sensor', () => {
  const source = 'FDSN:IU_ANMO_00_B_H_1';
  const xml = readFileSync(zneXml, 'utf8').replace(/<Channel code="BH1"[\s\S]*?<\/Channel>/, block => {
    const named = block.replace('<Channel ', '<Channel sourceID="' + source + '" ');
    return named.replace(/endDate="[^"]*"/, 'endDate="2010-02-27T06:53:00Z"') +
      named.replace(/startDate="[^"]*"/, 'startDate="2010-02-27T06:54:00Z"');
  });
  for (const ids of [zneIds, zneIds.replace('IU.ANMO.00.BH1', source)]) {
    const result = run(['correct-zne-archive', '-', '--input', zneSeed, '--channels', ids,
      '--band', '0.02,0.04,4,8'], xml);
    assert.equal(result.status, 1);
    assert.match(result.stderr, /no matching channel epoch.*06:53/);
    assert.equal(result.stdout, '');
  }
});

test('correct-zne-archive has no partial output on a late isolated sample or duplicate record', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'stationresp-late-'));
  try {
    const raw = interruptedAnmo();
    const args = ['correct-zne-archive', zneXml, '--channels', zneIds, '--input', '-', '--band', '0.02,0.04,4,8'];
    const cut = [...args, '--until', '2010-02-27T06:54:23.15Z'];
    const out = path.join(dir, '已有.csv');
    writeFileSync(out, 'preserve');
    for (const flags of [[], ['-o', out], ['--format', 'sac', '-o', path.join(dir, 'sac')]]) {
      const result = run([...cut, ...flags], raw);
      assert.equal(result.status, 1);
      assert.match(result.stderr, /segment 4.*two samples/i);
      assert.equal(result.stdout, '');
    }
    assert.equal(readFileSync(out, 'utf8'), 'preserve');
    assert.deepEqual(readdirSync(dir), ['已有.csv']);
    const overlap = run(args, Buffer.concat([raw, raw.subarray(0, 512)]));
    assert.equal(overlap.status, 1);
    assert.match(overlap.stderr, /overlap/i);
    assert.match(run([...args, '--context', '2'], raw).stderr, /context/);
    assert.match(run(['correct-zne', ...args.slice(1)], raw).stderr, /gap/);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});
const zneWindow = [
  '--from',
  '2010-02-27T06:52:03Z',
  '--until',
  '2010-02-27T06:52:05Z',
  '--band',
  '0.02,0.04,4,8',
];

test('event context calibrates a wider record before cropping CSV and SAC', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'stationresp-context-'));
  try {
    const from = '2010-02-27T06:53:15Z';
    const until = '2010-02-27T06:54:15Z';
    const expanded = ['--from', '2010-02-27T06:52:45Z', '--until', '2010-02-27T06:54:45Z'];
    for (const command of ['correct-mseed', 'correct-zne']) {
      const selection = command === 'correct-zne' ? ['--channels', zneIds] : ['--id', id];
      const base = [command, zneXml, '--input', '-', '--band', '0.02,0.04,4,8', ...selection];
      for (const motion of ['velocity', 'displacement', 'acceleration']) {
        const bytes = readFileSync(zneSeed);
        const args = [...base, '--unit', motion];
        const manual = run([...args, ...expanded], bytes);
        assert.equal(manual.status, 0, manual.stderr);
        const lines = manual.stdout.trimEnd().split(/\r?\n/);
        const timeColumn = command === 'correct-zne' ? 0 : 1;
        const rows = lines.slice(1).filter(line => {
          const time = Date.parse(line.split(',')[timeColumn]);
          return time >= Date.parse(from) && time < Date.parse(until);
        });
        assert.equal(rows.length, 1200);
        const window = ['--from', from, '--until', until, '--context', '30'];
        const actual = run([...args, ...window], bytes);
        assert.equal(actual.status, 0, actual.stderr);
        assert.equal(actual.stdout, [lines[0], ...rows].join('\n') + '\n');
        const output = path.join(dir, command + '-' + motion);
        const sac = run([...args, ...window, '--format', 'sac', '-o', output], bytes);
        assert.equal(sac.status, 0, sac.stderr);
        const manifest = JSON.parse(readFileSync(path.join(output, 'manifest.json')));
        assert.equal(manifest.processing.context_seconds, 30);
        assert.equal(manifest.processing.from, from);
        assert.equal(manifest.processing.until, until);
        for (const [axis, entry] of manifest.files.entries()) {
          const data = readFileSync(path.join(output, entry.file));
          assert.equal(entry.sample_count, 1200);
          assert.equal(entry.first_time, rows[0].split(',')[timeColumn]);
          assert.equal(entry.last_time, rows.at(-1).split(',')[timeColumn]);
          for (const [j, row] of rows.entries()) {
            assert.equal(data.readFloatLE(632 + j * 4), Math.fround(Number(row.split(',')[timeColumn + axis + 1]) * 1e9));
          }
        }
      }
    }
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('invalid or unavailable event context preserves existing output and leaves no SAC directory', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'stationresp-context-errors-'));
  try {
    const out = path.join(dir, 'keep.csv');
    writeFileSync(out, 'previous result\n');
    const base = ['correct-mseed', zneXml, '--input', zneSeed, '--id', id, '--band', '0.02,0.04,4,8'];
    const from = ['--from', '2010-02-27T06:52:05Z'];
    const until = ['--until', '2010-02-27T06:52:10Z'];
    for (const [window, pattern] of [
      [[...from, ...until, '--context', '-1'], /nonnegative/],
      [[...from, ...until, '--context', 'NaN'], /invalid/],
      [[...from, ...until, '--context', '1e300'], /nanosecond/],
      [[...from, ...until, '--context', '1e-400'], /context/],
      [[...from, ...until, '--context', '-1e-400'], /context/],
      [[...from, ...until, '--context', '4.999999999999999e-10'], /nanosecond/],
      [[...from, '--context', '1'], /both from and until/],
      [[...from, ...until, '--context', '30'], /insufficient real waveform context/],
    ]) {
      const result = run([...base, ...window, '-o', out]);
      assert.equal(result.status, 1);
      assert.match(result.stderr, pattern);
      assert.equal(result.stdout, '');
      assert.equal(readFileSync(out, 'utf8'), 'previous result\n');
      const sac = run([...base, ...window, '--format', 'sac', '-o', path.join(dir, 'failed')]);
      assert.equal(sac.status, 1);
      assert.match(sac.stderr, pattern);
      assert.deepEqual(readdirSync(dir), ['keep.csv']);
    }
    const unsupported = run(['correct-archive', zneXml, '--input', zneSeed, '--band', '0.02,0.04,4,8', '--context', '30']);
    assert.equal(unsupported.status, 1);
    assert.match(unsupported.stderr, /context/);
    const baseline = run([...base, ...from, ...until]);
    assert.equal(baseline.status, 0, baseline.stderr);
    for (const zero of ['0', '-0', '0e-400']) {
      const result = run([...base, ...from, ...until, '--context', zero]);
      assert.equal(result.status, 0, result.stderr);
      assert.equal(result.stdout, baseline.stdout);
    }
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('SAC export writes a new directory with physical samples, geographic axes and a manifest', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'stationresp-sac-'));
  try {
    const output = path.join(dir, '地震波');
    const args = ['correct-zne', zneXml, '--input', zneSeed, '--channels', zneIds, ...zneWindow];
    const result = run([...args, '--format', 'sac', '-o', output]);
    assert.equal(result.status, 0, result.stderr);
    assert.equal(result.stdout, '');
    const manifest = JSON.parse(readFileSync(path.join(output, 'manifest.json'), 'utf8'));
    assert.equal(manifest.unit, 'nm/s');
    assert.deepEqual(manifest.processing.channels, zneIds.split(','));
    assert.deepEqual(manifest.files.map(f => f.channel), ['IU.ANMO.00.Z', 'IU.ANMO.00.N', 'IU.ANMO.00.E']);
    const csv = run(args);
    assert.equal(csv.status, 0, csv.stderr);
    const rows = csv.stdout.trim().split(/\r?\n/).slice(1).map(l => l.split(','));
    for (const [i, entry] of manifest.files.entries()) {
      const data = readFileSync(path.join(output, entry.file));
      assert.equal(data.length, 632 + rows.length * 4);
      assert.equal(data.readInt32LE(76 * 4), 6);
      assert.equal(data.readInt32LE(86 * 4), 7);
      assert.equal(data.readFloatLE(57 * 4), i === 2 ? 90 : 0);
      assert.equal(data.readFloatLE(58 * 4), i === 0 ? 0 : 90);
      assert.equal(entry.first_time, rows[0][0]);
      assert.ok(entry.max_time_error_seconds < 0.000002);
      for (const [j, row] of rows.entries()) assert.equal(data.readFloatLE(632 + 4 * j), Math.fround(Number(row[i + 1]) * 1e9));
    }
    const previous = readFileSync(path.join(output, 'manifest.json'));
    const again = run([...args, '--format', 'sac', '-o', output]);
    assert.equal(again.status, 1);
    assert.match(again.stderr, /already exists/);
    assert.deepEqual(readFileSync(path.join(output, 'manifest.json')), previous);
    assert.deepEqual(readdirSync(dir), ['地震波']);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('SAC errors leave no partial outputs and never reuse an existing destination', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'stationresp-sac-fail-'));
  try {
    const output = path.join(dir, 'result');
    const args = ['correct-mseed', xml, '--input', path.join(__dirname, 'reference/anmo.mseed'), '--band', '0.02,0.04,4,8'];
    for (const [flags, message] of [
      [['--format', 'sac'], /output|directory/i],
      [['--format', 'sac', '-o', '-'], /output|directory/i],
      [['--format', 'xyz', '-o', output], /format/i],
      [['--format', 'sac', '--unit', 'native', '-o', output], /motion|requires/i],
    ]) {
      const result = run([...args, ...flags]);
      assert.equal(result.status, 1);
      assert.match(result.stderr, message);
      assert.equal(result.stdout, '');
      assert.deepEqual(readdirSync(dir), []);
    }
    const mixed = Buffer.concat(['anmo', 'cola'].map(n => readFileSync(path.join(__dirname, 'reference', n + '.mseed'))));
    const invalid = run(['correct-archive', xml, '--input', '-', '--band', '0.02,0.04,4,8', '--format', 'sac', '-o', output], mixed);
    assert.equal(invalid.status, 1);
    assert.match(invalid.stderr, /COLA.*epoch|epoch.*COLA/);
    assert.deepEqual(readdirSync(dir), []);
    mkdirSync(output);
    const existing = run([...args, '--format', 'sac', '-o', output]);
    assert.equal(existing.status, 1);
    assert.match(existing.stderr, /already exists/);
    assert.deepEqual(readdirSync(output), []);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('SAC output respects filesystem case aliases, dangling links and active exporter locks', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'stationresp-sac-paths-'));
  try {
    const args = ['correct-mseed', xml, '--input', path.join(__dirname, 'reference/anmo.mseed'), '--band', '0.02,0.04,4,8', '--format', 'sac'];
    const original = path.join(dir, 'Existing');
    mkdirSync(original);
    writeFileSync(path.join(original, 'keep.txt'), 'previous result');
    const alias = path.join(dir, 'EXISTING');
    if (existsSync(alias)) {
      const result = run([...args, '-o', alias]);
      assert.equal(result.status, 1);
      assert.match(result.stderr, /already exists/);
    } else {
      const result = run([...args, '-o', alias]);
      assert.equal(result.status, 0, result.stderr);
      assert.ok(existsSync(path.join(alias, 'manifest.json')));
    }
    assert.equal(readFileSync(path.join(original, 'keep.txt'), 'utf8'), 'previous result');
    const linked = path.join(dir, 'dangling');
    const target = path.join(dir, 'missing-target');
    mkdirSync(target);
    symlinkSync(target, linked, process.platform === 'win32' ? 'junction' : 'dir');
    rmdirSync(target);
    const dangling = run([...args, '-o', linked]);
    assert.equal(dangling.status, 1);
    assert.match(dangling.stderr, /already exists/);
    assert.equal(existsSync(path.join(dir, 'missing-target')), false);
    const locked = path.join(dir, 'locked');
    writeFileSync(locked + '.stationresp.lock', 'another export');
    const collision = run([...args, '-o', locked]);
    assert.equal(collision.status, 1);
    assert.equal(existsSync(locked), false);
    assert.equal(readFileSync(locked + '.stationresp.lock', 'utf8'), 'another export');
    assert.ok(!readdirSync(dir).some(name => name.startsWith('.stationresp-')));
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('correct-archive numbers independently calibrated segments and preserves UTC and SI units', () => {
  const raw = readFileSync(path.join(__dirname, 'reference', 'anmo.mseed'));
  // Keep original EarthScope records 0 and 2, with record 1 deliberately absent.
  const pieces = [raw.subarray(0, 512), raw.subarray(1024, 1536)];
  for (const quantity of ['velocity', 'displacement', 'acceleration']) {
    const args = ['--input', '-', '--band', '0.02,0.04,4,8', '--unit', quantity];
    const batch = run(['correct-archive', xml, ...args], Buffer.concat([...pieces].reverse()));
    assert.equal(batch.status, 0, batch.stderr);
    const [header, ...rows] = batch.stdout.trimEnd().split(/\r?\n/);
    const expected = [];
    for (const [i, piece] of pieces.entries()) {
      const scalar = run(['correct-mseed', xml, ...args], piece);
      assert.equal(scalar.status, 0, scalar.stderr);
      const [scalarHeader, ...scalarRows] = scalar.stdout.trimEnd().split(/\r?\n/);
      assert.equal(header, scalarHeader.replace('source_id,', 'source_id,segment,'));
      expected.push(...scalarRows.map(row => row.replace(',', ',' + (i + 1) + ',')));
    }
    assert.deepEqual(rows, expected);
  }
});

test('correct-archive leaves output intact when a later selected source cannot be calibrated', () => {
  const directory = mkdtempSync(path.join(tmpdir(), 'stationresp-archive-'));
  try {
    const output = path.join(directory, 'ground.csv');
    writeFileSync(output, 'previous result\n');
    const raw = Buffer.concat(['anmo', 'cola'].map(name =>
      readFileSync(path.join(__dirname, 'reference', name + '.mseed'))));
    const args = ['correct-archive', xml, '--input', '-', '--band', '0.02,0.04,4,8', '-o', output];
    const result = run(args, raw);
    assert.equal(result.status, 1);
    assert.match(result.stderr, /COLA.*epoch|epoch.*COLA/);
    assert.equal(result.stdout, '');
    assert.equal(readFileSync(output, 'utf8'), 'previous result\n');
    const selected = run([...args, '--id', id], raw);
    assert.equal(selected.status, 0, selected.stderr);
    assert.equal(readFileSync(output, 'utf8').trimEnd().split(/\r?\n/).length, 6001);
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
});

test('correct-zne accepts binary stdin and returns each SI quantity on the same 40 timestamps', () => {
  const raw = readFileSync(zneSeed);
  for (const [quantity, suffix] of [
    ['velocity', 'm_s'],
    ['acceleration', 'm_s2'],
    ['displacement', 'm'],
  ]) {
    const result = run(
      [
        'correct-zne',
        zneXml,
        '--input',
        '-',
        '--channels',
        zneIds,
        '--unit',
        quantity,
        ...zneWindow,
      ],
      raw,
    );
    assert.equal(result.status, 0, result.stderr);
    const [header, ...rows] = result.stdout.trimEnd().split(/\r?\n/);
    assert.equal(header, 'time_utc,up_' + suffix + ',north_' + suffix + ',east_' + suffix);
    assert.equal(rows.length, 40);
    const vertical = run([
      'correct-mseed',
      zneXml,
      '--id',
      'IU.ANMO.00.BHZ',
      '--input',
      zneSeed,
      '--unit',
      quantity,
      ...zneWindow,
    ]);
    assert.equal(vertical.status, 0, vertical.stderr);
    const reference = vertical.stdout.trimEnd().split(/\r?\n/).slice(1);
    const north = [],
      east = [];
    for (let i = 0; i < rows.length; i++) {
      const [timestamp, z, n, e] = rows[i].split(',');
      assert.ok(timestamp.startsWith('2010-02-27T06:52:0'));
      assert.equal(Number(z), Number(reference[i].split(',')[2]));
      north.push(Number(n));
      east.push(Number(e));
    }
    assert.ok(north.every(Number.isFinite) && east.every(Number.isFinite));
    assert.ok(north.some((n, i) => n !== east[i]));
  }
});

test('three-axis calibration reports ambiguous input and preserves an existing output', () => {
  const folder = mkdtempSync(path.join(tmpdir(), 'stationresp-three-axis-'));
  try {
    const out = path.join(folder, 'motion.csv');
    writeFileSync(out, 'previous');
    for (const [ids, unit, message] of [
      [
        'IU.ANMO.00.BHZ,IU.ANMO.00.BHZ,IU.ANMO.00.BH2',
        'velocity',
        /distinct|duplicate|different/i,
      ],
      [zneIds, 'native', /native|physical|motion/i],
      ['IU.ANMO.00.BHZ,IU.ANMO.00.BH1', 'velocity', /three|3/i],
    ]) {
      const result = run([
        'correct-zne',
        zneXml,
        '--input',
        zneSeed,
        '--channels',
        ids,
        '--unit',
        unit,
        '-o',
        out,
        ...zneWindow,
      ]);
      assert.equal(result.status, 1);
      assert.match(result.stderr, message);
      assert.equal(result.stdout, '');
      assert.equal(readFileSync(out, 'utf8'), 'previous');
    }
  } finally {
    rmSync(folder, { recursive: true, force: true });
  }
});

test('a binary pipe supports a half-open UTC window and preserves recorded timestamps', () => {
  const data = readFileSync(path.join(__dirname, 'reference', 'anmo.mseed'));
  const result = run(
    [
      'correct-mseed',
      xml,
      '--input',
      '-',
      '--id',
      id,
      '--from',
      '2010-02-27T07:32:00+01:00',
      '--until',
      '2010-02-27T06:32:01Z',
      '--band',
      '0,0.5,4,8',
    ],
    data,
  );
  assert.equal(result.status, 0, result.stderr);
  const [header, ...samples] = result.stdout.trimEnd().split(/\r?\n/);
  assert.equal(header, 'source_id,time_utc,velocity_m_s');
  assert.equal(samples.length, 20);
  assert.match(samples[0], /^FDSN:IU_ANMO_00_B_H_Z,2010-02-27T06:32:00\.019538000Z,/);
  assert.match(samples[19], /,2010-02-27T06:32:00\.969538000Z,/);
  assert.ok(samples.every((row) => Number.isFinite(Number(row.split(',')[2]))));
});

test('a post-midnight window keeps every sample after a legacy clock correction into a leap second', () => {
  const record = Buffer.alloc(256);
  record.write('000001D ANMO 00BHZIU', 0, 'ascii');
  record.writeUInt16BE(2009, 20);
  record.writeUInt16BE(1, 22);
  record.writeUInt16BE(20, 30);
  record.writeUInt16BE(20, 32);
  record.writeUInt16BE(1, 34);
  record[39] = 2;
  record.writeUInt16BE(64, 44);
  record.writeUInt16BE(48, 46);
  record.writeUInt16BE(1000, 48);
  record.writeUInt16BE(56, 50);
  record[52] = 1; // int16, little-endian payload
  record[54] = 8;
  record.writeUInt16BE(1001, 56);
  record[60] = 100;
  record.writeInt8(-10, 61);
  for (let i = 0; i < 20; i++) record.writeInt16LE(i * i, 64 + i * 2);
  const result = run(
    [
      'correct-mseed',
      xml,
      '--input',
      '-',
      '--from',
      '2009-01-01T00:00:00Z',
      '--band',
      '0,0.5,4,8',
    ],
    record,
  );
  assert.equal(result.status, 0, result.stderr);
  const rows = result.stdout.trimEnd().split(/\r?\n/).slice(1);
  assert.equal(rows.length, 19);
  assert.match(rows[0], /,2009-01-01T00:00:00\.049990000Z,/);
  assert.match(rows[18], /,2009-01-01T00:00:00\.949990000Z,/);
});

test('truncated archive input leaves a previous calibration intact', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'stationresp-archive-'));
  try {
    const out = path.join(dir, '校准结果.csv');
    writeFileSync(out, 'previous result');
    const result = run(
      ['correct-mseed', xml, '--input', '-', '--band', '0.02,0.04,4,8', '-o', out],
      Buffer.from([0x4d, 0x53, 3]),
    );
    assert.equal(result.status, 1);
    assert.match(result.stderr, /incomplete|truncat|short/i);
    assert.equal(result.stdout, '');
    assert.equal(readFileSync(out, 'utf8'), 'previous result');
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
test('describe exposes filter units and decimation even without total sensitivity', () => {
  const result = run(['describe', '-', '--id', 'XX.LAB.00.BHZ', '--time', date], notch);
  assert.equal(result.status, 0, result.stderr);
  const channel = JSON.parse(result.stdout);
  assert.equal(channel.input_unit, 'M/S');
  assert.equal(channel.output_unit, 'counts');
  assert.equal(channel.stages[0].gain_frequency_hz, 0);
  assert.equal(channel.stages[0].decimation.input_rate_hz, 4);
  assert.equal(channel.stages[0].decimation.factor, 1);
});
test('a true interior notch rejects spectrum and waveform inversion at the affected bin', () => {
  const tmp = mkdtempSync(path.join(tmpdir(), 'stationresp-notch-'));
  try {
    const metadata = path.join(tmp, 'notch.xml');
    writeFileSync(metadata, notch);
    const spectrum = run(
      ['correct-spectrum', metadata, '--id', 'XX.LAB.00.BHZ', '--time', date, '--input', '-'],
      'frequency_hz,real,imaginary\n1,1,0\n',
    );
    const samples = [0, 1, 0, -1, 0, 1, 0, -1].map((value, i) => {
      const t = new Date(Date.parse(date) + 250 * i).toISOString();
      return ['FDSN:XX_LAB_00_B_H_Z', t, value].join(',');
    });
    const wave = run(
      ['correct-wave', metadata, '--input', '-', '--band', '0,0.5,1.5,2'],
      ['source_id,time_utc,value', ...samples].join('\n'),
    );
    for (const result of [spectrum, wave]) {
      assert.equal(result.status, 1, result.stderr);
      assert.match(result.stderr, /zero instrument response at 1(?:\.0)? Hz/i);
      assert.equal(result.stdout, '');
    }
  } finally {
    rmSync(tmp, { recursive: true, force: true });
  }
});

test('a response unit discontinuity cannot pass a reference-table comparison', () => {
  const original = readFileSync(xml, 'utf8');
  const changed = original.replace(
    /(<Stage number="2">[\s\S]*?<InputUnits>\s*<Name>)V</,
    '$1Pa<',
  );
  assert.notEqual(original, changed);
  const reference = path.join(__dirname, 'reference', 'anmo-velocity.fap');
  const result = run(['check', '-', '--input', reference, '--id', id, '--time', date], changed);
  assert.equal(result.status, 1, result.stderr);
  assert.match(result.stderr, /stage/i);
  assert.match(result.stderr, /Pa/);
  assert.equal(result.stdout, '');
});

test('a sensitivity stated per nanometre cannot describe a stage chain stated per metre', () => {
  const original = readFileSync(xml, 'utf8');
  const changed = original.replace(
    /(<InstrumentSensitivity>[\s\S]*?<InputUnits>\s*<Name>)m\/s</i,
    '$1NM/S<',
  );
  assert.notEqual(changed, original);
  const result = run(
    ['eval', '-', '--id', id, '--time', date, '--frequencies', '0.1'],
    changed,
  );
  assert.equal(result.status, 1, result.stdout);
  assert.match(result.stderr, /NM\/S/i);
  assert.equal(result.stdout, '');
});

test('a changed final digitizer rate cannot silently change a calibrated trace', () => {
  const original = readFileSync(xml, 'utf8');
  const changed = original.replace(
    /(<Stage number="3">[\s\S]*?<InputSampleRate>)20\.0</,
    (_, before) => before + '40.0<',
  );
  assert.ok(changed.includes('<InputSampleRate>40.0</InputSampleRate>'));
  const fromArchive = run(
    [
      'correct-mseed',
      '-',
      '--input',
      path.join(__dirname, 'reference', 'anmo.mseed'),
      '--from',
      date,
      '--until',
      '2010-02-27T06:30:01Z',
      '--band',
      '0,0.5,4,8',
    ],
    changed,
  );
  assert.equal(fromArchive.status, 1);
  assert.match(fromArchive.stderr, /rate/i);
  assert.match(fromArchive.stderr, /stage 3/i);
  assert.equal(fromArchive.stdout, '');
});

test('an analog response needs the matching recorded unit for inverse calibration', () => {
  const original = readFileSync(xml, 'utf8');
  const analog = original.replace(/<Name>counts<\/Name>/gi, '<Name>V</Name>');
  assert.notEqual(analog, original);
  const dir = mkdtempSync(path.join(tmpdir(), 'stationresp-units-'));
  try {
    const station = path.join(dir, 'volts.xml');
    writeFileSync(station, analog);
    const forward = run(['eval', station, '--id', id, '--time', date, '--frequencies', '0.1']);
    assert.equal(forward.status, 0, forward.stderr);
    const fromSpectrum = [
      'correct-spectrum',
      station,
      '--input',
      '-',
      '--id',
      id,
      '--time',
      date,
    ];
    const fromArchive = [
      'correct-mseed',
      station,
      '--input',
      path.join(__dirname, 'reference', 'anmo.mseed'),
      '--until',
      '2010-02-27T06:30:01Z',
      '--band',
      '0,0.5,4,8',
    ];
    const fromTable = ['correct-wave', station, '--input', '-', '--band', '0,0.5,4,8'];
    const samples = Array.from({ length: 20 }, (_, i) =>
      [id, new Date(Date.parse(date) + i * 50).toISOString(), 1 + i].join(','),
    );
    for (const [args, input] of [
      [fromSpectrum, 'frequency_hz,real,imaginary\n0.1,1,0\n'],
      [fromArchive, undefined],
      [fromTable, ['source_id,time_utc,value', ...samples].join('\n')],
    ]) {
      const mismatched = run(args, input);
      assert.equal(mismatched.status, 1, mismatched.stderr);
      assert.equal(mismatched.stdout, '');
      assert.match(mismatched.stderr, /count/i);
      const matching = run([...args, '--input-unit', 'VOLTS'], input);
      assert.equal(matching.status, 0, matching.stderr);
    }
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
test('check compares wrapped phase and distinguishes a numerical mismatch from a bad file', () => {
  const args = ['check', xml, '--id', id, '--time', date, '--unit', 'velocity', '--input', '-'];
  const good = run(args, '1 3.826185E9 341.6321\n');
  assert.equal(good.status, 0, good.stderr);
  assert.match(good.stdout, /,true\s*$/);
  const bad = run(args, 'frequency_hz,amplitude,phase_deg\n1,3.826185E8,341.6321\n');
  assert.equal(bad.status, 2, bad.stderr);
  assert.match(bad.stdout, /,false\s*$/);
  const broken = run(args, '1 2\n');
  assert.equal(broken.status, 1);
  assert.equal(broken.stdout, '');
});
test('inventory and offline curve work with stdout or stdin', () => {
  const list = run(['list', xml]);
  assert.equal(list.status, 0, list.stderr);
  assert.match(list.stdout, /IU\.ANMO\.00\.BHZ/);
  const result = run(
    ['eval', '-', '--id', id, '--time', date, '--frequencies', '0.01,1', '--unit', 'velocity'],
    readFileSync(xml, 'utf8'),
  );
  assert.equal(result.status, 0, result.stderr);
  const lines = result.stdout.trim().split(/\r?\n/);
  assert.equal(lines[0], 'frequency_hz,real,imaginary,amplitude,phase_deg');
  assert.equal(lines.length, 3);
  const row = lines[2].split(',').map(Number);
  assert.ok(Math.abs(row[3] / 3.826185e9 - 1) < 1e-5);
  assert.ok(Math.abs(row[4] + 18.3679) < 0.001);
});
test('measured spectrum is divided by the corresponding complex response', () => {
  const options = ['--id', id, '--time', date, '--unit', 'velocity'];
  const curve = run(['eval', xml, ...options, '--frequencies', '1']);
  assert.equal(curve.status, 0, curve.stderr);
  const [f, re, im] = curve.stdout.trim().split(/\r?\n/)[1].split(',').map(Number);
  const data = 'frequency_hz,real,imaginary\n' + [f, 2 * re - im, 2 * im + re].join(',') + '\n';
  const out = run(['correct-spectrum', xml, ...options, '--input', '-'], data);
  assert.equal(out.status, 0, out.stderr);
  const row = out.stdout.trim().split(/\r?\n/)[1].split(',').map(Number);
  assert.ok(Math.abs(row[1] - 2) < 1e-12 && Math.abs(row[2] - 1) < 1e-12);
});
test('bad inputs produce an error and leave an existing output alone', () => {
  const tmp = mkdtempSync(path.join(tmpdir(), 'stationresp-cli-'));
  try {
    const out = path.join(tmp, '先前的结果.csv');
    writeFileSync(out, 'keep');
    const result = run([
      'eval',
      xml,
      '--id',
      id,
      '--time',
      '1900-01-01',
      '--frequencies',
      '1',
      '-o',
      out,
    ]);
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /epoch/i);
    assert.equal(result.stdout, '');
    assert.equal(readFileSync(out, 'utf8'), 'keep');
    const bad = run(['eval', xml, '--id', id, '--time', date, '--frequencies', '0.01,,1']);
    assert.notEqual(bad.status, 0);
  } finally {
    rmSync(tmp, { recursive: true, force: true });
  }
});

test('repeat --input locates a damaged file and never glues partial records together', () => {
  const root = mkdtempSync(path.join(tmpdir(), '分开 记录,'));
  try {
    const p = path.join(root, 'A.mseed');
    const q = path.join(root, '台站 B.mseed');
    const tail = path.join(root, 'C.mseed');
    const raw = readFileSync(path.join(__dirname, 'reference/zne/anmo.mseed'));
    writeFileSync(p, raw.subarray(0, 512));
    writeFileSync(q, raw.subarray(512, 1535));
    writeFileSync(tail, raw.subarray(1535));
    const args = [path.join(__dirname, 'reference/zne/anmo.xml'), '--input', p, '--input', q, '--input', tail];
    const output = path.join(root, 'report');
    writeFileSync(output, 'untouched');
    const bad = run(['inspect-mseed', ...args, '-o', output]);
    assert.equal(bad.status, 1);
    assert.match(bad.stderr, /input 2.*台站 B\.mseed.*byte 512.*truncated/);
    assert.equal(readFileSync(output, 'utf8'), 'untouched');
    const dest = path.join(root, 'SAC');
    const sac = run(['correct-archive', ...args, '--band', '0.02,0.04,4,8', '--format', 'sac', '-o', dest]);
    assert.equal(sac.status, 1);
    assert.match(sac.stderr, /input 2.*byte 512/);
    assert.deepEqual(readdirSync(root).sort(), [p,q,tail,output].map(f => path.basename(f)).sort());
    writeFileSync(q, '');
    assert.match(run(['inspect-mseed', ...args]).stderr, /empty miniSEED input 2.*台站 B/);
  } finally { rmSync(root, { recursive: true, force: true }); }
});

test('multi-input inspection reports file offsets, accepts one pipe and protects every source', () => {
  const root = mkdtempSync(path.join(tmpdir(), '地震 记录,'));
  try {
    const p = path.join(root, 'A.mseed');
    const q = path.join(root, '台站 B.mseed');
    const alias = path.join(root, 'alias');
    const raw = readFileSync(path.join(__dirname, 'reference/zne/anmo.mseed'));
    const station = path.join(__dirname, 'reference/zne/anmo.xml');
    writeFileSync(p, raw.subarray(0, 512));
    writeFileSync(q, raw.subarray(1024, 2048));
    linkSync(q, alias);
    const args = ['inspect-mseed', station, '--input', p, '--input', q];
    const result = run(args);
    assert.equal(result.status, 0, result.stderr);
    const report = JSON.parse(result.stdout);
    assert.equal(report.record_count, 3);
    assert.deepEqual(report.inputs, [
      {index: 1, name: 'A.mseed', byte_offset: 0, byte_length: 512},
      {index: 2, name: '台站 B.mseed', byte_offset: 512, byte_length: 1024}
    ]);
    const [gap] = report.issues;
    assert.equal(gap.kind, 'gap');
    assert.equal(gap.byte_offset, 512);
    assert.equal(gap.input_index, 2);
    assert.equal(gap.file_byte_offset, 0);
    const piped = run([...args, '--input', '-'], raw.subarray(512, 1024));
    assert.equal(piped.status, 0, piped.stderr);
    assert.deepEqual(JSON.parse(piped.stdout).issues, []);
    assert.equal(JSON.parse(piped.stdout).inputs[2].name, '-');
    const overlap = run([...args, '--input', alias]);
    assert.equal(overlap.status, 2, overlap.stderr);
    assert.ok(JSON.parse(overlap.stdout).has_errors);
    for (const target of [p, q, alias]) {
      assert.match(run([...args, '-o', target]).stderr, /replace an input/);
    }
    const fd = openSync(q, 'r');
    try {
      assert.match(run([...args.slice(0,-1), '-', '-o', alias], undefined, fd).stderr, /replace an input/);
    } finally { closeSync(fd); }
    assert.deepEqual(readFileSync(q), raw.subarray(1024, 2048));
    assert.match(run([...args, '--input', '-', '--input', '-']).stderr, /one input can be stdin/);
    assert.match(run(['inspect-mseed', '-', '--input', p, '--input', '-']).stderr, /one input can be stdin/);
    assert.match(run(['correct-wave', xml, '--input', p, '--input', q]).stderr, /duplicate option/);
  } finally { rmSync(root, { recursive: true, force: true }); }
});

test('validate options before consuming any miniSEED file or pipe', () => {
  const paths = [xml, '--input', path.join(__dirname, 'not-present.mseed'), '--input', '-'];
  assert.match(run(['correct-mseed', ...paths]).stderr, /missing --band/);
  assert.match(run(['correct-zne', ...paths, '--band', '0.02,0.04,4,8']).stderr, /missing --channels/);
  assert.match(run(['correct-mseed', ...paths, '--band', '0.02,0.04,4,8', '--context', '-1']).stderr, /context/);
});

test('horizontal peaks follow the requested units, output window and buffered context', () => {
  const common = ['correct-zne', zneXml, '--channels', zneIds, '--input', zneSeed,
    '--band', '0.02,0.04,4,8', '--from', '2010-02-27T06:53:00Z', '--until', '2010-02-27T06:54:00Z', '--context', '30'];
  for (const [unit, suffix] of [['displacement', 'm'], ['velocity', 'm_s'], ['acceleration', 'm_s2']]) {
    const args = [...common, '--unit', unit];
    const wave = run(args);
    assert.equal(wave.status, 0, wave.stderr);
    const samples = wave.stdout.trim().split(/\r?\n/).slice(1).map(line => line.split(','));
    const norm = row => Math.hypot(+row[2], +row[3]);
    const best = samples.reduce((a, b) => norm(b) > norm(a) ? b : a);
    const peaks = run([...args, '--format', 'peaks']);
    assert.equal(peaks.status, 0, peaks.stderr);
    const lines = peaks.stdout.trim().split(/\r?\n/);
    assert.equal(lines.length, 2);
    assert.equal(lines[0], 'first_utc,last_utc,samples,peak_utc,horizontal_' + suffix +
      ',north_' + suffix + ',east_' + suffix + ',azimuth_deg');
    const row = lines[1].split(',');
    assert.deepEqual(row.slice(0, 4), [samples[0][0], samples.at(-1)[0], '1200', best[0]]);
    assert.ok(Math.abs(+row[4] / norm(best) - 1) < 1e-12);
    assert.deepEqual(row.slice(5, 7), best.slice(2));
    const angle = (Math.atan2(+best[3], +best[2]) * 180 / Math.PI + 360) % 360;
    assert.ok(Math.abs(+row[7] - angle) < 1e-10);
  }
  const invalid = run(['correct-mseed', zneXml, '--format', 'peaks']);
  assert.equal(invalid.status, 1);
  assert.match(invalid.stderr, /peaks requires correct-zne/);
  assert.equal(invalid.stdout, '');
});
