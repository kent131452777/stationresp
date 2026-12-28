'use strict';

const fs = require('node:fs');
const path = require('node:path');
const { randomUUID } = require('node:crypto');

function usage(version) {
  return `StationResp ${version} — seismic instrument response tools

Usage: stationresp COMMAND STATION.xml [options]
       stationresp --version | --help | --licenses
  list              List channel epochs, sample rates and filter counts
  describe          Show the matching epoch, original units and filter stages as JSON
  eval              Evaluate a complex response at selected frequencies
  check             Compare an external FAP table, returning exit code 2 for differences
  inspect-mseed     Inspect sample spans, gaps and response metadata before calibration
  correct-spectrum  Convert complex counts to a ground-motion spectrum
  correct-wave      Remove instrument response from a timestamped count series
  correct-mseed     Calibrate a channel directly from a miniSEED 2 or 3 archive
  correct-archive   Calibrate all sources, splitting at gaps and response changes
  correct-zne-archive  Calibrate each common continuous Z/N/E segment in UTC order
  correct-zne       Calibrate three sensor axes to geographic up, north and east

Selection: --id NET.STA.LOC.CHA (or FDSN source ID), --time ISO-8601
Frequency: --frequencies 0.01,0.1,1 or --logspace MIN,MAX,COUNT
Motion:    --unit native|displacement|velocity|acceleration (default velocity)
Recorded:  --input-unit UNIT for inverse calibration (default counts)
Input:     --input FILE, or --input - for stdin (binary for miniSEED)
           For miniSEED repeat --input per file, in any order. Use stdin once.
Inspect:   inspect-mseed writes JSON, accepts --id, --from, --until and --input-unit.
           Exit 0: no errors (may contain gaps); 2: report has errors; 1: invalid input.
Check:     --input reference.fap, optional --rtol 0.0001 --atol 0 --phase-tol 0.01
Waveform:  --band F1,F2,F3,F4 in Hz, optional --taper 0.05 (fraction per end).
           Calibrate one continuous channel per selection.
Archive:   --id NET.STA.LOC.CHA or full source ID, --from ISO-8601 (inclusive),
           --until ISO-8601 (exclusive). Both time limits are optional.
           correct-archive numbers independent segments by source ID and UTC.
Context:   correct-mseed and correct-zne accept --context SECONDS (default 0).
           With --from and --until, calibrate that much real data on each side,
           then output only [from, until). Missing context is an error.
ZNE:       --channels ID1,ID2,ID3 from the same station and location, in any order.
           correct-zne-archive splits at gaps, recorder or response changes.
           Uses their overlapping samples. Choose displacement, velocity or acceleration.
Peaks:     --format peaks on either ZNE command writes one CSV row per run.
           Maximum simultaneous horizontal magnitude, UTC and azimuth in degrees
           clockwise from true north (blank for zero motion). First tie wins.
Output:    -o, --output FILE (default stdout). STATION.xml may also be -.
SAC:       All miniSEED correction commands accept --format sac
           with -o NEW_DIRECTORY. Default --format csv writes SI values.
           SAC v6 stores nm, nm/s or nm/s^2 and includes a processing manifest.
`;
}

