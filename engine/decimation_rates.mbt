///|
/// Published rates can be rounded decimal values. A relative tolerance
/// also works for very slow instruments without an absolute cutoff in Hz.
fn same_decimation_rate(a : Double, b : Double) -> Bool {
  a.is_finite() &&
  b.is_finite() &&
  a > 0.0 &&
  b > 0.0 &&
  (a - b).abs() <= 1.0e-6 * a.max(b)
}

///|
/// Each declared decimation sets the sample rate at the next stage that
/// declares an input rate. The final decimation defines the channel's rate.
fn check_decimation_rates(
  stages : Array[@model.Stage],
  channel_rate : Double?,
) -> Unit raise ResponseError {
  let mut previous : (Int32, Double)? = None
  for stage in stages {
    if stage.decimation is Some(d) {
      guard d.input_rate.is_finite() && d.input_rate > 0.0 else {
        raise Invalid(
          "stage \{stage.number} decimation input sample rate must be finite and positive",
        )
      }
      guard d.factor > 0 else {
        raise Invalid("stage \{stage.number} invalid decimation factor")
      }
      if previous is Some((number, rate)) &&
        !same_decimation_rate(rate, d.input_rate) {
        raise Invalid(
          "stage \{number} output rate \{rate} Hz differs from stage \{stage.number} input rate \{d.input_rate} Hz",
        )
      }
      let rate = d.input_rate / d.factor.to_double()
      guard rate > 0.0 else {
        raise Invalid(
          "stage \{stage.number} decimation output rate is outside numeric range",
        )
      }
      previous = Some((stage.number, rate))
    }
  }
  if previous is Some((number, rate)) &&
    channel_rate is Some(declared) &&
    !same_decimation_rate(rate, declared) {
    raise Invalid(
      "stage \{number} output rate \{rate} Hz differs from channel sample rate \{declared} Hz",
    )
  }
}
