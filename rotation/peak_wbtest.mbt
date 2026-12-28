///|
test "use simultaneous components, pick the first tie and keep the unit" {
  let p = horizontal_peak([0.0, 3.0, 0.0, 0.0], [4.5, -4.0, 5.0, 1.0]).unwrap()
  assert_eq(p.index, 1)
  assert_eq(p.magnitude, 5.0)
  assert_true((p.azimuth_deg.unwrap() - 306.869897645844).abs() < 1.0e-10)
}

///|
test "bearings clockwise from north and no direction for a still trace" {
  for
    (n, e, degrees) in [
      (1.0, -0.0, 0.0),
      (0.0, 1.0, 90.0),
      (-1.0, 0.0, 180.0),
      (0.0, -1.0, 270.0),
      (1.0, -1.0e-18, 0.0),
    ] {
    let p = horizontal_peak([n], [e]).unwrap()
    assert_eq(p.azimuth_deg, Some(degrees))
  }
  let p = horizontal_peak([0.0, 0.0], [-0.0, 0.0]).unwrap()
  assert_eq(p.index, 0)
  assert_eq(p.magnitude, 0.0)
  assert_eq(p.azimuth_deg, None)
}

///|
test "peaks preserve scale without squaring raw amplitudes" {
  for scale in [1.0e-250, 1.0e250] {
    let p = horizontal_peak([0.0, 3.0 * scale], [4.0 * scale, 4.0 * scale]).unwrap()
    assert_eq(p.index, 1)
    assert_true((p.magnitude / scale - 5.0).abs() < 1.0e-12)
  }
}

///|
test "peak requires paired finite samples even after the maximum" {
  assert_true(horizontal_peak([], []) is Err(_))
  assert_true(horizontal_peak([1.0], [1.0, 2.0]) is Err(_))
  assert_true(horizontal_peak([1.0, 0.0 / 0.0], [2.0, 0.0]) is Err(_))
  assert_true(horizontal_peak([1.0], [1.0 / 0.0]) is Err(_))
  assert_true(horizontal_peak([1.7e308], [1.7e308]) is Err(_))
}
