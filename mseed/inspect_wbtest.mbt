///|
test "inspection inventories unordered waveform sources and quantifies missing time" {
  let other = "FDSN:XX_OTHER_00_B_H_Z"
  let report = inspect_archive(
    [test_channel(), { ..test_channel(), station: "OTHER", }],
    packet(3) + packet(0, sid=other) + packet(1) + packet(0),
  ).unwrap()
  assert_eq(report.schema_version, 1)
  assert_false(report.has_errors)
  assert_eq(report.record_count, 4)
  assert_eq(report.sample_count, 16L)
  assert_eq(report.spans.length(), 3)
  assert_eq(report.spans[0].source_id, station_id)
  assert_eq(report.spans[0].channel_id, Some("XX.LAB.00.BHZ"))
  assert_eq(report.spans[0].sample_count, 8L)
  assert_eq(report.spans[0].record_count, 2)
  assert_eq(report.spans[0].last_time, "2020-01-01T00:00:01.750000000Z")
  assert_eq(report.issues.length(), 1)
  assert_eq(report.issues[0].kind, "gap")
  assert_eq(report.issues[0].duration_seconds, Some(1.0))
  assert_eq(report.issues[0].byte_offset, 0)
}

///|
test "inspection keeps independent metadata failures in one report" {
  let unknown = "FDSN:XX_MISSING_00_B_H_Z"
  let report = inspect_archive(
    [test_channel(rate=8.0)],
    packet(0, sid=unknown) + packet(0) + packet(1),
  ).unwrap()
  assert_true(report.has_errors)
  assert_eq(report.sample_count, 12L)
  assert_eq(report.spans.length(), 2)
  assert_eq(report.issues.filter(i => i.kind == "sample_rate").length(), 1)
  assert_eq(report.issues.filter(i => i.kind == "metadata").length(), 1)
  assert_eq(report.spans[1].channel_id, None)
  let rate_error = report.issues.filter(i => i.kind == "sample_rate")[0]
  assert_eq(rate_error.last_time, "2020-01-01T00:00:01.750000000Z")
}

///|
test "inspection splits an internal response handover and counts each raw record once" {
  let when = "2020-01-01T00:00:00.5Z"
  let old = { ..test_channel(), epoch: { start: None, end: Some(when), }, }
  let new = {
    ..test_channel(),
    epoch: { start: Some(when), end: None, },
    sensitivity: None,
    stages: [{ ..test_channel().stages[0], gain: 4.0, }],
  }
  let report = inspect_archive([new, old], packet(0)).unwrap()
  assert_false(report.has_errors)
  assert_eq(report.record_count, 1)
  assert_eq(report.spans.length(), 2)
  assert_eq(report.spans[0].sample_count, 2L)
  assert_eq(report.spans[1].sample_count, 2L)
  assert_eq(report.spans[1].first_time, "2020-01-01T00:00:00.500000000Z")
  assert_eq(report.issues[0].kind, "response_change")
  assert_eq(
    report.spans[1].response_start,
    Some("2020-01-01T00:00:00.500000000Z"),
  )
}

///|
test "inspection exposes samples after inherited metadata expires" {
  let parent = {
    ..test_channel(),
    parents: [{ start: None, end: Some("2020-01-01T00:00:00.5Z"), }],
  }
  let report = inspect_archive([parent], packet(0)).unwrap()
  assert_true(report.has_errors)
  assert_eq(report.sample_count, 4L)
  assert_eq(report.spans[0].sample_count, 3L)
  assert_eq(report.spans[1].sample_count, 1L)
  assert_eq(report.issues[0].first_time, "2020-01-01T00:00:00.750000000Z")
}

///|
test "inspection reports nested overlap without inventing a later gap" {
  let long = packet(
    0,
    count=12,
    payload=b"\x01\x00\x00\x00\xff\xff\x02\x00\x01\x00\x00\x00\xff\xff\x02\x00\x01\x00\x00\x00\xff\xff\x02\x00",
  )
  let report = inspect_archive([test_channel()], packet(3) + packet(1) + long).unwrap()
  assert_true(report.has_errors)
  assert_eq(report.sample_count, 20L)
  assert_eq(report.issues.filter(i => i.kind == "overlap").length(), 1)
  assert_eq(report.issues.filter(i => i.kind == "gap").length(), 0)
}

