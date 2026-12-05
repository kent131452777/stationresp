///|
test "padded band-limited ground motion agrees with direct Fourier summation" {
  let counts = [3.0, -4.0, 1.0, 0.0, 6.0, -2.0, -4.0]
  let gain = fn(fs : Array[Double]) -> Result[Array[@model.Value], String] {
    Ok(fs.map(fn(f) { { frequency: f, re: 0.0, im: 2.0, } }))
  }
  let corners : Band = {
    low_stop: 0.0,
    low_pass: 1.0,
    high_pass: 6.0,
    high_stop: 8.0,
  }
  let actual = calibrate(counts, 16.0, corners, gain, taper_fraction=0.0).unwrap()
  for i in 0..<counts.length() {
    let mut expected = 0.0
    for k in 1..<8 {
      let taper = if k == 7 { 0.5 } else { 1.0 }
      for j in 0..<counts.length() {
        expected += counts[j] *
          taper *
          @math.sin(2.0 * @math.PI * (k * (i - j)).to_double() / 16.0) /
          16.0
      }
    }
    assert_true((actual[i] - expected).abs() < 1.0e-10)
  }
}

///|
test "zero passband response, inconsistent rate and an empty passband are diagnosed" {
  let c : Band = {
    low_stop: 0.0,
    low_pass: 1.0,
    high_pass: 3.0,
    high_stop: 4.0,
  }
  let zero = fn(fs : Array[Double]) -> Result[Array[@model.Value], String] {
    Ok(fs.map(fn(f) { { frequency: f, re: 0.0, im: 0.0, } }))
  }
  assert_true(calibrate([1.0, 2.0, 3.0], 8.0, c, zero) is Err(_))
  assert_true(calibrate([1.0, 2.0, 3.0], 4.0, c, zero) is Err(_))
  assert_true(
    calibrate(
      [1.0, 2.0, 3.0],
      8.0,
      { low_stop: 0.01, low_pass: 0.02, high_pass: 0.03, high_stop: 0.04, },
      zero,
    )
    is Err(_),
  )
}
