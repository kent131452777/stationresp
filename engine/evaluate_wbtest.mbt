///|
fn stage(
  filter : @model.Filter,
  gain~ : Double = 1.0,
  gain_frequency~ : Double = 1.0,
  unit~ : String = "M/S",
  output~ : String = "COUNTS",
  number~ : Int32 = 1,
  decimation~ : @model.Decimation? = None,
) -> @model.Stage {
  {
    number,
    gain,
    gain_frequency,
    input_unit: unit,
    output_unit: output,
    filter,
    decimation,
  }
}

///|
fn channel(
  stages : Array[@model.Stage],
  sensitivity~ : @model.Sensitivity? = None,
  sample_rate? : Double,
) -> @model.Channel {
  {
    network: "XX",
    source_id: None,
    station: "TEST",
    location: "",
    channel: "BHZ",
    epoch: { start: None, end: None, },
    parents: [],
    sample_rate,
    stages,
    sensitivity,
  }
}

///|
fn run_response(
  channel : @model.Channel,
  frequencies : Array[Double],
  motion~ : @model.Motion = @model.Native,
) -> Array[@model.Value] raise {
  match evaluate(channel, frequencies, motion~) {
    Ok(values) => values
    Err(message) => fail(message)
  }
}

///|
fn check_value(
  value : @model.Value,
  frequency : Double,
  re : Double,
  im : Double,
) -> Unit raise {
  assert_true(value.frequency == frequency, msg="frequency changed")
  let tolerance = 1.0e-12 * (1.0 + @math.hypot(re, im))
  assert_true(
    @math.hypot(value.re - re, value.im - im) <= tolerance,
    msg="at \{frequency} Hz, got (\{value.re}, \{value.im}), expected (\{re}, \{im})",
  )
}

///|
fn expect_error(
  channel : @model.Channel,
  frequencies : Array[Double],
  fragment : String,
  motion~ : @model.Motion = @model.Native,
) -> Unit raise {
  match evaluate(channel, frequencies, motion~) {
    Ok(_) => fail("expected an error containing '\{fragment}'")
    Err(message) => assert_true(message.contains(fragment), msg=message)
  }
}

///|
test "Laplace hertz and radians agree for an RC high pass with the same corner" {
  for
    (domain, pole) in [
      (@model.LaplaceHertz, -1.0),
      (@model.LaplaceRadians, -6.283185307179586),
    ] {
    let filter = @model.PolesZeros(domain, 2.0, 1.0, [{ re: 0, im: 0, }], [
      { re: pole, im: 0, },
    ])
    let ch = channel([
      stage(filter, gain=3.0),
      stage(@model.GainOnly, gain=2.0, number=2, unit="COUNTS"),
    ])
    let values = run_response(ch, [1.0, 0.0, 1.0, 2.0])
    check_value(values[0], 1.0, 6.0, 6.0)
    check_value(values[1], 0.0, 0.0, 0.0)
    check_value(values[2], 1.0, 6.0, 6.0)
    check_value(values[3], 2.0, 9.6, 4.8)
  }
}

///|
test "different gain and normalization frequencies use the gain-frequency magnitude" {
  let filter = @model.PolesZeros(@model.LaplaceHertz, 123.0, 2.0, [], [
    { re: -1, im: 0, },
  ])
  let overall : @model.Sensitivity = {
    value: 999,
    frequency: 2,
    input_unit: "M/S",
    output_unit: "COUNTS",
  }
  let ch = channel([stage(filter, gain=-2.0)], sensitivity=Some(overall))
  let values = run_response(ch, [0.0, 1.0])
  check_value(values[0], 0.0, -2.8284271247461903, 0.0)
  check_value(values[1], 1.0, -1.4142135623730951, 1.4142135623730951)
}

///|
test "poles and zeros at the evaluation point cancel according to multiplicity" {
  let origin : @model.Cpx = { re: 0.0, im: 0.0, }
  let balanced = @model.PolesZeros(@model.LaplaceHertz, 3.0, 1.0, [origin], [
    origin,
  ])
  check_value(run_response(channel([stage(balanced)]), [0.0])[0], 0.0, 3.0, 0.0)
  let singular = @model.PolesZeros(@model.LaplaceHertz, 1.0, 1.0, [origin], [
    origin, origin,
  ])
  expect_error(channel([stage(singular, number=7)]), [0.0], "stage 7")
}

///|
test "rejects invalid sample frequencies, unsupported stages and missing transfer data" {
  let ch = channel([stage(@model.GainOnly)])
  expect_error(ch, [-1.0], "frequency")
  expect_error(ch, [0.0 / 0.0], "frequency")
  expect_error(
    channel([stage(@model.Unsupported("Polynomial"))]),
    [1.0],
    "Polynomial",
  )
  expect_error(channel([]), [1.0], "stages")
  expect_error(channel([stage(@model.GainOnly, gain=0.0)]), [1.0], "gain")
}

///|
test "checks stage numbering, finite roots and the gain reference" {
  let flat = stage(@model.GainOnly)
  expect_error(channel([flat, flat]), [1], "stage 1")
  let nan_root = @model.PolesZeros(
    @model.LaplaceHertz,
    1.0,
    1.0,
    [{ re: 0.0 / 0.0, im: 0, }],
    [],
  )
  expect_error(channel([stage(nan_root)]), [], "root")
  let high_pass = @model.PolesZeros(
    @model.LaplaceHertz,
    1.0,
    1.0,
    [{ re: 0, im: 0, }],
    [],
  )
  let overall : @model.Sensitivity = {
    value: 2,
    frequency: 1,
    input_unit: "M/S",
    output_unit: "COUNTS",
  }
  expect_error(
    channel([stage(high_pass, gain_frequency=0)], sensitivity=Some(overall)),
    [1],
    "gain frequency",
  )
}

///|
test "pole-zero normalization preserves representable values across a wide dynamic range" {
  for
    (root, a0, expected) in [
      (-1.0e-200, 1.0e300, 1.0e-100),
      (-1.0e200, 1.0e-300, 1.0e100),
    ] {
    let z : @model.Cpx = { re: root, im: 0, }
    let filter = @model.PolesZeros(@model.LaplaceRadians, a0, 1.0, [z, z], [])
    let value = run_response(channel([stage(filter)]), [0.0])[0]
    assert_true((value.re / expected - 1.0).abs() < 1.0e-12)
    assert_true(value.im == 0.0)
  }
}
