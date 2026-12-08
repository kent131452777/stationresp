///|
fn header() -> Header {
  {
    network: "IU",
    station: "ANMO",
    location: "00",
    channel: "BHZ",
    sample_rate: 20.0,
    azimuth: Some(0.0),
    dip: Some(-90.0),
  }
}

///|
test "SAC encodes physical units and retains the fractional start with B" {
  let out = encode(
    header(),
    ["2010-02-27T06:52:00.019538Z", "2010-02-27T06:52:00.069538Z"],
    [1.25e-6, -2.5e-6],
    @model.Velocity,
  ).unwrap()
  assert_eq(out.data.length(), 640)
  assert_eq(out.data.unsafe_read_uint32_le(76 * 4), 6U)
  assert_eq(out.data.unsafe_read_uint32_le(86 * 4), 7U)
  assert_eq(out.data.unsafe_read_uint32_le(75 * 4), 19U)
  assert_eq(
    Float::reinterpret_from_uint(out.data.unsafe_read_uint32_le(632)),
    1250.0F,
  )
  assert_eq(
    Float::reinterpret_from_uint(out.data.unsafe_read_uint32_le(636)),
    -2500.0F,
  )
  assert_true(out.max_time_error_seconds < 1.0e-9)
}

///|
test "SAC rejects lost fields nonfinite samples discontinuous clocks and leap seconds" {
  let times = ["2020-01-01", "2020-01-01T00:00:00.05Z"]
  assert_true(
    encode(
      { ..header(), station: "TOO-LONG-STATION", },
      times,
      [1, 2],
      @model.Velocity,
    )
    is Err(_),
  )
  assert_true(encode(header(), times, [1.0e40, 2], @model.Velocity) is Err(_))
  assert_true(encode(header(), times, [1.0e-100, 2], @model.Velocity) is Err(_))
  assert_true(
    encode(
      header(),
      [times[0], "2020-01-01T00:00:01Z"],
      [1, 2],
      @model.Velocity,
    )
    is Err(_),
  )
  assert_true(encode(header(), times, [1, 2], @model.Native) is Err(_))
  assert_true(
    encode(
      { ..header(), sample_rate: 0.5, },
      ["2016-12-31T23:59:59Z", "2017-01-01T00:00:00Z"],
      [1, 2],
      @model.Velocity,
    )
    is Err(_),
  )
}

///|
test "SAC UTC ordinal handles leap years offsets day boundaries and missing orientation" {
  let h = { ..header(), location: "", azimuth: None, dip: None, }
  let encoded = encode(
    h,
    ["2000-02-29T23:59:59.999999999Z", "2000-03-01T01:00:00.049999999+01:00"],
    [0, 1],
    @model.Acceleration,
  ).unwrap()
  let d = encoded.data
  assert_eq(d.unsafe_read_uint32_le(70 * 4), 2000U)
  assert_eq(d.unsafe_read_uint32_le(71 * 4), 60U)
  assert_eq(d.unsafe_read_uint32_le(72 * 4), 23U)
  assert_eq(d.unsafe_read_uint32_le(75 * 4), 999U)
  assert_eq(d.unsafe_read_uint32_le(86 * 4), 8U)
  assert_eq(
    Float::reinterpret_from_uint(d.unsafe_read_uint32_le(57 * 4)),
    -12345.0F,
  )
  assert_eq(
    Float::reinterpret_from_uint(d.unsafe_read_uint32_le(58 * 4)),
    -12345.0F,
  )
  assert_true(encoded.max_time_error_seconds < 1.0e-9)
  let displacement = encode(h, ["1900-03-01"], [-1], @model.Displacement).unwrap()
  assert_eq(displacement.data.unsafe_read_uint32_le(71 * 4), 60U)
  assert_eq(displacement.data.unsafe_read_uint32_le(86 * 4), 6U)
}

///|
test "SAC checks accumulated clock error and reports representable microsecond jitter" {
  let times = ["2020-01-01", "2020-01-01T00:00:00.050001Z"]
  let out = encode(header(), times, [1, 2], @model.Velocity).unwrap()
  assert_true(
    (out.max_time_error_seconds - 0.000000999254941944).abs() < 1.0e-15,
  )
  assert_true(
    encode(
      header(),
      [times[0], "2020-01-01T00:00:00.053Z"],
      [1, 2],
      @model.Velocity,
    )
    is Err(_),
  )
  assert_true(
    encode({ ..header(), dip: Some(91), }, times, [1, 2], @model.Velocity)
    is Err(_),
  )
  assert_true(
    encode({ ..header(), network: "台站", }, times, [1, 2], @model.Velocity)
    is Err(_),
  )
}

///|
test "SAC mean retains small stored samples between cancelling large values" {
  let out = encode(
    { ..header(), sample_rate: 1, },
    ["2020-01-01", "2020-01-01T00:00:01Z", "2020-01-01T00:00:02Z"],
    [1.0e11, 1.0e-9, -1.0e11],
    @model.Velocity,
  ).unwrap()
  assert_eq(
    Float::reinterpret_from_uint(out.data.unsafe_read_uint32_le(56 * 4)),
    Float::from_double(1.0 / 3.0),
  )
}
