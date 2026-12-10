///|
test "event context retains the original nonintegral sample phase at both boundaries" {
  let data = packet(
    0,
    rate=3,
    count=18,
    payload=Bytes::from_array([
      1, 0, 2, 0, 3, 0, 4, 0, 5, 0, 6, 0, 7, 0, 8, 0, 9, 0, 10, 0, 11, 0, 12, 0,
      13, 0, 14, 0, 15, 0, 16, 0, 17, 0, 18, 0,
    ]),
  )
  let channels = [test_channel(rate=3)]
  let band : @station.Band = {
    low_stop: 0.0,
    low_pass: 0.25,
    high_pass: 1.0,
    high_stop: 1.5,
  }
  for
    (from, until, lo, hi, first, end) in [
      (
        "2020-01-01T00:00:01Z", "2020-01-01T00:00:02.666666667Z", "2020-01-01T00:00:00Z",
        "2020-01-01T00:00:03.666666667Z", 3, 8,
      ),
      (
        "2020-01-01T00:00:01.333333334Z", "2020-01-01T00:00:03Z", "2020-01-01T00:00:00.333333334Z",
        "2020-01-01T00:00:04Z", 3, 7,
      ),
    ] {
    let manual = calibrate(channels, data, band, from=lo, until=hi).unwrap()
    let actual = calibrate(
      channels,
      data,
      band,
      from~,
      until~,
      context_seconds=1,
    ).unwrap()
    assert_eq(actual.times, manual.times[first:end].to_owned())
    assert_eq(actual.values, manual.values[first:end].to_owned())
  }
}

///|
test "event context rounds half nanoseconds without moving the lower neighbor upward" {
  let from = Some("2020-01-01T00:00:01Z")
  let until = Some("2020-01-01T00:00:02Z")
  let rejected = try {
    ignore(EventWindow::new(from, until, 4.999999999999999e-10))
    false
  } catch {
    Invalid(_) => true
  }
  assert_true(rejected)
  let half = EventWindow::new(from, until, 5.0e-10)
  assert_eq(half.from.unwrap().to_utc(), "2020-01-01T00:00:00.999999999Z")
  assert_eq(half.until.unwrap().to_utc(), "2020-01-01T00:00:02.000000001Z")
}

///|
test "event context calibrates the expanded record then returns the requested UTC samples" {
  let data = packet(2, fraction=123456) +
    packet(0, fraction=123456) +
    packet(1, fraction=123456)
  let channels = [test_channel()]
  let full = calibrate(channels, data, archive_band, taper_fraction=0.2).unwrap()
  let selected = calibrate(
    channels,
    data,
    archive_band,
    from="2020-01-01T01:00:01+01:00",
    until="2020-01-01T00:00:02Z",
    context_seconds=1,
    taper_fraction=0.2,
  ).unwrap()
  assert_eq(selected.times, full.times[4:8].to_owned())
  assert_eq(selected.values, full.values[4:8].to_owned())
  let narrow = calibrate(
    channels,
    data,
    archive_band,
    from="2020-01-01T00:00:01Z",
    until="2020-01-01T00:00:02Z",
    taper_fraction=0.2,
  ).unwrap()
  assert_true(selected.values != narrow.values)
  assert_eq(
    calibrate(
      channels,
      data,
      archive_band,
      context_seconds=0,
      taper_fraction=0.2,
    ).unwrap().values,
    full.values,
  )
}

///|
test "event context reports missing real coverage and discontinuities before returning samples" {
  let c = test_channel()
  let from = "2020-01-01T00:00:01Z"
  let until = "2020-01-01T00:00:02Z"
  for data in [packet(1) + packet(2), packet(0) + packet(1)] {
    err_has(
      calibrate([c], data, archive_band, from~, until~, context_seconds=1),
      "context",
    )
  }
  err_has(
    calibrate(
      [c],
      packet(0) + packet(1) + packet(3),
      archive_band,
      from~,
      until~,
      context_seconds=2,
    ),
    "gap",
  )
  let ended = {
    ..c,
    epoch: { start: None, end: Some("2020-01-01T00:00:02Z"), },
  }
  let all = packet(0) + packet(1) + packet(2)
  assert_true(calibrate([ended], all, archive_band, from~, until~) is Ok(_))
  assert_true(
    calibrate([ended], all, archive_band, from~, until~, context_seconds=1)
    is Err(_),
  )
}

