///|
let archive_band : @station.Band = {
  low_stop: 0.0,
  low_pass: 0.25,
  high_pass: 1.75,
  high_stop: 2.0,
}

///|
let station_id = "FDSN:XX_LAB_00_B_H_Z"

///|
fn test_channel(id? : String, rate~ : Double = 4.0) -> @station.Channel {
  {
    network: "XX",
    station: "LAB",
    location: "00",
    channel: "BHZ",
    source_id: id,
    epoch: { start: None, end: None, },
    parents: [],
    sensitivity: Some({
      value: 2.0,
      frequency: 1.0,
      input_unit: "M/S",
      output_unit: "COUNTS",
    }),
    sample_rate: Some(rate),
    stages: [
      {
        number: 1,
        gain: 2.0,
        gain_frequency: 1.0,
        input_unit: "M/S",
        output_unit: "COUNTS",
        filter: GainOnly,
        decimation: None,
      },
    ],
  }
}

///|
fn packet(
  second : Int32,
  rate~ : Double = 4.0,
  sid~ : String = station_id,
  fraction~ : Int32 = 0,
  year~ : Int32 = 2020,
  day~ : Int32 = 1,
  hour~ : Int32 = 0,
  minute~ : Int32 = 0,
  encoding~ : Int32 = 1,
  count~ : Int32 = 4,
  payload~ : Bytes = b"\x01\x00\x00\x00\xff\xff\x02\x00",
) -> Bytes raise {
  @record.make_v3(
    {
      source_id: sid,
      year,
      day,
      hour,
      minute,
      second,
      nanosecond: fraction,
      rate,
      flags: 0,
      publication: 1,
      extra: b"",
    },
    encoding,
    count,
    payload,
  )
}

///|
fn[T] err_has(result : Result[T, String], fragment : String) -> Unit raise {
  match result {
    Ok(_) => fail("expected error mentioning " + fragment)
    Err(message) => assert_true(message.contains(fragment), msg=message)
  }
}

///|
test "unordered records and half-open offset timestamps produce exactly the selected calibrated samples" {
  let channels = [test_channel()]
  let first = packet(0)
  let second = packet(1, rate=-0.25)
  let out = calibrate(
    channels,
    second + first,
    archive_band,
    source_id="XX.LAB.00.BHZ",
    from="2020-01-01T01:00:00.500+01:00",
    until="2020-01-01T00:00:01.5Z",
  ).unwrap()
  let expected = [
    "2020-01-01T00:00:00.500000000Z", "2020-01-01T00:00:00.750000000Z", "2020-01-01T00:00:01.000000000Z",
    "2020-01-01T00:00:01.250000000Z",
  ]
  assert_eq(out.source_id, station_id)
  assert_eq(out.times, expected)
  assert_true(
    out.values ==
    @station.calibrate_trace(
      channels,
      station_id,
      expected,
      [-1.0, 2.0, 1.0, 0.0],
      archive_band,
    ).unwrap(),
  )
}

///|
test "only sources with samples inside the time window take part in selection" {
  let other = "FDSN:XX_OTHER_00_B_H_Z"
  let mixed = packet(1, sid=other) + packet(0)
  let result = calibrate([test_channel()], mixed, archive_band)
  err_has(result, station_id)
  err_has(result, other)
  let one = calibrate(
    [test_channel()],
    mixed,
    archive_band,
    until="2020-01-01T00:00:01Z",
  ).unwrap()
  assert_eq(one.source_id, station_id)
  assert_eq(one.times.length(), 4)
}

///|
test "an extended source ID is selected exactly and a shared dotted alias remains ambiguous" {
  let a = "FDSN:XX_LAB_00_B_HZ_Z"
  let b = "FDSN:XX_LAB_00_BH_Z_Z"
  let archive = packet(0, sid=a) + packet(0, sid=b)
  let channels = [test_channel(id=a), test_channel(id=b)]
  err_has(
    calibrate(channels, archive, archive_band, source_id="XX.LAB.00.BHZ"),
    a,
  )
  let one = calibrate(channels, archive, archive_band, source_id=b).unwrap()
  assert_eq(one.source_id, b)
}

///|
test "labels cross the 2016 leap second within a record" {
  let r = packet(59, year=2016, day=366, hour=23, minute=59, rate=1.0)
  let band : @station.Band = {
    low_stop: 0,
    low_pass: 0.1,
    high_pass: 0.4,
    high_stop: 0.5,
  }
  let out = calibrate([test_channel(rate=1.0)], r, band).unwrap()
  assert_eq(out.times, [
    "2016-12-31T23:59:59.000000000Z", "2016-12-31T23:59:60.000000000Z", "2017-01-01T00:00:00.000000000Z",
    "2017-01-01T00:00:01.000000000Z",
  ])
}

///|
test "gaps and duplicates cannot silently change the input to the inverse FFT" {
  let r = packet(0)
  err_has(calibrate([test_channel()], r + packet(2), archive_band), "gap")
  err_has(calibrate([test_channel()], r + r, archive_band), "duplicate")
}

///|
test "even single-sample records retain their declared rate for comparison to StationXML" {
  let a = packet(0, count=1, payload=b"\x01\x00")
  let b = packet(0, fraction=250000000, rate=8.0, count=1, payload=b"\x02\x00")
  err_has(calibrate([test_channel()], a + b, archive_band), "rate")
}

///|
test "corrupt and truncated archive records identify their byte position" {
  let r = packet(0)
  let m = r.to_array()
  m[r.length() - 1] = m[r.length() - 1] ^ b'\x01'
  let broken = r + Bytes::from_array(m)
  let check = calibrate([test_channel()], broken, archive_band)
  err_has(check, "CRC")
  err_has(check, "byte " + r.length().to_string())
  err_has(
    calibrate([test_channel()], r + r[:6].to_owned(), archive_band),
    "byte " + r.length().to_string(),
  )
}

///|
test "metadata records, an empty archive, unselected windows and a single sample have distinct diagnostics" {
  let r = packet(0)
  let meta = packet(0, rate=0.0, encoding=0, count=0, payload=b"")
  assert_eq(
    calibrate([test_channel()], meta + r, archive_band).unwrap().times.length(),
    4,
  )
  err_has(calibrate([test_channel()], b"", archive_band), "empty")
  err_has(calibrate([test_channel()], meta, archive_band), "waveform")
  err_has(
    calibrate([test_channel()], r, archive_band, from="2020-01-02"),
    "sample",
  )
  err_has(
    calibrate(
      [test_channel()],
      r,
      archive_band,
      until="2020-01-01T00:00:00.25Z",
    ),
    "two",
  )
  err_has(
    calibrate(
      [test_channel()],
      r,
      archive_band,
      from="2020-01-02",
      until="2019-01-01",
    ),
    "window",
  )
}
