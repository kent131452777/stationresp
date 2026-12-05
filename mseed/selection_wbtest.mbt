///|
test "a fractional float waveform uses every stored IEEE sample for calibration" {
  let raw = packet(
    0,
    encoding=4,
    payload=b"\x00\x00\x80\x3e\x00\x00\xc0\xbf\x00\x00\x30\x40\x00\x00\x00\xbf",
  )
  let channels = [test_channel()]
  let actual = calibrate(channels, raw, archive_band).unwrap()
  let expected = @station.calibrate_trace(
    channels,
    station_id,
    actual.times,
    [0.25, -1.5, 2.75, -0.5],
    archive_band,
  ).unwrap()
  assert_true(actual.values == expected)
  let wide = packet(
    0,
    encoding=5,
    payload=b"\x00\x00\x00\x00\x00\x00\xd0\x3f\x00\x00\x00\x00\x00\x00\xf8\xbf\x00\x00\x00\x00\x00\x00\x06\x40\x00\x00\x00\x00\x00\x00\xe0\xbf",
  )
  let actual64 = calibrate(channels, wide, archive_band).unwrap()
  assert_true(actual64.values == expected)
}

///|
test "records outside a chosen channel or time range do not require a supported waveform decoder" {
  let unsupported = packet(1, encoding=19)
  let valid = packet(0)
  let mixed = valid + unsupported
  err_has(calibrate([test_channel()], mixed, archive_band), "encoding 19")
  let out = calibrate(
    [test_channel()],
    mixed,
    archive_band,
    until="2020-01-01T00:00:01Z",
  )
  assert_true(out is Ok(t) && t.times.length() == 4)
  let other = packet(0, sid="FDSN:XX_NOISE_00_B_H_Z", encoding=19)
  assert_true(
    calibrate(
      [test_channel()],
      other + valid,
      archive_band,
      source_id=station_id,
    )
    is Ok(_),
  )
}

///|
test "a window on either side of a genuine response change can be calibrated independently" {
  let c = test_channel()
  let handover = "2020-01-01T00:00:01Z"
  let old = { ..c, epoch: { start: None, end: Some(handover), }, }
  let new = {
    ..c,
    epoch: { start: Some(handover), end: None, },
    stages: [{ ..c.stages[0], gain: 4.0, }],
  }
  let r = packet(0) + packet(1)
  err_has(calibrate([old, new], r, archive_band), "response change")
  let before = calibrate([old, new], r, archive_band, until=handover).unwrap()
  let after = calibrate([old, new], r, archive_band, from=handover).unwrap()
  let faster = { ..new, sample_rate: Some(8.0), }
  let rates = packet(0) + packet(1, rate=8.0)
  err_has(calibrate([old, faster], rates, archive_band), "response change")
  assert_eq(before.times.length(), 4)
  assert_eq(after.times.length(), 4)
  assert_true(before.values == after.values.map(x => x * 2))
}

///|
test "a declared rate with binary32 rounding can agree with StationXML" {
  let encoded : Float = 100.1
  let source_rate = encoded.to_double()
  let data = packet(0, rate=source_rate)
  let band : @station.Band = {
    low_stop: 0,
    low_pass: 10,
    high_pass: 30,
    high_stop: 45,
  }
  assert_true(calibrate([test_channel(rate=100.1)], data, band) is Ok(_))
}

///|
test "analog waveform samples require the output unit supplied by their recorder" {
  let digital = test_channel()
  let sensitivity = digital.sensitivity.unwrap()
  let analog = {
    ..digital,
    stages: [{ ..digital.stages[0], output_unit: "V", }],
    sensitivity: Some({ ..sensitivity, output_unit: "V", }),
  }
  let raw = packet(0)
  err_has(calibrate([analog], raw, archive_band), "unit")
  let volts = successful(
    calibrate([analog], raw, archive_band, recorded_unit="V"),
  )
  let expected = successful(calibrate([digital], raw, archive_band))
  assert_true(volts.values == expected.values)
}

///|
test "a dotted selector follows the active station when a recorder source ID is reassigned" {
  let change = "2005-01-01T00:00:00Z"
  let current = "urn:example:adc:202"
  for moved in ["urn:example:adc:101", station_id] {
    let previous = {
      ..test_channel(id=moved),
      epoch: { start: None, end: Some(change), },
    }
    let next = {
      ..test_channel(id=moved),
      station: "NEXT",
      parents: [{ start: Some(change), end: None, }],
    }
    let replacement = {
      ..test_channel(id=current),
      epoch: { start: Some(change), end: None, },
    }
    let channels = [previous, next, replacement]
    let outside = packet(0, year=2010, sid=moved)
    let now = packet(0, year=2010, sid=current)
    let selected = successful(
      calibrate(
        channels,
        outside + now,
        archive_band,
        source_id="XX.LAB.00.BHZ",
      ),
    )
    assert_eq(selected.source_id, current)
    err_has(
      calibrate(channels, outside, archive_band, source_id="XX.LAB.00.BHZ"),
      "no matching",
    )
    let former = packet(0, year=2004, sid=moved)
    let older = successful(
      calibrate(channels, former, archive_band, source_id="XX.LAB.00.BHZ"),
    )
    assert_eq(older.source_id, moved)
  }
}

///|
test "a handover sample belongs to the newly opened station and a straddling record needs a window" {
  let change = "2020-01-01T00:00:00.5Z"
  let id = "urn:example:adc:101"
  let previous = {
    ..test_channel(id~),
    epoch: { start: None, end: Some(change), },
  }
  let next = {
    ..test_channel(id~),
    station: "NEXT",
    epoch: { start: Some(change), end: None, },
  }
  let raw = packet(0, sid=id)
  let channels = [previous, next]
  err_has(
    calibrate(channels, raw, archive_band, source_id="XX.LAB.00.BHZ"),
    "response change",
  )
  err_has(
    calibrate(
      channels,
      raw,
      archive_band,
      source_id="XX.LAB.00.BHZ",
      from=change,
    ),
    "no matching",
  )
  let selected = successful(
    calibrate(
      channels,
      raw,
      archive_band,
      source_id="XX.NEXT.00.BHZ",
      from=change,
    ),
  )
  assert_eq(selected.times.length(), 2)
}
