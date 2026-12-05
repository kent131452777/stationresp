///|
test "converts velocity to displacement and acceleration with opposite phase rotations" {
  let ch = channel([stage(@model.GainOnly, gain=2, unit="m/s")])
  let frequency = 0.15915494309189535 // 1 rad/s
  for
    (motion, re, im) in [
      (@model.Native, 2.0, 0.0),
      (@model.Velocity, 2.0, 0.0),
      (@model.Displacement, 0.0, 2.0),
      (@model.Acceleration, 0.0, -2.0),
    ] {
    check_value(run_response(ch, [frequency], motion~)[0], frequency, re, im)
  }
  check_value(run_response(ch, [0], motion=@model.Acceleration)[0], 0, 0, 0)
  check_value(run_response(ch, [0], motion=@model.Velocity)[0], 0, 2, 0)
}

///|
test "per-metre motion scales convert prefix units while native uses the recorded unit" {
  let ch = channel([stage(@model.GainOnly, gain=2, unit="cm/(sec**2)")])
  let frequency = 0.3183098861837907 // 2 rad/s
  check_value(run_response(ch, [frequency])[0], frequency, 2, 0)
  check_value(
    run_response(ch, [frequency], motion=@model.Displacement)[0],
    frequency,
    -800,
    0,
  )
  check_value(
    run_response(ch, [frequency], motion=@model.Velocity)[0],
    frequency,
    0,
    400,
  )
  check_value(
    run_response(ch, [frequency], motion=@model.Acceleration)[0],
    frequency,
    200,
    0,
  )
  let nm = channel([stage(@model.GainOnly, unit="nM")])
  check_value(
    run_response(nm, [frequency], motion=@model.Acceleration)[0],
    frequency,
    -2.5e8,
    0,
  )
}

///|
test "gain-only first stages can take overall input units and nonmotion channels keep file units" {
  let sensitivity : @model.Sensitivity = {
    value: 10,
    frequency: 1,
    input_unit: "mm/sec",
    output_unit: "COUNT",
  }
  let implicit = channel(
    [stage(@model.GainOnly, gain=2, unit="")],
    sensitivity=Some(sensitivity),
  )
  check_value(
    run_response(implicit, [1], motion=@model.Velocity)[0],
    1,
    2000,
    0,
  )
  let pressure = channel([stage(@model.GainOnly, gain=5, unit="Pa")])
  check_value(run_response(pressure, [2])[0], 2, 5, 0)
  expect_error(pressure, [2], "Pa", motion=@model.Velocity)
}
