///|
#derive(Debug, Eq)
pub(all) struct Difference {
  frequency : Double
  expected_amplitude : Double
  actual_amplitude : Double
  amplitude_error : Double
  phase_error_deg : Double?
  within_tolerance : Bool
}

///|
/// Compare calculated complex values with an external frequency/amplitude/phase
/// table. Phase differences are circular. Phase is undefined at zero amplitude.
pub fn compare_fap(
  values : Array[@model.Value],
  reference : Array[@model.TablePoint],
  relative_tolerance~ : Double = 0.0001,
  absolute_tolerance~ : Double = 0.0,
  phase_tolerance_deg~ : Double = 0.01,
) -> Result[Array[Difference], String] {
  guard relative_tolerance.is_finite() &&
    relative_tolerance >= 0.0 &&
    absolute_tolerance.is_finite() &&
    absolute_tolerance >= 0.0 &&
    phase_tolerance_deg.is_finite() &&
    phase_tolerance_deg >= 0.0 else {
    return Err("comparison tolerances must be finite and nonnegative")
  }
  guard values.length() == reference.length() && !values.is_empty() else {
    return Err("expected one response per reference row")
  }
  let rows : Array[Difference] = []
  for i in 0..<values.length() {
    let v = values[i]
    let r = reference[i]
    guard r.frequency.is_finite() &&
      r.frequency >= 0.0 &&
      r.frequency == v.frequency &&
      r.amplitude.is_finite() &&
      r.amplitude >= 0.0 &&
      r.phase.is_finite() &&
      v.re.is_finite() &&
      v.im.is_finite() else {
      return Err("invalid or mismatched FAP row " + i.to_string())
    }
    let actual = v.amplitude()
    let delta = (actual - r.amplitude).abs()
    let amp_ok = delta <= absolute_tolerance ||
      (
        r.amplitude > 0.0 &&
        (delta - absolute_tolerance) / r.amplitude <= relative_tolerance
      )
    let phase = if actual == 0.0 || r.amplitude == 0.0 {
      None
    } else {
      let angle = v.phase_deg()
      let d = angle - r.phase % 360.0
      Some((d - 360.0 * @math.floor((d + 180.0) / 360.0)).abs())
    }
    let phase_ok = match phase {
      None => true
      Some(p) => p <= phase_tolerance_deg
    }
    rows.push({
      frequency: v.frequency,
      expected_amplitude: r.amplitude,
      actual_amplitude: actual,
      amplitude_error: delta,
      phase_error_deg: phase,
      within_tolerance: amp_ok && phase_ok,
    })
  }
  Ok(rows)
}
