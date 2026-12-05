///|
test "response lists spline amplitude and unwrapped phase on the frequency axis" {
  let rows : Array[@model.TablePoint] = [
    { frequency: 3, amplitude: 1, phase: -150, },
    { frequency: 1, amplitude: 1, phase: 170, },
    { frequency: 2, amplitude: 2, phase: -170, },
  ]
  let ch = channel([stage(@model.ResponseList(rows), gain=2)])
  let values = run_response(ch, [2.0, 1.5, 2.5])
  check_value(values[0], 2.0, -3.939231012048832, -0.6945927106677213)
  // The natural cubic through amplitudes [1,2,1] gives 1.6875 at either midpoint.
  check_value(values[1], 1.5, -3.375, 0.0)
  check_value(values[2], 2.5, -3.171462595152441, -1.154317983724132)
  assert_true(rows[0].frequency == 3.0 && rows[1].phase == 170.0)
}

///|
test "response list bounds, exact singleton and malformed knots" {
  let row : @model.TablePoint = { frequency: 0.125, amplitude: 3, phase: 90, }
  let ch = channel([stage(@model.ResponseList([row]))])
  check_value(run_response(ch, [0.125])[0], 0.125, 0, 3)
  expect_error(ch, [0.1], "outside")
  expect_error(channel([stage(@model.ResponseList([]))]), [], "empty")
  expect_error(
    channel([stage(@model.ResponseList([row, row]))]),
    [],
    "duplicate",
  )
  let negative : @model.TablePoint = { ..row, amplitude: -1, }
  expect_error(
    channel([stage(@model.ResponseList([negative]))]),
    [],
    "amplitude",
  )
}

///|
test "positive tabulated amplitudes use evalresp's lower bound at spline undershoot" {
  let rows : Array[@model.TablePoint] = [
    { frequency: 0, amplitude: 1, phase: 0, },
    { frequency: 1, amplitude: 1, phase: 0, },
    { frequency: 2, amplitude: 100, phase: 0, },
    { frequency: 3, amplitude: 1, phase: 0, },
  ]
  let ch = channel([stage(@model.ResponseList(rows))])
  check_value(run_response(ch, [0.5])[0], 0.5, 0.1, 0.0)
}
