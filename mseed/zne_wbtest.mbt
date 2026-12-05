///|
fn zne_axis(
  code : String,
  azimuth : Double?,
  dip : Double?,
  gain : Double,
  unit~ : String = "M/S",
) -> @station.OrientedChannel {
  let c = test_channel()
  {
    channel: {
      ..c,
      channel: code,
      stages: [{ ..c.stages[0], gain, input_unit: unit, }],
      sensitivity: Some({
        ..c.sensitivity.unwrap(),
        value: gain,
        input_unit: unit,
      }),
    },
    azimuth,
    dip,
  }
}

///|
fn zne_axes() -> Array[@station.OrientedChannel] {
  [
    zne_axis("BH1", Some(36.86989764584402), Some(0), 5),
    zne_axis("BH2", Some(126.86989764584402), Some(0), 0.1, unit="CM/S"),
    zne_axis("BHZ", None, Some(90), 2),
  ]
}

///|
let zne_ids : Array[String] = [
  "FDSN:XX_LAB_00_B_H_1", "FDSN:XX_LAB_00_B_H_2", station_id,
]

///|
fn zne_record(
  sid : String,
  second : Int32,
  fraction : Int32,
  values : Array[Int32],
  rate~ : Double = 4,
) -> Bytes raise {
  let payload : Array[Byte] = []
  for v in values {
    payload.push(v.to_byte())
    payload.push((v >> 8).to_byte())
  }
  packet(
    second,
    sid~,
    fraction~,
    rate~,
    count=values.length(),
    payload=Bytes::from_array(payload),
  )
}

///|
fn zne_approx(actual : Array[Double], expected : Array[Double]) -> Unit raise {
  assert_eq(actual.length(), expected.length())
  for i, x in actual {
    assert_true(
      (x - expected[i]).abs() < 1.0e-12,
      msg="sample \{i}: \{x}, expected \{expected[i]}",
    )
  }
}

///|
test "staggered, oblique sensors calibrate their shared samples in SI before rotation" {
  // Horizontal direction cosines (.8,.6) and (-.6,.8), a downward
  // vertical, and three gains. The two extreme clocks differ by 4 us,
  // each exactly 2 us from the BH1 reference. Overhangs carry large counts.
  let a = zne_record(zne_ids[0], 0, 250001000, [3000, -9, 8, 9, -8, 3000])
  let b = zne_record(zne_ids[1], 0, 500003000, [-24, -12, 24, 12, -3000])
  let z = zne_record(station_id, 0, 249999000, [-1000, -2, 0, 2, 0])
  let data = b + z + a
  let axes = zne_axes()
  let selectors = [station_id, "XX.LAB.00.BH1", zne_ids[1]]
  let out = successful(
    calibrate_zne(axes, data, selectors, archive_band, taper_fraction=0.34),
  )
  assert_eq(out.times, [
    "2020-01-01T00:00:00.500001000Z", "2020-01-01T00:00:00.750001000Z", "2020-01-01T00:00:01.000001000Z",
    "2020-01-01T00:00:01.250001000Z",
  ])
  // These four-point motions have zero mean. After tapering endpoints to
  // zero, the eight-point inverse removes DC and Nyquist from each series.
  zne_approx(out.up, [0.25, 0, -0.75, 0])
  zne_approx(out.north, [0, 1.5, 0, -0.5])
  zne_approx(out.east, [-0.75, 0, 2.25, 0])
  let permuted = successful(
    calibrate_zne(axes, a + b + z, zne_ids, archive_band, taper_fraction=0.34),
  )
  assert_eq(permuted.times, out.times)
  assert_eq(permuted.up, out.up)
  assert_eq(permuted.north, out.north)
  assert_eq(permuted.east, out.east)
  let bounded = successful(
    calibrate_zne(
      axes,
      data,
      selectors,
      archive_band,
      from="2020-01-01T00:00:00.500001Z",
      until="2020-01-01T00:00:01.250001Z",
    ),
  )
  assert_eq(bounded.times, [
    "2020-01-01T00:00:00.750001000Z", "2020-01-01T00:00:01.000001000Z",
  ])
}