const optionsByCommand = {
  list: [],
  describe: ['id', 'time'],
  eval: ['id', 'time', 'frequencies', 'logspace', 'unit'],
  check: ['id', 'time', 'input', 'unit', 'rtol', 'atol', 'phase-tol'],
  'inspect-mseed': ['input', 'id', 'from', 'until', 'input-unit'],
  'correct-spectrum': ['id', 'time', 'input', 'unit', 'input-unit'],
  'correct-wave': ['input', 'unit', 'input-unit', 'band', 'taper'],
  'correct-mseed': ['input', 'unit', 'input-unit', 'band', 'taper', 'id', 'from', 'until', 'context', 'format'],
  'correct-archive': ['input', 'unit', 'input-unit', 'band', 'taper', 'id', 'from', 'until', 'format'],
  'correct-zne-archive': ['input', 'unit', 'input-unit', 'band', 'taper', 'channels', 'from', 'until', 'format'],
  'correct-zne': ['input', 'unit', 'input-unit', 'band', 'taper', 'channels', 'from', 'until', 'context', 'format'],
};
const decimal = /^[+-]?(?:\d+\.?\d*|\.\d+)(?:[Ee][+-]?\d+)?$/;
function number(value, label) {
  const s = String(value).trim();
  if (!decimal.test(s) || !Number.isFinite(Number(s)))
    throw Error('invalid ' + label + ': ' + value);
  return Number(s);
}
function numbers(s, label) {
  return s.split(',').map((x) => number(x, label));
}
function contextSeconds(value = '0') {
  const result = number(value, 'context seconds');
  if (result < 0) throw Error('event context must be finite and nonnegative');
  if (result === 0 && /[1-9]/.test(String(value).split(/[Ee]/)[0]))
    throw Error('invalid context seconds: nonzero value underflows to zero');
  return result;
}
function required(opts, key) {
  if (!opts.has(key)) throw Error('missing --' + key);
  return opts.get(key);
}
const archiveCommands = new Set([
  'inspect-mseed', 'correct-mseed', 'correct-archive', 'correct-zne', 'correct-zne-archive',
]);
function parseOptions(cmd, args) {
  const allowed = optionsByCommand[cmd];
  if (!allowed) throw Error('unknown command ' + cmd + ' (see --help)');
  const opts = new Map();
  for (let i = 0; i < args.length; i += 2) {
    const flag = args[i];
    const key = flag === '-o' ? 'output' : flag.startsWith('--') ? flag.slice(2) : '';
    if (key !== 'output' && !allowed.includes(key))
      throw Error('unknown option ' + flag + ' for ' + cmd);
    if (key === 'input' && archiveCommands.has(cmd) && i + 1 < args.length) {
      if (!opts.has(key)) opts.set(key, []);
      opts.get(key).push(args[i + 1]);
      continue;
    }
    if (opts.has(key) || i + 1 === args.length)
      throw Error('duplicate option or missing value for ' + flag);
    opts.set(key, args[i + 1]);
  }
  return opts;
}
function frequencies(opts) {
  if (opts.has('frequencies') === opts.has('logspace'))
    throw Error('choose --frequencies or --logspace');
  if (opts.has('frequencies')) return numbers(opts.get('frequencies'), 'frequency');
  const spec = numbers(opts.get('logspace'), 'logarithmic grid');
  const [low, high, n] = spec;
  if (
    spec.length !== 3 ||
    !(0 < low && low < high) ||
    !Number.isSafeInteger(n) ||
    n < 2 ||
    n > 1000000
  )
    throw Error('expected positive MIN < MAX and COUNT between 2 and 1000000');
  return Array.from({ length: n }, (_, i) =>
    i === 0
      ? low
      : i === n - 1
        ? high
        : Math.exp(Math.log(low) + ((Math.log(high) - Math.log(low)) * i) / (n - 1)),
  );
}
function readText(file) {
  return new TextDecoder('utf-8', { fatal: true }).decode(readBytes(file));
}
function readBytes(file) {
  return fs.readFileSync(file === '-' ? 0 : file);
}
// Keep the original buffers separate. A short last record must fail in
// its own file, even if bytes from the next input would complete it.
function readArchive(paths) {
  let total = 0;
  const inputs = [];
  const buffers = paths.map((file, i) => {
    const bytes = readBytes(file);
    const name = path.basename(file);
    if (!bytes.length && paths.length > 1)
      throw Error('empty miniSEED input ' + (i + 1) + ' (' + name + ')');
    inputs.push({ index: i + 1, name, byte_offset: total, byte_length: bytes.length });
    total += bytes.length;
    if (total > 2147483647) throw Error('combined miniSEED inputs exceed 2147483647 bytes');
    return bytes;
  });
  return { first: buffers[0], extra: buffers.slice(1), inputs };
}

function locate(inputs, offset) {
  let lo = 0, hi = inputs.length;
  while (lo + 1 < hi) {
    const mid = Math.floor((lo + hi) / 2);
    if (inputs[mid].byte_offset > offset) hi = mid;
    else lo = mid;
  }
  return { input_index: lo + 1, file_byte_offset: offset - inputs[lo].byte_offset };
}

