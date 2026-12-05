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

///|
test "overall sensitivity agrees with both physical ends of the cascade" {
  let flat = @model.Coefficients(@model.ZTransform, [], [])
  let sensor = stage(flat, number=2, unit="m/s", output="V")
  let digitizer = stage(flat, number=3, unit="volts", output="counts")
  let gain = stage(@model.GainOnly, number=1, unit="", output="")
  let tail = { ..gain, number: 4, }
  let overall : @model.Sensitivity = {
    value: 1,
    frequency: 1,
    input_unit: "M/SEC",
    output_unit: "digital count",
  }
  for
    (summary, expected) in [
      (
        { ..overall, input_unit: "NM/S", },
        ["InstrumentSensitivity input", "NM/S", "stage 2 input", "m/s"],
      ),
      (
        { ..overall, output_unit: "V", },
        ["InstrumentSensitivity output", "V", "stage 3 output", "counts"],
      ),
    ] {
    let ch = channel([tail, digitizer, sensor, gain], sensitivity=Some(summary))
    match evaluate(ch, [1]) {
      Ok(_) => fail("accepted conflicting endpoint units")
      Err(message) =>
        for text in expected {
          assert_true(message.contains(text), msg=message)
        }
    }
  }
  check_value(
    run_response(
      channel([tail, digitizer, sensor, gain], sensitivity=Some(overall)),
      [1],
    )[0],
    1,
    1,
    0,
  )
}

///|
test "recorded unit is checked in the physical unit and scale of the output" {
  let filter = @model.Coefficients(@model.ZTransform, [], [])
  let stage3 = stage(filter, number=3, output="millivolts")
  let voltage = channel([stage3])
  check_value(run_response(voltage, [1])[0], 1, 1, 0)
  assert_true(check_recorded_unit(voltage, "mV") is Ok(_))
  for wrong in ["V", "counts"] {
    match check_recorded_unit(voltage, wrong) {
      Ok(_) => fail("accepted a recorded unit inconsistent with the response")
      Err(text) =>
        for detail in ["stage 3 output", "millivolts", "recorded", wrong] {
          assert_true(text.contains(detail), msg=text)
        }
    }
  }
  let gain = stage(@model.GainOnly, unit="", output="", gain=2)
  let counts : @model.Sensitivity = {
    value: 2,
    frequency: 1,
    input_unit: "Pa",
    output_unit: "DIGITAL COUNTS",
  }
  let calibrated = channel([gain], sensitivity=Some(counts))
  check_value(run_response(calibrated, [1])[0], 1, 2, 0)
  assert_true(check_recorded_unit(calibrated, "count") is Ok(_))
  match check_recorded_unit(calibrated, "V") {
    Ok(_) => fail("accepted volts for a count calibration")
    Err(message) =>
      assert_true(
        message.contains("InstrumentSensitivity output") &&
        message.contains("DIGITAL COUNTS") &&
        message.contains("V"),
        msg=message,
      )
  }
  assert_true(check_recorded_unit(channel([gain]), "counts") is Err(_))
  assert_true(
    check_recorded_unit(channel([], sensitivity=Some(counts)), "counts")
    is Err(_),
  )
  assert_true(check_recorded_unit(calibrated, " ") is Err(_))
  assert_true(
    check_recorded_unit(channel([stage3], sensitivity=Some(counts)), "mV")
    is Err(_),
  )
}
