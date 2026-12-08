///|
test "archive calibrates unordered sources and gaps as independently filtered segments" {
  let other = "FDSN:XX_OTHER_00_B_H_Z"
  let channels = [test_channel(), { ..test_channel(), station: "OTHER", }]
  let data = packet(3) + packet(0, sid=other) + packet(0) + packet(1)
  let all = calibrate_archive(channels, data, archive_band).unwrap()
  assert_eq(all.length(), 3)
  assert_eq(all[0].source_id, station_id)
  assert_eq(all[0].times.length(), 8)
  assert_eq(all[1].times[0], "2020-01-01T00:00:03.000000000Z")
  assert_eq(all[2].source_id, other)
  assert_eq(
    all[0].values,
    calibrate(channels, packet(0) + packet(1), archive_band).unwrap().values,
  )
  assert_eq(
    all[1].values,
    calibrate(channels, packet(3), archive_band).unwrap().values,
  )
}

///|
test "archive splits a record at a shared response handover sample" {
  let when = "2020-01-01T00:00:00.5Z"
  let old = { ..test_channel(), epoch: { start: None, end: Some(when), }, }
  let new = {
    ..test_channel(),
    epoch: { start: Some(when), end: None, },
    sensitivity: None,
    stages: [{ ..test_channel().stages[0], gain: 4.0, }],
  }
  let channels = [new, old]
  let all = calibrate_archive(channels, packet(0), archive_band).unwrap()
  assert_eq(all.length(), 2)
  assert_eq(all[0].times.length(), 2)
  assert_eq(all[1].times.length(), 2)
  assert_eq(all[1].times[0], "2020-01-01T00:00:00.500000000Z")
  let expected = calibrate(channels, packet(0), archive_band, from=when).unwrap()
  assert_eq(all[1].values, expected.values)
}

///|
test "archive reports overlap corruption missing metadata and isolated one-sample segments" {
  let channels = [test_channel()]
  err_has(
    calibrate_archive(channels, packet(0) + packet(0), archive_band),
    "overlap",
  )
  err_has(
    calibrate_archive(
      channels,
      packet(0) + packet(0, fraction=900000000),
      archive_band,
    ),
    "overlap",
  )
  err_has(
    calibrate_archive(channels, packet(0, sid="unknown"), archive_band),
    "epoch",
  )
  err_has(
    calibrate_archive(
      channels,
      packet(0) + packet(2, count=1, payload=b"\x01\x00"),
      archive_band,
    ),
    "two",
  )
  err_has(calibrate_archive(channels, packet(0) + b"MS", archive_band), "byte")
}

///|
test "archive respects inherited epoch expiry and reports ambiguous sample ownership" {
  let gap = {
    ..test_channel(),
    parents: [{ start: None, end: Some("2020-01-01T00:00:00.5Z"), }],
  }
  err_has(calibrate_archive([gap], packet(0), archive_band), "epoch")
  let overlapping = {
    ..test_channel(),
    epoch: { start: Some("2020-01-01T00:00:00.5Z"), end: None, },
  }
  err_has(
    calibrate_archive([test_channel(), overlapping], packet(0), archive_band),
    "overlapping",
  )
}

///|
test "archive selects a half-open window and keeps the single-trace output identical" {
  let channels = [test_channel()]
  let all = calibrate_archive(
    channels,
    packet(2) + packet(0) + packet(1),
    archive_band,
    source_id="XX.LAB.00.BHZ",
    from="2020-01-01T00:00:00.5Z",
    until="2020-01-01T00:00:01.5Z",
  ).unwrap()
  let old = calibrate(
    channels,
    packet(0) + packet(1),
    archive_band,
    from="2020-01-01T00:00:00.5Z",
    until="2020-01-01T00:00:01.5Z",
  ).unwrap()
  assert_eq(all.length(), 1)
  assert_eq(all[0].times, old.times)
  assert_eq(all[0].values, old.values)
}

///|
test "archive calibrates sample-rate handovers only with matching metadata" {
  let when = "2020-01-01T00:00:01Z"
  let a = { ..test_channel(), epoch: { start: None, end: Some(when), }, }
  let b = {
    ..test_channel(rate=8.0),
    epoch: { start: Some(when), end: None, },
  }
  let data = packet(0) + packet(1, rate=8.0)
  let result = calibrate_archive([a, b], data, archive_band).unwrap()
  assert_eq(result.length(), 2)
  assert_eq(result[0].times.length(), 4)
  assert_eq(result[1].times[1], "2020-01-01T00:00:01.125000000Z")
  err_has(calibrate_archive([test_channel()], data, archive_band), "rate")
}

///|
test "archive handles a recorder alias moving stations inside a record" {
  let recorder_id = "sensor:portable"
  let when = "2020-01-01T00:00:00.5Z"
  let a = {
    ..test_channel(id=recorder_id),
    epoch: { start: None, end: Some(when), },
  }
  let b = {
    ..test_channel(id=recorder_id),
    station: "NEXT",
    epoch: { start: Some(when), end: None, },
  }
  let data = packet(0, sid=recorder_id)
  let all = calibrate_archive([a, b], data, archive_band).unwrap()
  assert_eq(all.length(), 2)
  let next = calibrate_archive(
    [a, b],
    data,
    archive_band,
    source_id="XX.NEXT.00.BHZ",
  ).unwrap()
  assert_eq(next.length(), 1)
  assert_eq(next[0].times, all[1].times)
  assert_eq(next[0].values, all[1].values)
}

///|
test "archive joins continuous samples across a leap second and tolerates recorded clock precision" {
  let before = packet(59, year=2016, day=366, hour=23, minute=59)
  let leap = packet(60, year=2016, day=366, hour=23, minute=59, fraction=1000)
  let after = packet(0, year=2017, day=1)
  let result = calibrate_archive(
    [test_channel()],
    after + leap + before,
    archive_band,
  ).unwrap()
  assert_eq(result.length(), 1)
  assert_eq(result[0].times.length(), 12)
  assert_eq(result[0].times[4], "2016-12-31T23:59:60.000001000Z")
}

///|
test "a new response and sample rate may start between ticks of the discontinued clock" {
  let when = "2020-01-01T00:00:00.875Z"
  let a = { ..test_channel(), epoch: { start: None, end: Some(when), }, }
  let b = {
    ..test_channel(rate=8.0),
    epoch: { start: Some(when), end: None, },
  }
  let data = packet(0) + packet(0, fraction=875000000, rate=8.0)
  let result = calibrate_archive([a, b], data, archive_band).unwrap()
  assert_eq(result.length(), 2)
  assert_eq(result[0].times.length(), 4)
  assert_eq(result[1].times[0], "2020-01-01T00:00:00.875000000Z")
}

///|
test "batch rate equivalence uses the FFT frequency at the start of each group" {
  let data = packet(0, rate=4.0000001) +
    packet(1, rate=4.0) +
    packet(2, rate=4.0000002)
  let result = calibrate_archive([test_channel()], data, archive_band).unwrap()
  assert_eq(result.length(), 2)
  assert_eq(result[0].times.length(), 8)
  assert_eq(result[1].times.length(), 4)
}
