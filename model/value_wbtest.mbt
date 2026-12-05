///|
test "curve samples expose the magnitude and signed phase of their complex response" {
  let h : Value = { frequency: 1.0, re: 0.0, im: -4.0, }
  inspect(h.amplitude(), content="4")
  inspect(h.phase_deg(), content="-90")
  let large : Value = { frequency: 0.25, re: 1.0e200, im: 1.0e200, }
  assert_true(large.amplitude().is_finite())
}
