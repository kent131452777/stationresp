'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const { mkdtempSync, writeFileSync, readFileSync, rmSync } = require('node:fs');
const { tmpdir } = require('node:os');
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
function run(args, input) {
  return spawnSync(process.execPath, [program, ...args], { encoding: 'utf8', input });
}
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
  const changed = original.replace(/(<Stage number="2">[\s\S]*?<InputUnits>\s*<Name>)V</, '$1Pa<');
  assert.notEqual(original, changed);
  const reference = path.join(__dirname, 'reference', 'anmo-velocity.fap');
  const result = run(['check', '-', '--input', reference, '--id', id, '--time', date], changed);
  assert.equal(result.status, 1, result.stderr);
  assert.match(result.stderr, /stage/i);
  assert.match(result.stderr, /Pa/);
  assert.equal(result.stdout, '');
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
