///|
test "a downward, westward and southward triplet recovers positive up, north and east" {
  let basis = Rotation::new((12.0, 90.0), (270.0, 0.0), (180.0, 0.0)).unwrap()
  let (up, north, east) = basis.apply(-8.0e18, -2.5, -0.25)
  assert_eq(up, 8.0e18)
  assert_eq(north, 0.25)
  assert_eq(east, 2.5)
}

///|
test "inclined nonorthogonal sensors recover a known vector in either input order" {
  let n = -3.0
  let ne = 2.8284271247461903
  let tilted = -1.598076211353316
  let front = Rotation::new((0.0, 0.0), (45.0, 0.0), (0.0, -30.0)).unwrap()
  let back = Rotation::new((0.0, -30.0), (45.0, 0.0), (0.0, 0.0)).unwrap()
  for
    (up, north, east) in [front.apply(n, ne, tilted), back.apply(tilted, ne, n)] {
    assert_true((up - 2.0).abs() < 1.0e-13)
    assert_true((north + 3.0).abs() < 1.0e-13)
    assert_true((east - 7.0).abs() < 1.0e-13)
  }
}

///|
test "coplanar and nearly parallel sensors report an unresolved orientation" {
  for
    axes in [
      ((0.0, 0.0), (25.0, 0.0), (90.0, 0.0)),
      ((0.0, -90.0), (72.0, 0.0), (72.000001, 0.0)),
    ] {
    let (a, b, c) = axes
    assert_true(Rotation::new(a, b, c) is Err(_))
  }
}

///|
test "the rotation API uses finite StationXML azimuths and dips" {
  for
    axis in [
      (-1.0, 0.0),
      (360.0, 0.0),
      (0.0, 90.01),
      (0.0, -90.01),
      (0.0 / 0.0, 0.0),
    ] {
    assert_true(Rotation::new((0.0, -90.0), (0.0, 0.0), axis) is Err(_))
  }
}
