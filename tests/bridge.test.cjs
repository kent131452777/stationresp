'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const path = require('node:path');
const root = path.resolve(__dirname, '..');
const core = require(path.join(root, '_build/js/release/build/bridge/bridge.js'));

test('exported JavaScript calibration functions retain omitted-context behavior', () => {
  const fixture = path.join(__dirname, 'reference/zne');
  const xml = readFileSync(path.join(fixture, 'anmo.xml'), 'utf8');
  const raw = new Uint8Array(readFileSync(path.join(fixture, 'anmo.mseed')));
  const band = new Float64Array([0.02, 0.04, 4, 8]);
  const start = '2010-02-27T06:53:15Z';
  const end = '2010-02-27T06:54:15Z';
  const scalar = [xml, raw, band, 'velocity', 0.05, 'IU.ANMO.00.BHZ', start, end, 'counts'];
  const zne = [xml, raw, ['IU.ANMO.00.BH1', 'IU.ANMO.00.BH2', 'IU.ANMO.00.BHZ'], band, 'velocity', 0.05, start, end, 'counts'];
  for (const [fn, args] of [[core.correctMseed, scalar], [core.correctZne, zne],
                           [core.correctSac, [...scalar, false]], [core.correctZneSac, zne]]) {
    assert.deepEqual(fn(...args), fn(...args, 0));
    assert.throws(() => fn(...args, NaN), /context/);
  }
});

test('all miniSEED exports accept the old positional call and separately framed buffers', () => {
  const fixture = path.join(__dirname, 'reference/zne');
  const xml = readFileSync(path.join(fixture, 'anmo.xml'), 'utf8');
  const raw = new Uint8Array(readFileSync(path.join(fixture, 'anmo.mseed')));
  const band = new Float64Array([0.02, 0.04, 4, 8]);
  const ids = ['IU.ANMO.00.BH1', 'IU.ANMO.00.BH2', 'IU.ANMO.00.BHZ'];
  const start = '2010-02-27T06:53:15Z';
  const end = '2010-02-27T06:53:17Z';
  const scalar = [band, 'velocity', 0.05, ids[2], start, end, 'counts'];
  const zne = [ids, band, 'velocity', 0.05, start, end, 'counts'];
  const first = raw.subarray(0, 17 * 512);
  const more = [raw.subarray(33 * 512), raw.subarray(17 * 512, 33 * 512)];
  for (const [fn, args] of [
    [core.inspectMseed, ['', start, end, 'counts']],
    [core.correctMseed, [...scalar, 0]], [core.correctArchive, scalar],
    [core.correctSac, [...scalar, false, 0]], [core.correctSac, [...scalar, true, 0]],
    [core.correctZne, [...zne, 0]], [core.correctZneArchive, zne],
    [core.correctZneSac, [...zne, 0]], [core.correctZneArchiveSac, zne],
  ]) {
    assert.deepEqual(fn(xml, first, ...args, more), fn(xml, raw, ...args));
  }
});

test('horizontal peak bridge preserves an undefined azimuth and rejects invalid pairs', () => {
  const zero = new Float64Array([0, 0]);
  assert.deepEqual(JSON.parse(core.horizontalPeak(zero, zero)), [0, 0, null]);
  assert.throws(() => core.horizontalPeak(zero, new Float64Array([1])), /equal length/);
  assert.throws(() => core.horizontalPeak(zero, new Float64Array([1, NaN])), /sample 1/);
});