///|
test "event context validates its duration and both ordered UTC bounds" {
  let c = [test_channel()]
  let data = packet(0) + packet(1) + packet(2)
  let from = "2020-01-01T00:00:01Z"
  let until = "2020-01-01T00:00:02Z"
  for context in [-1.0, 1.0e300, 1.0e-12] {
    assert_true(
      calibrate(c, data, archive_band, from~, until~, context_seconds=context)
      is Err(_),
    )
  }
  assert_true(
    calibrate(c, data, archive_band, from~, context_seconds=1) is Err(_),
  )
  assert_true(
    calibrate(c, data, archive_band, until~, context_seconds=1) is Err(_),
  )
  assert_true(
    calibrate(c, data, archive_band, from~, until=from, context_seconds=1)
    is Err(_),
  )
  assert_true(
    calibrate(
      c,
      data,
      archive_band,
      from="0001-01-01",
      until="0001-01-02",
      context_seconds=1,
    )
    is Err(_),
  )
  assert_true(
    calibrate(
      c,
      data,
      archive_band,
      from="9999-12-31",
      until="9999-12-31T23:59:59Z",
      context_seconds=2,
    )
    is Err(_),
  )
}

///|
test "event context permits a single output sample after a valid full calibration and SAC export" {
  let c = test_channel()
  let data = packet(0) + packet(1) + packet(2)
  let from = "2020-01-01T00:00:01.1Z"
  let until = "2020-01-01T00:00:01.3Z"
  let full = calibrate(
    [c],
    data,
    archive_band,
    from="2020-01-01T00:00:00.1Z",
    until="2020-01-01T00:00:02.3Z",
  ).unwrap()
  let out = calibrate([c], data, archive_band, from~, until~, context_seconds=1).unwrap()
  assert_eq(out.times, ["2020-01-01T00:00:01.250000000Z"])
  assert_eq(out.values, [full.values[4]])
  let oriented : Array[@station.OrientedChannel] = [
    { channel: c, azimuth: Some(0), dip: Some(-90), },
  ]
  let files = calibrate_sac(
    oriented,
    data,
    archive_band,
    from~,
    until~,
    context_seconds=1,
  ).unwrap()
  assert_eq(files[0].first_time, out.times[0])
  assert_eq(files[0].sample_count, 1)
  assert_eq(
    Float::reinterpret_from_uint(files[0].data.unsafe_read_uint32_le(632)),
    Float::from_double(out.values[0] * 1.0e9),
  )
  err_has(
    calibrate_sac(
      oriented,
      data,
      archive_band,
      from~,
      until~,
      context_seconds=1,
      split=true,
    ),
    "context",
  )
  assert_true(
    calibrate(
      [c],
      data,
      archive_band,
      from="2020-01-01T00:00:01.1Z",
      until="2020-01-01T00:00:01.2Z",
      context_seconds=1,
    )
    is Err(_),
  )
}

///|
test "three axes use the expanded common window and crop all components on the reference clock" {
  let blocks = zne_ids.mapi((axis, id) => {
    let fraction = 123456 + axis * 1000
    packet(0, sid=id, fraction~) +
    packet(1, sid=id, fraction~) +
    packet(2, sid=id, fraction~)
  })
  let data = blocks[2] + blocks[0] + blocks[1]
  let from = "2020-01-01T00:00:01Z"
  let until = "2020-01-01T00:00:02Z"
  let full = calibrate_zne(zne_axes(), data, zne_ids, archive_band).unwrap()
  let out = calibrate_zne(
    zne_axes(),
    data,
    zne_ids,
    archive_band,
    from~,
    until~,
    context_seconds=1,
  ).unwrap()
  assert_eq(out.times, full.times[4:8].to_owned())
  assert_eq(out.up, full.up[4:8].to_owned())
  assert_eq(out.north, full.north[4:8].to_owned())
  assert_eq(out.east, full.east[4:8].to_owned())
  let files = calibrate_zne_sac(
    zne_axes(),
    data,
    zne_ids,
    archive_band,
    from~,
    until~,
    context_seconds=1,
  ).unwrap()
  for i, values in [out.up, out.north, out.east] {
    assert_eq(files[i].sample_count, 4)
    assert_eq(files[i].first_time, out.times[0])
    for j, value in values {
      assert_eq(
        Float::reinterpret_from_uint(
          files[i].data.unsafe_read_uint32_le(632 + 4 * j),
        ),
        Float::from_double(value * 1.0e9),
      )
    }
  }
  let short = blocks[0] +
    blocks[1] +
    packet(1, sid=zne_ids[2], fraction=125456) +
    packet(2, sid=zne_ids[2], fraction=125456)
  err_has(
    calibrate_zne(
      zne_axes(),
      short,
      zne_ids,
      archive_band,
      from~,
      until~,
      context_seconds=1,
    ),
    "context",
  )
}

///|
test "event context uses elapsed UTC across an inserted leap second" {
  let data = packet(60, year=2016, day=366, hour=23, minute=59) +
    packet(0, year=2017) +
    packet(1, year=2017)
  let c = [test_channel()]
  let full = calibrate(c, data, archive_band).unwrap()
  let out = calibrate(
    c,
    data,
    archive_band,
    from="2017-01-01",
    until="2017-01-01T00:00:01Z",
    context_seconds=1,
  ).unwrap()
  assert_eq(out.times, full.times[4:8].to_owned())
  assert_eq(out.values, full.values[4:8].to_owned())
}