///|
test "inspection keeps exact selected sample bounds and period-form rates" {
  let report = inspect_archive(
    [test_channel()],
    packet(1, rate=-0.25) + packet(0),
    source_id="XX.LAB.00.BHZ",
    from="2020-01-01T00:00:00.500000001Z",
    until="2020-01-01T00:00:01.5Z",
  ).unwrap()
  assert_false(report.has_errors)
  assert_eq(report.sample_count, 3L)
  assert_eq(report.spans.length(), 1)
  assert_eq(report.spans[0].first_time, "2020-01-01T00:00:00.750000000Z")
  assert_eq(report.spans[0].last_time, "2020-01-01T00:00:01.250000000Z")
}

///|
test "inspection preserves clock tolerance and a genuine leap second" {
  let before = packet(59, year=2016, day=366, hour=23, minute=59)
  let leap = packet(60, year=2016, day=366, hour=23, minute=59, fraction=1000)
  let after = packet(0, year=2017, day=1)
  let report = inspect_archive([test_channel()], after + leap + before).unwrap()
  assert_false(report.has_errors)
  assert_eq(report.spans.length(), 1)
  assert_eq(report.issues.length(), 0)
  assert_eq(report.sample_count, 12L)
}

///|
test "inspection rejects malformed numeric payloads instead of reporting their declared counts" {
  err_has(inspect_archive([test_channel()], packet(0) + b"MS"), "byte")
  err_has(inspect_archive([test_channel()], packet(0, count=6)), "byte")
  err_has(inspect_archive([test_channel()], b""), "empty")
}

///|
test "inspection cannot publish an infinite frequency from a finite negative period" {
  err_has(
    inspect_archive(
      [test_channel()],
      packet(0, rate=-5.0e-324, count=1, payload=b"\x01\x00"),
    ),
    "finite",
  )
}

///|
test "inspection follows the same epoch splits as calibration even between sample instants" {
  let hidden = {
    ..test_channel(),
    epoch: {
      start: Some("2020-01-01T00:00:00.8Z"),
      end: Some("2020-01-01T00:00:00.9Z"),
    },
  }
  let report = inspect_archive([test_channel(), hidden], packet(0) + packet(1)).unwrap()
  let calibrated = calibrate_archive(
    [test_channel(), hidden],
    packet(0) + packet(1),
    archive_band,
  ).unwrap()
  assert_eq(report.spans.length(), calibrated.length())
}

///|
test "inspection accumulates unit mismatch and overlapping response metadata" {
  let unknown_unit = {
    ..test_channel(),
    sensitivity: None,
    stages: [{ ..test_channel().stages[0], output_unit: "V", }],
  }
  let bad_unit = inspect_archive([unknown_unit], packet(0)).unwrap()
  assert_true(bad_unit.has_errors)
  assert_eq(bad_unit.issues[0].kind, "recorded_unit")
  let extra = {
    ..test_channel(),
    epoch: { start: Some("2020-01-01T00:00:00.5Z"), end: None, },
  }
  let conflict = inspect_archive([test_channel(), extra], packet(0)).unwrap()
  assert_true(conflict.has_errors)
  assert_eq(conflict.spans.length(), 2)
  assert_eq(conflict.issues[0].kind, "metadata")
}

///|
test "inspection resolves aliases that move between stations inside one record" {
  let recorder = "sensor:portable"
  let when = "2020-01-01T00:00:00.5Z"
  let a = {
    ..test_channel(id=recorder),
    epoch: { start: None, end: Some(when), },
  }
  let b = {
    ..test_channel(id=recorder),
    station: "NEXT",
    epoch: { start: Some(when), end: None, },
  }
  let report = inspect_archive(
    [a, b],
    packet(0, sid=recorder),
    source_id="XX.NEXT.00.BHZ",
  ).unwrap()
  assert_false(report.has_errors)
  assert_eq(report.sample_count, 2L)
  assert_eq(report.record_count, 1)
  assert_eq(report.spans[0].channel_id, Some("XX.NEXT.00.BHZ"))
  assert_eq(report.spans[0].first_time, "2020-01-01T00:00:00.500000000Z")
  let retired = inspect_archive(
    [a, b],
    packet(0, sid=recorder),
    source_id="XX.LAB.00.BHZ",
  ).unwrap()
  assert_eq(retired.sample_count, 2L)
  assert_eq(retired.spans.length(), 1)
  assert_eq(retired.spans[0].last_time, "2020-01-01T00:00:00.250000000Z")
}

