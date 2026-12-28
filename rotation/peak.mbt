///|
/// A simultaneous horizontal peak. Its zero-based index is relative to the
/// supplied views. Magnitude has the same unit as the input components.
pub struct HorizontalPeak {
  index : Int32
  magnitude : Double
  azimuth_deg : Double?
}

///|
/// Find the first maximum of hypot(north, east) on a common sampling grid.
/// Direction is clockwise from true north in [0, 360), or None for zero motion.
/// Calibrate and rotate the channels before calling this on each continuous run.
pub fn horizontal_peak(
  north : ArrayView[Double],
  east : ArrayView[Double],
) -> Result[HorizontalPeak, String] {
  guard north.length() > 0 && north.length() == east.length() else {
    return Err("expected nonempty north and east components of equal length")
  }
  let mut index = 0
  let mut magnitude = 0.0
  for i in 0..<north.length() {
    let value = @math.hypot(north[i], east[i])
    guard value.is_finite() else {
      return Err("nonfinite horizontal magnitude at sample \{i}")
    }
    if value > magnitude {
      magnitude = value
      index = i
    }
  }
  let azimuth_deg = if magnitude == 0.0 {
    None
  } else {
    let angle = @math.atan2(east[index], north[index]) * (180.0 / @math.PI)
    let degrees = if angle < 0.0 { angle + 360.0 } else { angle }
    // Tiny westward components can round to 360. Normalize signed zero too.
    Some(if degrees == 360.0 || degrees == 0.0 { 0.0 } else { degrees })
  }
  Ok({ index, magnitude, azimuth_deg, })
}
