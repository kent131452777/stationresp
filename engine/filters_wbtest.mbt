///|
fn decimation(
  rate~ : Double = 8.0,
  correction~ : Double = 0.0,
) -> @model.Decimation? {
  Some({ input_rate: rate, factor: 2, offset: 1, delay: 0.375, correction, })
}

///|
test "digital poles and coefficient IIR agree at the input sample rate" {
  let pz = @model.PolesZeros(@model.ZTransform, 1.0, 1.0, [{ re: 0, im: 0, }], [
    { re: 0.5, im: 0, },
  ])
  let iir = @model.Coefficients(@model.ZTransform, [1.0], [1.0, -0.5])
  for filter in [pz, iir] {
    let values = run_response(
      channel([stage(filter, decimation=decimation(correction=0.12))]),
      [0.0, 2.0, 4.0],
    )
    check_value(values[0], 0.0, 2.0, 0.0)
    check_value(values[1], 2.0, 0.8, -0.4)
    check_value(values[2], 4.0, 2.0 / 3.0, 0.0)
  }
}

///|
test "symmetric filters use the signed centered response for odd and even lengths" {
  for
    (filter, expected) in [
      (@model.Fir(@model.Odd, [0.25, 0.5]), 0.5),
      (@model.Fir(@model.Even, [0.5]), 0.7071067811865476),
      (@model.Fir(@model.Asymmetric, [0.25, 0.5, 0.25]), 0.5),
      (
        @model.Coefficients(@model.ZTransform, [0.5, 0.5], []),
        0.7071067811865476,
      ),
    ] {
    let ch = channel([stage(filter, decimation=decimation(correction=0.125))])
    check_value(run_response(ch, [2.0])[0], 2.0, expected, 0.0)
  }
  let bipolar = @model.Fir(@model.Odd, [0.5, 0])
  check_value(
    run_response(channel([stage(bipolar, decimation=decimation())]), [4.0])[0],
    4.0,
    -1.0,
    0.0,
  )
}

///|
test "asymmetric FIR uses the applied time correction and normalizes the full tap sum" {
  let taps = [3.0, 1.0]
  for
    filter in [
      @model.Fir(@model.Asymmetric, taps),
      @model.Coefficients(@model.ZTransform, taps, []),
    ] {
    let ch = channel([stage(filter, decimation=decimation(correction=0.125))])
    let values = run_response(ch, [0.0, 2.0])
    check_value(values[0], 0.0, 1.0, 0.0)
    check_value(values[1], 2.0, 0.25, 0.75)
  }
  assert_true(taps == [3.0, 1.0])
  let nearly_normal = @model.Fir(@model.Asymmetric, [0.75, 0.26])
  check_value(
    run_response(channel([stage(nearly_normal, decimation=decimation())]), [0.0])[0],
    0.0,
    1.01,
    0.0,
  )
}

///|
test "digitizer without coefficients has only a gain and analog coefficients use powers of s" {
  let digitizer = stage(
    @model.Coefficients(@model.ZTransform, [], []),
    gain=4,
    number=2,
  )
  let low_pass = @model.Coefficients(@model.LaplaceHertz, [2.0], [1.0, 2.0])
  check_value(
    run_response(channel([digitizer, stage(low_pass)]), [0.5])[0],
    0.5,
    4.0,
    -4.0,
  )
}

///|
test "digital stages reject missing rates, invalid coefficients and singular denominators" {
  let half = @model.Fir(@model.Even, [0.5])
  expect_error(channel([stage(half)]), [1], "sample rate")
  expect_error(
    channel([stage(half, decimation=decimation(rate=0))]),
    [1],
    "sample rate",
  )
  let bad = @model.Coefficients(@model.ZTransform, [], [1.0])
  expect_error(channel([stage(bad, decimation=decimation())]), [1], "numerator")
  let infinite = @model.Coefficients(@model.ZTransform, [1.0], [1.0, -1.0])
  expect_error(
    channel([stage(infinite, decimation=decimation())]),
    [0],
    "denominator",
  )
  let nan_tap = @model.Fir(@model.Odd, [0.0 / 0.0])
  expect_error(
    channel([stage(nan_tap, decimation=decimation())]),
    [1],
    "coefficient",
  )
}

///|
test "full zero-DC FIR normalizes at a nonzero gain frequency" {
  let high_pass = @model.Fir(@model.Asymmetric, [1.0, -1.0])
  let values = run_response(
    channel([
      stage(high_pass, gain=2, gain_frequency=2, decimation=decimation()),
    ]),
    [0, 2, 4],
  )
  check_value(values[0], 0, 0, 0)
  check_value(values[1], 2, 1.4142135623730951, 1.4142135623730951)
  check_value(values[2], 4, 2.8284271247461903, 0)
  expect_error(
    channel([stage(high_pass, gain_frequency=0, decimation=decimation())]),
    [1.0],
    "gain frequency",
  )
}