///|
test "inspection groups a continuous metadata problem without repeating timestamps" {
  let missing = inspect_archive([], packet(0) + packet(1)).unwrap()
  assert_eq(missing.sample_count, 8L)
  assert_eq(missing.spans.length(), 1)
  assert_eq(missing.issues.length(), 1)
  assert_eq(missing.issues[0].last_time, "2020-01-01T00:00:01.750000000Z")
  let conflict = inspect_archive(
    [test_channel(), { ..test_channel(), sensitivity: None, }],
    packet(0) + packet(1),
  ).unwrap()
  assert_eq(conflict.spans.length(), 1)
  assert_eq(conflict.issues.length(), 1)
}

///|
test "inspection reports missing samples before an instrument handover" {
  let when = "2020-01-01T00:00:02Z"
  let old = { ..test_channel(), epoch: { start: None, end: Some(when), }, }
  for rate in [4.0, 8.0] {
    let new = {
      ..test_channel(rate~),
      epoch: { start: Some(when), end: None, },
    }
    let report = inspect_archive([old, new], packet(0) + packet(2, rate~)).unwrap()
    let gaps = report.issues.filter(i => i.kind == "gap")
    assert_false(report.has_errors)
    assert_eq(gaps.length(), 1)
    assert_eq(gaps[0].duration_seconds, Some(1.0))
    assert_eq(gaps[0].first_time, "2020-01-01T00:00:01.000000000Z")
  }
}

///|
test "inspection collects incompatible inherited dates without discarding other sources" {
  let broken = {
    ..test_channel(id="sensor:broken"),
    epoch: { start: Some("2020-01-01"), end: None, },
    parents: [{ start: None, end: Some("2019-01-01"), }],
  }
  let other = { ..test_channel(rate=8.0), station: "OTHER", }
  let report = inspect_archive(
    [broken, other],
    packet(0, sid="sensor:broken") + packet(0, sid="FDSN:XX_OTHER_00_B_H_Z"),
  ).unwrap()
  assert_true(report.has_errors)
  assert_eq(report.sample_count, 8L)
  assert_eq(report.issues.filter(i => i.kind == "metadata").length(), 1)
  assert_eq(report.issues.filter(i => i.kind == "sample_rate").length(), 1)
  let selected = inspect_archive(
    [broken],
    packet(0, sid="sensor:broken"),
    source_id="XX.LAB.00.BHZ",
  ).unwrap()
  assert_true(selected.has_errors)
  assert_eq(selected.sample_count, 4L)
}

///|
test "inspection accepts a new instrument clock between ticks of the old one" {
  let when = "2020-01-01T00:00:00.875Z"
  let old = { ..test_channel(), epoch: { start: None, end: Some(when), }, }
  let new = { ..test_channel(), epoch: { start: Some(when), end: None, }, }
  let data = packet(0) + packet(0, fraction=875000000)
  let report = inspect_archive([old, new], data).unwrap()
  assert_false(report.has_errors)
  assert_eq(report.issues.filter(i => i.kind == "clock_overlap").length(), 0)
  assert_eq(
    report.spans.length(),
    calibrate_archive([old, new], data, archive_band).unwrap().length(),
  )
}

///|
test "inspection reports a backward clock without an epoch change" {
  let report = inspect_archive(
    [test_channel()],
    packet(0) + packet(0, fraction=900000000),
  ).unwrap()
  assert_true(report.has_errors)
  assert_eq(report.issues[0].kind, "clock_overlap")
  assert_eq(report.spans.length(), 2)
}

///|
test "inspection identifies a valid new sampling rate and rejects non-finite payloads" {
  let when = "2020-01-01T00:00:01Z"
  let a = { ..test_channel(), epoch: { start: None, end: Some(when), }, }
  let b = {
    ..test_channel(rate=8.0),
    epoch: { start: Some(when), end: None, },
  }
  let report = inspect_archive([a, b], packet(0) + packet(1, rate=8.0)).unwrap()
  assert_false(report.has_errors)
  assert_eq(report.spans[1].sample_rate_hz, 8.0)
  assert_eq(report.issues.filter(i => i.kind == "rate_change").length(), 1)
  err_has(
    inspect_archive(
      [test_channel()],
      packet(
        0,
        encoding=4,
        count=2,
        payload=b"\x00\x00\xc0\x7f\x00\x00\x80\x3f",
      ),
    ),
    "finite",
  )
}
