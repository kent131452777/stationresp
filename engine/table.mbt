///|
priv struct ResponseTable {
  points : Array[@model.TablePoint]
  amplitude_second : Array[Double]
  phase_second : Array[Double]
  positive_floor : Double
}

///|
fn prepare_table(
  rows : Array[@model.TablePoint],
) -> ResponseTable raise ResponseError {
  guard !rows.is_empty() else { raise Invalid("empty response list") }
  for row in rows {
    guard valid_frequency(row.frequency) &&
      row.amplitude.is_finite() &&
      row.amplitude >= 0 &&
      row.phase.is_finite() else {
      raise Invalid("invalid response list frequency, amplitude or phase")
    }
  }
  let points = rows.copy()
  points.sort_by_key(p => p.frequency)
  let mut minimum = points[0].amplitude
  let mut last_phase = points[0].phase % 360.0
  for i, point in points {
    let phase = point.phase % 360.0
    if i > 0 {
      guard points[i - 1].frequency < point.frequency else {
        raise Invalid("duplicate response list frequency \{point.frequency} Hz")
      }
      let delta = (phase - last_phase % 360.0) % 360.0
      last_phase += if delta > 180.0 {
        delta - 360.0
      } else if delta < -180.0 {
        delta + 360.0
      } else {
        delta
      }
    }
    minimum = minimum.min(point.amplitude)
    points[i] = { ..point, phase: last_phase, }
  }
  {
    points,
    amplitude_second: second_derivatives(points, p => p.amplitude),
    phase_second: second_derivatives(points, p => p.phase),
    positive_floor: minimum / 10.0,
  }
}

///|
/// Solve the tridiagonal system for a natural cubic spline on the given
/// nonuniform Hz grid. Both endpoint second derivatives are zero.
fn second_derivatives(
  points : Array[@model.TablePoint],
  ordinate : (@model.TablePoint) -> Double,
) -> Array[Double] raise ResponseError {
  let n = points.length()
  let second = Array::make(n, 0.0)
  let upper = Array::make(n, 0.0)
  for i in 1..<(n - 1) {
    let left = points[i].frequency - points[i - 1].frequency
    let right = points[i + 1].frequency - points[i].frequency
    let pivot = 2.0 * (left + right) - left * upper[i - 1]
    let rise = (ordinate(points[i + 1]) - ordinate(points[i])) / right -
      (ordinate(points[i]) - ordinate(points[i - 1])) / left
    upper[i] = right / pivot
    second[i] = (6.0 * rise - left * second[i - 1]) / pivot
  }
  for i = n - 2; i > 0; i = i - 1 {
    second[i] -= upper[i] * second[i + 1]
  }
  guard second.all(value => value.is_finite()) else {
    raise Invalid("non-finite response list spline")
  }
  second
}

///|
fn polar_degrees(amplitude : Double, phase : Double) -> @model.Cpx {
  let z = cis(phase % 360.0 * (TAU / 360.0))
  { re: amplitude * z.re, im: amplitude * z.im, }
}

///|
fn ResponseTable::at(
  self : ResponseTable,
  frequency : Double,
) -> @model.Cpx raise ResponseError {
  let points = self.points
  let mut lo = 0
  let mut hi = points.length() - 1
  guard frequency >= points[lo].frequency && frequency <= points[hi].frequency else {
    raise Invalid(
      "frequency outside measured response list [\{points[lo].frequency}, \{points[hi].frequency}] Hz",
    )
  }
  while hi - lo > 1 {
    let mid = lo + (hi - lo) / 2
    if points[mid].frequency <= frequency {
      lo = mid
    } else {
      hi = mid
    }
  }
  let l = points[lo]
  let r = points[hi]
  if frequency == l.frequency {
    return polar_degrees(l.amplitude, l.phase)
  }
  if frequency == r.frequency {
    return polar_degrees(r.amplitude, r.phase)
  }
  let width = r.frequency - l.frequency
  let a = (r.frequency - frequency) / width
  let b = (frequency - l.frequency) / width
  let w = (a * a - 1.0) * a * width * width / 6.0
  let v = (b * b - 1.0) * b * width * width / 6.0
  let amplitude = a * l.amplitude +
    b * r.amplitude +
    w * self.amplitude_second[lo] +
    v * self.amplitude_second[hi]
  let phase = a * l.phase +
    b * r.phase +
    w * self.phase_second[lo] +
    v * self.phase_second[hi]
  // evalresp substitutes one tenth of the smallest recorded amplitude when a
  // strictly positive source table would interpolate to zero or below.
  let amplitude = if amplitude <= 0 && self.positive_floor > 0 {
    self.positive_floor
  } else {
    amplitude
  }
  polar_degrees(amplitude, phase)
}