///|
test "three distinct channels at the same station and location need complete orientations" {
  let axes = zne_axes()
  let raw = packet(0, sid=zne_ids[0]) + packet(0, sid=zne_ids[1]) + packet(0)
  err_has(
    calibrate_zne(axes, raw, [zne_ids[0], station_id], archive_band),
    "three",
  )
  err_has(
    calibrate_zne(
      axes,
      raw,
      [zne_ids[0], "XX.LAB.00.BH1", station_id],
      archive_band,
    ),
    "distinct",
  )
  let missing = { ..axes[0], azimuth: None, }
  err_has(
    calibrate_zne([missing, axes[1], axes[2]], raw, zne_ids, archive_band),
    "azimuth",
  )
  let nodip = { ..axes[2], dip: None, }
  err_has(
    calibrate_zne([axes[0], axes[1], nodip], raw, zne_ids, archive_band),
    "dip",
  )
  let other = {
    ..axes[2],
    channel: { ..axes[2].channel, location: "01", source_id: Some(station_id), },
  }
  err_has(
    calibrate_zne([axes[0], axes[1], other], raw, zne_ids, archive_band),
    "location",
  )
  let duplicate_epoch = { ..axes[1], azimuth: Some(12), }
  err_has(
    calibrate_zne(axes + [duplicate_epoch], raw, zne_ids, archive_band),
    "epoch",
  )
  err_has(
    calibrate_zne(axes, raw, zne_ids, archive_band, motion=Native),
    "motion",
  )
  err_has(
    calibrate_zne(axes, raw, zne_ids, archive_band, recorded_unit="volts"),
    "unit",
  )
  err_has(
    calibrate_zne(
      axes,
      raw,
      zne_ids,
      archive_band,
      from="2020-11-02",
      until="2020-01-01",
    ),
    "window",
  )
}

///|
test "sample rates, interior gaps and offsets at a later record are checked across channels" {
  let axes = zne_axes()
  let a = packet(0, sid=zne_ids[0]) + packet(1, sid=zne_ids[0])
  let b = packet(0, sid=zne_ids[1]) + packet(1, sid=zne_ids[1])
  let z = packet(0) + packet(1)
  let fast = {
    ..axes[2],
    channel: { ..axes[2].channel, sample_rate: Some(8), },
  }
  err_has(
    calibrate_zne(
      [axes[0], axes[1], fast],
      a + b + packet(0, rate=8),
      zne_ids,
      archive_band,
    ),
    "rate",
  )
  let gap = zne_record(station_id, 0, 0, [1, 2, 3]) + packet(1)
  err_has(calibrate_zne(axes, a + b + gap, zne_ids, archive_band), "gap")
  let slipped = packet(0, sid=zne_ids[1]) +
    packet(1, sid=zne_ids[1], fraction=2001)
  err_has(calibrate_zne(axes, a + slipped + z, zne_ids, archive_band), "clock")
  let empty = calibrate_zne(axes, a + b + packet(2), zne_ids, archive_band)
  err_has(empty, "overlap")
}

///|
test "the shared endpoint belongs to the opening orientation and exterior records are skipped" {
  let axes = zne_axes()
  let seam = "2020-01-01T00:00:02Z"
  let before : @station.OrientedChannel = {
    azimuth: None,
    dip: None,
    channel: { ..axes[2].channel, epoch: { start: None, end: Some(seam), }, },
  }
  let after = {
    ..axes[2],
    channel: { ..axes[2].channel, epoch: { start: Some(seam), end: None, }, },
  }
  let raw = packet(0, encoding=19, rate=8) +
    packet(2) +
    packet(2, sid=zne_ids[0]) +
    packet(2, sid=zne_ids[1])
  let out = successful(
    calibrate_zne([before, after, axes[0], axes[1]], raw, zne_ids, archive_band),
  )
  assert_eq(out.times.length(), 4)
  assert_eq(out.times[0], "2020-01-01T00:00:02.000000000Z")
}

