///|
test "FAP comparison is invariant to phase wrap and handles zero response" {
  let values : Array[@model.Value] = [
    { frequency: 1.0, re: 0.0, im: -2.0, },
    { frequency: 2.0, re: 0.0, im: 0.0, },
  ]
  let table : Array[@model.TablePoint] = [
    { frequency: 1.0, amplitude: 2.0, phase: 270.0, },
    { frequency: 2.0, amplitude: 0.0, phase: 125.0, },
  ]
  let r = compare_fap(values, table).unwrap()
  assert_true(r[0].within_tolerance && r[0].phase_error_deg == Some(0.0))
  assert_true(r[1].within_tolerance && r[1].phase_error_deg == None)
  assert_true(
    !compare_fap(values, [{ ..table[0], amplitude: 1.0, }, table[1]]).unwrap()[0].within_tolerance,
  )
  assert_true(compare_fap(values, table, relative_tolerance=-0.01) is Err(_))
}
