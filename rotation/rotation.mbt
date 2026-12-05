///|
priv struct Vector {
  up : Double
  north : Double
  east : Double
}

///|
/// Change of basis from three instrument axes to geographic up, north and east.
pub struct Rotation {
  priv first : Vector
  priv second : Vector
  priv third : Vector
}

///|
fn sin_cos_degrees(degrees : Double) -> (Double, Double) {
  // Exact cardinal directions prevent a large vertical signal leaking into
  // a horizontal component solely through the rounding of cos(pi/2).
  if degrees == 0.0 {
    (0.0, 1.0)
  } else if degrees == 90.0 {
    (1.0, 0.0)
  } else if degrees == -90.0 || degrees == 270.0 {
    (-1.0, 0.0)
  } else if degrees == 180.0 {
    (0.0, -1.0)
  } else {
    let radians = degrees * (@math.PI / 180.0)
    (@math.sin(radians), @math.cos(radians))
  }
}

///|
fn direction(axis : (Double, Double)) -> Vector {
  let (azimuth, dip) = axis
  let (sin_az, cos_az) = sin_cos_degrees(azimuth)
  let (sin_dip, cos_dip) = sin_cos_degrees(dip)
  { up: -sin_dip, north: cos_dip * cos_az, east: cos_dip * sin_az, }
}

///|
fn Vector::cross(a : Vector, b : Vector) -> Vector {
  {
    up: a.north * b.east - a.east * b.north,
    north: a.east * b.up - a.up * b.east,
    east: a.up * b.north - a.north * b.up,
  }
}

///|
fn Vector::divide(v : Vector, scale : Double) -> Vector {
  { up: v.up / scale, north: v.north / scale, east: v.east / scale, }
}

///|
/// Construct the inverse of the direction-cosine matrix. Each pair contains
/// the StationXML azimuth clockwise from true north and dip down from
/// horizontal, both in degrees. The axes need not be mutually perpendicular.
pub fn Rotation::new(
  first : (Double, Double),
  second : (Double, Double),
  third : (Double, Double),
) -> Result[Rotation, String] {
  for i, (azimuth, dip) in [first, second, third] {
    guard azimuth >= 0.0 && azimuth < 360.0 && dip >= -90.0 && dip <= 90.0 else {
      return Err(
        "axis \{i + 1}: azimuth must be in [0, 360) and dip in [-90, 90] degrees",
      )
    }
  }
  let a = direction(first)
  let b = direction(second)
  let c = direction(third)
  let bc = b.cross(c)
  let det = a.up * bc.up + a.north * bc.north + a.east * bc.east
  guard det.abs() > 1.0e-6 else {
    return Err(
      "sensor orientations are coplanar or too close to linearly dependent (determinant \{det})",
    )
  }
  Ok({
    first: bc.divide(det),
    second: c.cross(a).divide(det),
    third: a.cross(b).divide(det),
  })
}

///|
/// Convert three simultaneous, separately calibrated measurements in the same
/// physical unit and input order into (up, north, east), in that unit.
pub fn Rotation::apply(
  self : Rotation,
  first : Double,
  second : Double,
  third : Double,
) -> (Double, Double, Double) {
  (
    self.first.up * first + self.second.up * second + self.third.up * third,
    self.first.north * first +
    self.second.north * second +
    self.third.north * third,
    self.first.east * first +
    self.second.east * second +
    self.third.east * third,
  )
}