///|
test "mixed binary32 and binary64 clocks allow rounding but reject accumulated drift" {
  let hz = 40.0 / 3.0
  let axes = zne_axes().map(a => {
    ..a,
    channel: { ..a.channel, sample_rate: Some(hz), },
  })
  let values = Array::makei(1200, i => i % 97 - 48)
  let a = zne_record(zne_ids[0], 0, 0, values, rate=hz)
  let b = zne_record(zne_ids[1], 0, 0, values, rate=hz)
  let z = legacy_trace(1200, fractional=true)
  let raw = a + b + z
  let short = successful(
    calibrate_zne(
      axes,
      raw,
      zne_ids,
      archive_band,
      until="2020-01-01T00:00:01Z",
    ),
  )
  assert_eq(short.times.length(), 14)
  assert_eq(short.times[13], "2020-01-01T00:00:00.975000000Z")
  err_has(calibrate_zne(axes, raw, zne_ids, archive_band), "clock")
}

///|
test "two distinct double frequencies cannot both hide behind a coarse reference rate" {
  let hz = 4.0
  let axes = zne_axes()
  let a = packet(0, sid=zne_ids[0], rate=hz)
  let b = packet(0, sid=zne_ids[1], rate=hz + 0.0000001)
  let z = packet(0, rate=hz - 0.0000001)
  let band = { ..archive_band, high_stop: 1.9, }
  err_has(calibrate_zne(axes, a + b + z, zne_ids, band), "rate")
}

///|
test "float32 rounding of a high rate retains both opposite, valid clock offsets" {
  let hz = 50000000.0 / 3.0
  let rounded = Float::from_double(hz).to_double()
  let axes = zne_axes().map(a => {
    ..a,
    channel: { ..a.channel, sample_rate: Some(hz), },
  })
  let a = packet(0, sid=zne_ids[0], rate=hz, fraction=1000)
  let b = packet(0, sid=zne_ids[1], rate=hz, fraction=997)
  let z = packet(0, rate=rounded, fraction=1003)
  let band : @station.Band = {
    low_stop: 0,
    low_pass: 1,
    high_pass: 1000000,
    high_stop: 8000000,
  }
  let out = successful(calibrate_zne(axes, a + b + z, zne_ids, band))
  assert_eq(out.times.length(), 4)
  assert_eq(out.times[0], "2020-01-01T00:00:00.000001000Z")
}

///|
test "high-rate components cap the two-microsecond tolerance at five percent of a sample" {
  let rate = 1000000.0
  let axes = zne_axes().map(a => {
    ..a,
    channel: { ..a.channel, sample_rate: Some(rate), },
  })
  let a = packet(0, sid=zne_ids[0], rate~)
  let b = packet(0, sid=zne_ids[1], rate~)
  let band : @station.Band = {
    low_stop: 0,
    low_pass: 1,
    high_pass: 200000,
    high_stop: 500000,
  }
  let z = packet(0, rate~, fraction=50)
  assert_eq(
    successful(calibrate_zne(axes, a + b + z, zne_ids, band)).times.length(),
    4,
  )
  err_has(
    calibrate_zne(axes, a + b + packet(0, rate~, fraction=51), zne_ids, band),
    "clock",
  )
}

///|
test "a recorder alias and its ambiguous old orientation outside common coverage do not change the trace" {
  let axes = zne_axes()
  let uri = "urn:example:lab:clock-1"
  let seam = "2020-01-01T00:00:01Z"
  let current = {
    ..axes[0],
    channel: {
      ..axes[0].channel,
      source_id: Some(uri),
      epoch: { start: Some(seam), end: None, },
    },
  }
  let former = {
    ..current,
    channel: { ..current.channel, epoch: { start: None, end: Some(seam), }, },
  }
  let conflict = { ..former, azimuth: Some(27), }
  let rest = packet(2, sid=zne_ids[1]) + packet(2) + packet(2, sid=uri)
  let entries = [former, conflict, axes[1], axes[2], current]
  let names = ["XX.LAB.00.BH1", zne_ids[1], station_id]
  let out = successful(
    calibrate_zne(entries, rest + packet(0, sid=uri), names, archive_band),
  )
  assert_eq(out.times[0], "2020-01-01T00:00:02.000000000Z")
  let direct = successful(
    calibrate_zne(entries, rest, [station_id, uri, zne_ids[1]], archive_band),
  )
  assert_eq(direct.times, out.times)
  assert_eq(direct.north, out.north)
}
