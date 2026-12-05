///|
test "calibration preserves complex phase and extremely large units" {
  let measured : Array[@model.Value] = [
    { frequency: 1.0, re: -11.0, im: 29.0, },
    { frequency: 2.0, re: 1.0e200, im: -1.0e200, },
  ]
  let gains : Array[@model.Value] = [
    { frequency: 1.0, re: 3.0, im: 4.0, },
    { frequency: 2.0, re: 1.0e200, im: 1.0e200, },
  ]
  let out = correct_spectrum(measured, gains).unwrap()
  assert_true(
    (out[0].re - 3.32).abs() < 1.0e-12 && (out[0].im - 5.24).abs() < 1.0e-12,
  )
  assert_true(out[1].re == 0.0 && out[1].im == -1.0)
}

///|
test "zero or mismatched response cannot calibrate a measured bin" {
  let a : @model.Value = { frequency: 1.0, re: 3.0, im: 4.0, }
  assert_true(correct_spectrum([a], []) is Err(_))
  assert_true(correct_spectrum([a], [{ ..a, frequency: 2.0, }]) is Err(_))
  assert_true(correct_spectrum([a], [{ ..a, re: 0.0, im: 0.0, }]) is Err(_))
}