function archiveFailure(inputs, error) {
  if (inputs.length === 1) return error;
  // Calibration errors may refer to a pair of records on different axes.
  const match = /miniSEED bytes? (\d+)(?: and (\d+))?/.exec(error.message);
  if (!match) return error;
  const labels = match.slice(1).filter(Boolean).map(value => {
    const { input_index, file_byte_offset } = locate(inputs, Number(value));
    return 'input ' + input_index + ' (' + inputs[input_index - 1].name + ') byte ' + file_byte_offset;
  });
  return Error(labels.join(' and ') + ': ' + error.message);
}
function csvField(value) {
  const s = value == null ? '' : String(value);
  return /[",\r\n]/.test(s) ? '"' + s.replaceAll('"', '""') + '"' : s;
}
function csv(rows) {
  return rows.map((row) => row.map(csvField).join(',')).join('\n') + '\n';
}
// These input tables contain numeric values, FDSN identifiers and ISO times.
// Each sample occupies one line; quotes and doubled quotes follow CSV rules.
function splitRow(line) {
  const row = [];
  let pos = 0;
  while (pos <= line.length) {
    let cell = '';
    if (line[pos] === '"') {
      pos++;
      let closed = false;
      while (pos < line.length) {
        const ch = line[pos++];
        if (ch !== '"') cell += ch;
        else if (line[pos] === '"') {
          cell += '"';
          pos++;
        } else {
          closed = true;
          break;
        }
      }
      if (!closed || (pos < line.length && line[pos] !== ','))
        throw Error('malformed quoted CSV field');
    } else {
      const end = line.indexOf(',', pos);
      cell = line.slice(pos, end < 0 ? line.length : end);
      if (cell.includes('"')) throw Error('unexpected quote in CSV field');
      pos = end < 0 ? line.length : end;
    }
    row.push(cell);
    if (pos === line.length) break;
    pos++;
  }
  return row;
}
function table(text, fields) {
  const lines = text.split(/\r?\n/).filter((l) => l.trim() !== '');
  if (lines.length < 2) throw Error('CSV needs a header and data rows');
  const header = splitRow(lines[0]).map((s) => s.trim());
  if (new Set(header).size !== header.length) throw Error('duplicate CSV column');
  const indices = fields.map((k) => {
    const i = header.indexOf(k);
    if (i < 0) throw Error('missing CSV column ' + k);
    return i;
  });
  return lines.slice(1).map((line, i) => {
    const row = splitRow(line);
    if (row.length !== header.length) throw Error('wrong column count on CSV row ' + (i + 2));
    return indices.map((j) => row[j]);
  });
}
function publish(file, text, inputs) {
  if (!file || file === '-') {
    process.stdout.write(text);
    return;
  }
  let dest;
  try {
    dest = fs.statSync(file, { bigint: true });
  } catch (err) {
    if (err.code !== 'ENOENT') throw err;
  }
  if (dest && !dest.isFile()) throw Error('output must be a regular file');
  if (dest)
    for (const input of inputs.filter(Boolean)) {
      const st = input === '-'
        ? fs.fstatSync(0, { bigint: true })
        : fs.statSync(input, { bigint: true });
      if (st.isFile() && st.dev === dest.dev && st.ino === dest.ino)
        throw Error('output would replace an input file');
    }
  const temp = path.join(
    path.dirname(path.resolve(file)),
    '.stationresp-' + randomUUID() + '.tmp',
  );
  try {
    fs.writeFileSync(temp, text, { flag: 'wx' });
    fs.renameSync(temp, file);
  } finally {
    try {
      fs.unlinkSync(temp);
    } catch (err) {
      if (err.code !== 'ENOENT') throw err;
    }
  }
}
function waveColumn(unit) {
  return {
    velocity: 'velocity_m_s',
    displacement: 'displacement_m',
    acceleration: 'acceleration_m_s2',
    native: 'native_value',
  }[unit];
}
function requireNewDirectory(file) {
  if (!file || file === '-' || !file.trim()) throw Error('SAC output needs -o NEW_DIRECTORY');
  try {
    fs.lstatSync(file);
  } catch (err) {
    if (err.code === 'ENOENT') return;
    throw err;
  }
  throw Error('SAC output already exists: ' + file);
}
function publishSac(file, files, cmd, opts, version, inputs) {
  const destination = path.resolve(file);
  const lock = destination + '.stationresp.lock';
  // Cooperating exporters serialize the final existence check and rename.
  const descriptor = fs.openSync(lock, 'wx');
  let temp;
  try {
    requireNewDirectory(destination);
    temp = fs.mkdtempSync(path.join(path.dirname(destination), '.stationresp-'));
    const entries = files.map(({ data, ...entry }, i) => {
      const id = encodeURIComponent(entry.channel).replace(/[!'()*]/g, c => '%' + c.charCodeAt(0).toString(16).toUpperCase());
      const name = String(i + 1).padStart(6, '0') + '-' + id + '.sac';
      fs.writeFileSync(path.join(temp, name), data, { flag: 'wx' });
      if (cmd === 'correct-zne-archive') entry.segment = Math.floor(i / 3) + 1;
      return { file: name, ...entry };
    });
    const motion = opts.get('unit') ?? 'velocity';
    const manifest = {
      stationresp_version: version,
      format: 'SAC', nvhdr: 6, byte_order: 'little-endian', sample_type: 'float32',
      motion, unit: { displacement: 'nm', velocity: 'nm/s', acceleration: 'nm/s^2' }[motion],
      processing: {
        command: cmd,
        ...(inputs.length > 1 ? { inputs } : {}),
        band_hz: numbers(opts.get('band'), 'band corner'),
        taper_fraction: number(opts.get('taper') ?? '0.05', 'taper fraction'),
        input_unit: opts.get('input-unit') ?? 'counts',
        source: opts.get('id') ?? null,
        channels: opts.has('channels') ? opts.get('channels').split(',').map(s => s.trim()) : null,
        from: opts.get('from') ?? null, until: opts.get('until') ?? null,
        context_seconds: contextSeconds(opts.get('context')),
      },
      files: entries,
    };
    fs.writeFileSync(path.join(temp, 'manifest.json'), JSON.stringify(manifest, null, 2) + '\n', { flag: 'wx' });
    requireNewDirectory(destination);
    fs.renameSync(temp, destination);
    temp = undefined;
  } finally {
    try { if (temp) fs.rmSync(temp, { recursive: true, force: true }); }
    finally { fs.closeSync(descriptor); fs.unlinkSync(lock); }
  }
}
function waveTable(source, times, values, unit) {
  return csv([
    ['source_id', 'time_utc', waveColumn(unit)],
    ...times.map((time, i) => [source, time, values[i]]),
  ]);
}

function calibrationOptions(cmd, opts) {
  const band = Float64Array.from(numbers(required(opts, 'band'), 'band corner'));
  const taper = opts.has('taper') ? number(opts.get('taper'), 'taper fraction') : 0.05;
  const recordedUnit = opts.get('input-unit') ?? 'counts';
  const context = contextSeconds(opts.get('context'));
  let ids;
  if (cmd === 'correct-zne' || cmd === 'correct-zne-archive') {
    ids = required(opts, 'channels').split(',').map(id => id.trim());
    if (ids.length !== 3 || ids.some(id => !id))
      throw Error('--channels requires three nonempty channel IDs');
  }
  return { band, taper, recordedUnit, context, ids };
}

function calibratedArchive(cmd, opts, core, xml, unit, archive, options) {
  const { band, taper, recordedUnit, context, ids } = options;
  const from = opts.get('from') ?? '';
  const until = opts.get('until') ?? '';
  const sac = opts.get('format') === 'sac';
  if (ids) {
    const split = cmd === 'correct-zne-archive';
    const args = [xml, archive.first, ids, band, unit, taper, from, until, recordedUnit];
    const result = split
      ? (sac ? core.correctZneArchiveSac : core.correctZneArchive)(...args, archive.extra)
      : (sac ? core.correctZneSac : core.correctZne)(...args, context, archive.extra);
    if (sac) return result;
    const suffix = { displacement: 'm', velocity: 'm_s', acceleration: 'm_s2' }[unit];
    const traces = split ? result : [result];
    const prefix = split ? ['segment'] : [];
    if (opts.get('format') === 'peaks') {
      const rows = [[...prefix, 'first_utc', 'last_utc', 'samples', 'peak_utc',
        'horizontal_' + suffix, 'north_' + suffix, 'east_' + suffix, 'azimuth_deg']];
      for (const [index, { times, north, east }] of traces.entries()) {
        const [i, magnitude, azimuth] = JSON.parse(core.horizontalPeak(north, east));
        rows.push([...(split ? [index + 1] : []), times[0], times.at(-1), times.length,
          times[i], magnitude, north[i], east[i], azimuth]);
      }
      return csv(rows);
    }
    const rows = [[...prefix, 'time_utc', 'up_' + suffix, 'north_' + suffix, 'east_' + suffix]];
    for (const [index, trace] of traces.entries()) {
      for (let i = 0; i < trace.times.length; i++) {
        const row = [trace.times[i], trace.up[i], trace.north[i], trace.east[i]];
        if (split) row.unshift(index + 1);
        rows.push(row);
      }
    }
    return csv(rows);
  }
  const args = [
    xml,
    archive.first,
    band,
    unit,
    taper,
    opts.get('id') ?? '',
    from,
    until,
    recordedUnit,
  ];
  const trace = sac ? core.correctSac(...args, cmd === 'correct-archive', context, archive.extra)
    : cmd === 'correct-archive' ? core.correctArchive(...args, archive.extra)
      : core.correctMseed(...args, context, archive.extra);
  if (sac) return trace;
  if (cmd === 'correct-archive') {
    const rows = [['source_id', 'segment', 'time_utc', waveColumn(unit)]];
    for (const [index, segment] of trace.entries()) {
      for (let i = 0; i < segment.times.length; i++)
        rows.push([segment.source, index + 1, segment.times[i], segment.values[i]]);
    }
    return csv(rows);
  }
  return waveTable(trace.source, trace.times, trace.values, unit);
}

function calibratedTable(opts, core, xml, unit) {
  const { band, taper, recordedUnit } = calibrationOptions('correct-wave', opts);
  const rows = table(readText(required(opts, 'input')), ['source_id', 'time_utc', 'value']);
  const source = rows[0][0];
  if (rows.some((row) => row[0] !== source))
    throw Error('waveform contains multiple source IDs; extract one channel first');
  const times = rows.map((row) => row[1]);
  const counts = Float64Array.from(rows, (row) => number(row[2], 'sample'));
  const values = core.correctWave(
    xml,
    source,
    JSON.stringify(times),
    counts,
    band,
    unit,
    taper,
    recordedUnit,
  );
  return waveTable(source, times, values, unit);
}

function main(argv, core, version, licenses) {
  if (!argv.length || argv[0] === '--help' || argv[0] === '-h') {
    process.stdout.write(usage(version));
    return;
  }
  if (argv[0] === '--version') {
    process.stdout.write(version + '\n');
    return;
  }
  if (argv[0] === '--licenses') {
    process.stdout.write(licenses);
    return;
  }
  const [cmd, file, ...args] = argv;
  const opts = parseOptions(cmd, args);
  const format = opts.get('format') ?? 'csv';
  if (format === 'peaks' && !['correct-zne', 'correct-zne-archive'].includes(cmd))
    throw Error('--format peaks requires correct-zne or correct-zne-archive');
  if (!['csv', 'sac', 'peaks'].includes(format)) throw Error('unknown waveform format ' + format);
  if (format === 'sac') requireNewDirectory(opts.get('output'));
  if (!file) throw Error('supply a StationXML file or - for stdin');
  const inputs = [file].concat(opts.get('input') ?? []);
  if (inputs.filter(name => name === '-').length > 1) throw Error('only one input can be stdin');
  const xml = readText(file);
  const unit = opts.get('unit') ?? 'velocity';
  const id = opts.get('id');
  const at = opts.get('time');
  if (['describe', 'eval', 'check', 'correct-spectrum'].includes(cmd)) {
    required(opts, 'id');
    required(opts, 'time');
  }
  const hasUnit = ['native', 'displacement', 'velocity', 'acceleration'].includes(unit);
  if (!hasUnit) throw Error('unknown motion unit ' + unit);
  let result;
  if (archiveCommands.has(cmd)) {
    for (const key of ['id', 'from', 'until']) {
      if (opts.has(key) && !opts.get(key).trim()) throw Error('empty value for --' + key);
    }
    const paths = required(opts, 'input');
    const options = cmd === 'inspect-mseed' ? null : calibrationOptions(cmd, opts);
    const archive = readArchive(paths);
    try {
      if (cmd === 'inspect-mseed') {
        const report = JSON.parse(core.inspectMseed(xml, archive.first,
          opts.get('id') ?? '', opts.get('from') ?? '', opts.get('until') ?? '',
          opts.get('input-unit') ?? 'counts', archive.extra));
        if (archive.extra.length) {
          report.inputs = archive.inputs;
          for (const issue of report.issues) Object.assign(issue, locate(archive.inputs, issue.byte_offset));
        }
        result = JSON.stringify(report, null, 2) + '\n';
        if (report.has_errors) process.exitCode = 2;
      } else {
        result = calibratedArchive(cmd, opts, core, xml, unit, archive, options);
      }
    } catch (err) {
      throw archiveFailure(archive.inputs, err);
    }
    if (format === 'sac')
      return publishSac(opts.get('output'), result, cmd, opts, version, archive.inputs);
  } else if (cmd === 'list') {
    const channels = JSON.parse(core.inventory(xml));
    result = csv([
      [
        'id',
        'start',
        'end',
        'sample_rate_hz',
        'stage_count',
        'input_unit',
        'output_unit',
        'source_id',
      ],
      ...channels.map((c) => [
        c.id,
        c.start,
        c.end,
        c.sample_rate_hz,
        c.stages.length,
        c.input_unit,
        c.output_unit,
        c.source_id,
      ]),
    ]);
  } else if (cmd === 'describe') {
    result = JSON.stringify(JSON.parse(core.describe(xml, id, at)), null, 2) + '\n';
  } else if (cmd === 'check') {
    const text = readText(required(opts, 'input'))
      .split(/\r?\n/)
      .filter((l) => l.trim() && !l.trimStart().startsWith('#'));
    if (!text.length) throw Error('reference table has no data');
    const rows = text[0].includes(',')
      ? table(text.join('\n'), ['frequency_hz', 'amplitude', 'phase_deg'])
      : text.map((l, i) => {
          const fields = l.trim().split(/\s+/);
          if (fields.length !== 3)
            throw Error('expected frequency amplitude phase on FAP row ' + (i + 1));
          return fields;
        });
    const data = Float64Array.from(rows.flat(), (v) => number(v, 'FAP value'));
    const checked = JSON.parse(
      core.compareFap(
        xml,
        id,
        at,
        data,
        unit,
        number(opts.get('rtol') ?? '0.0001', 'rtol'),
        number(opts.get('atol') ?? '0', 'atol'),
        number(opts.get('phase-tol') ?? '0.01', 'phase tolerance'),
      ),
    );
    const columns = [
      'frequency_hz',
      'reference_amplitude',
      'amplitude',
      'amplitude_error',
      'phase_error_deg',
      'passed',
    ];
    result = csv([columns, ...checked.map((row) => columns.map((k) => row[k]))]);
    if (checked.some((r) => !r.passed)) process.exitCode = 2;
  } else if (cmd === 'correct-wave') {
    result = calibratedTable(opts, core, xml, unit);
  } else {
    let fsamples, values;
    if (cmd === 'eval') {
      fsamples = frequencies(opts);
      values = core.evaluate(xml, id, at, Float64Array.from(fsamples), unit);
    } else {
      const rows = table(readText(required(opts, 'input')), [
        'frequency_hz',
        'real',
        'imaginary',
      ]);
      fsamples = rows.map((row) => number(row[0], 'frequency'));
      const data = Float64Array.from(
        rows.flatMap((row) => [
          number(row[1], 'real coefficient'),
          number(row[2], 'imaginary coefficient'),
        ]),
      );
      values = core.correctSpectrum(
        xml,
        id,
        at,
        Float64Array.from(fsamples),
        data,
        unit,
        opts.get('input-unit') ?? 'counts',
      );
    }
    result = csv([
      ['frequency_hz', 'real', 'imaginary', 'amplitude', 'phase_deg'],
      ...fsamples.map((f, i) => {
        const re = values[2 * i],
          im = values[2 * i + 1];
        return [f, re, im, Math.hypot(re, im), (Math.atan2(im, re) * 180) / Math.PI];
      }),
    ]);
  }
  publish(opts.get('output'), result, inputs);
}
module.exports = main;
