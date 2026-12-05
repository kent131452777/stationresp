///| Select one unambiguous response for a complete record, including both

///|
/// endpoints. A short-lived epoch inside the record also prevents calibration.
pub fn select_window(
  channels : Array[@model.Channel],
  id : String,
  first : String,
  last : String,
) -> Result[@model.Channel, String] {
  let chosen = match select(channels, id, first) {
    Ok(c) => c
    Err(e) => return Err(e)
  }
  let end_channel = match select(channels, id, last) {
    Ok(c) => c
    Err(e) => return Err(e)
  }
  guard chosen == end_channel else {
    return Err(
      "waveform crosses a response change; split at the epoch boundary",
    )
  }
  try {
    let a = clock(first)
    let b = clock(last)
    guard a <= b else { return Err("waveform end precedes its start") }
    if a < b {
      for c in channels {
        if channel_id(c) != channel_id(chosen) || c == chosen {
          continue
        }
        let (lo, hi) = interval(c)
        if lo is Some(t) && t >= b {
          continue
        }
        if hi is Some(t) && t <= a {
          continue
        }
        return Err(
          "another response epoch intersects the waveform; split at the epoch boundary",
        )
      }
    }
    Ok(chosen)
  } catch {
    BadTime(s) => Err(s)
  }
}

///| Compare every observation to the sampling grid anchored at its first

///| timestamp. A two-microsecond tolerance is capped at five percent of

///|
/// one sample interval to keep duplicates and missing samples detectable.
pub fn check_grid(times : Array[String], rate : Double) -> Result[Unit, String] {
  guard !times.is_empty() && rate.is_finite() && rate > 0.0 else {
    return Err("sampling grid requires timestamps and a positive sample rate")
  }
  try {
    let origin = clock(times[0])
    let origin_seconds = origin.continuous_seconds()
    let tolerance = 0.000002001.min(0.05 / rate)
    let mut previous = origin
    for i in 1..<times.length() {
      let current = clock(times[i])
      let seconds = (current.continuous_seconds() - origin_seconds).to_double() +
        (current.fraction - origin.fraction).to_double() * 1.0e-9
      guard current > previous &&
        (seconds - i.to_double() / rate).abs() <= tolerance else {
        return Err(
          "gap, duplicate or clock offset at sample " +
          i.to_string() +
          " (" +
          times[i] +
          ")",
        )
      }
      previous = current
    }
    Ok(())
  } catch {
    BadTime(s) => Err(s)
  }
}
