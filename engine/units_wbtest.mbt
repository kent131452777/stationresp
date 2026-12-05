///|
test "stage output and downstream input must agree across a gain-only stage" {
  let flat = @model.PolesZeros(@model.LaplaceHertz, 1, 0, [], [])
  let sensor = stage(flat, number=1, unit="m/s", output="VOLTS")
  let preamp = stage(@model.GainOnly, number=2, unit="", output="", gain=4)
  let adc = stage(
    @model.Coefficients(@model.ZTransform, [], []),
    number=3,
    unit="V",
    output="COUNT",
    gain=8,
  )
  let fir = stage(
    @model.Fir(@model.Odd, [1]),
    number=4,
    unit="counts",
    output="counts",
    decimation=decimation(),
  )
  check_value(
    run_response(channel([fir, preamp, adc, sensor]), [0.5])[0],
    0.5,
    32,
    0,
  )
  for wrong in ["Pa", "mV"] {
    let bad = channel([sensor, preamp, { ..adc, input_unit: wrong, }])
    match evaluate(bad, []) {
      Ok(_) => fail("expected stage-unit mismatch for \{wrong}")
      Err(message) =>
        for detail in ["stage 1", "VOLTS", "stage 3", wrong] {
          assert_true(message.contains(detail), msg=message)
        }
    }
  }
}

///|
test "stage continuity recognizes equivalent units while retaining their SI scale" {
  let flat = @model.Coefficients(@model.ZTransform, [], [])
  for
    (out, next_unit) in [
      ("M/(SEC**2)", "m/s/s"),
      ("cm/(s**2)", "CM/S^2"),
      ("mV", "millivolts"),
      ("µV", "uV"),
    ] {
    check_value(
      run_response(
        channel([stage(flat, output=out), stage(flat, number=2, unit=next_unit)]),
        [1],
      )[0],
      1,
      1,
      0,
    )
  }
  for
    (out, next_unit) in [
      ("m/s", "mm/s"),
      ("mV", "V"),
      ("mV", "MV"),
      ("Pa", "pA"),
    ] {
    let ch = channel([
      stage(flat, output=out),
      stage(flat, number=2, unit=next_unit),
    ])
    expect_error(ch, [1], "unit")
  }
}

///|
test "leading unitless gain preserves the input quantity of the first filter" {
  let start = stage(@model.GainOnly, unit="", output="", gain=3)
  let sensor = stage(
    @model.Coefficients(@model.ZTransform, [], []),
    number=2,
    unit="mm/sec",
    gain=2,
  )
  check_value(
    run_response(channel([start, sensor]), [1], motion=@model.Velocity)[0],
    1,
    6000,
    0,
  )
}
