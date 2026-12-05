///|
priv suberror ResponseError {
  Invalid(String)
}

///|
const TAU : Double = 6.283185307179586

///|
priv enum Transfer {
  Flat
  Roots(Axis, Array[@model.Cpx], Array[@model.Cpx])
  Rational(Axis, Array[Double], Array[Double])
  FirTaps(FirResponse)
  Tabulated(ResponseTable)
}

///|
priv struct StageResponse {
  number : Int32
  transfer : Transfer
  scale : Double
}

///|
fn multiply(a : @model.Cpx, b : @model.Cpx) -> @model.Cpx {
  { re: a.re * b.re - a.im * b.im, im: a.re * b.im + a.im * b.re, }
}

///|
fn finite(z : @model.Cpx) -> Bool {
  z.re.is_finite() && z.im.is_finite()
}

///|
fn valid_frequency(frequency : Double) -> Bool {
  frequency >= 0.0 && (TAU * frequency).is_finite()
}

///|
fn Transfer::at(
  self : Transfer,
  frequency : Double,
  scale~ : Double = 1.0,
) -> @model.Cpx raise ResponseError {
  let unscaled : @model.Cpx = match self {
    Flat => return { re: scale, im: 0, }
    Roots(axis, zeros, poles) => {
      let point = axis.point(frequency)
      // Evaluating sin/cos between the axes introduces coordinate uncertainty.
      // At the four exact quadrants even two neighboring float values differ.
      let tolerance = if axis is UnitCircle(_) && point.re != 0 && point.im != 0 {
        4.0 * FLOAT_EPSILON
      } else {
        0.0
      }
      return roots_response(point, zeros, poles, scale, tolerance)
    }
    Rational(axis, numerator, denominator) => {
      let point = axis.point(frequency, inverse_z=true)
      let digital = axis is UnitCircle(_)
      let top = polynomial(numerator, point, digital~)
      if denominator.is_empty() {
        top
      } else {
        divide(top, polynomial(denominator, point, digital~))
      }
    }
    FirTaps(filter) => filter.at(frequency)
    Tabulated(table) => table.at(frequency)
  }
  { re: scale * unscaled.re, im: scale * unscaled.im, }
}

///|
/// Accumulating log magnitudes keeps high-order pole/zero products in range.
/// A pole and zero that coincide at the requested frequency are removable.
fn roots_response(
  argument : @model.Cpx,
  zeros : Array[@model.Cpx],
  poles : Array[@model.Cpx],
  scale : Double,
  tolerance : Double,
) -> @model.Cpx raise ResponseError {
  let mut log_amplitude = @math.ln(scale.abs())
  let mut phase = 0.0
  let mut zero_order = 0
  for (roots, sign) in [(zeros, 1), (poles, -1)] {
    for root in roots {
      let re = argument.re - root.re
      let im = argument.im - root.im
      if re.abs() <= tolerance && im.abs() <= tolerance {
        zero_order += sign
      } else {
        log_amplitude += sign.to_double() * @math.ln(@math.hypot(re, im))
        phase += sign.to_double() * @math.atan2(im, re)
      }
    }
  }
  if zero_order < 0 {
    raise Invalid("pole at the evaluation frequency")
  }
  if zero_order > 0 {
    return { re: 0, im: 0, }
  }
  let magnitude = @math.exp(log_amplitude)
  let amplitude = if scale < 0.0 { -magnitude } else { magnitude }
  { re: amplitude * @math.cos(phase), im: amplitude * @math.sin(phase), }
}

///|
fn amplitude_at(
  transfer : Transfer,
  frequency : Double,
  role : String,
) -> Double raise ResponseError {
  let z = transfer.at(frequency) catch {
    Invalid(reason) => raise Invalid("\{role} \{frequency} Hz has a \{reason}")
  }
  let amplitude = @math.hypot(z.re, z.im)
  guard amplitude > 0 && amplitude.is_finite() else {
    raise Invalid("zero or non-finite magnitude at \{role} \{frequency} Hz")
  }
  amplitude
}

///|
fn prepare(
  stage : @model.Stage,
  reference : Double,
) -> StageResponse raise ResponseError {
  guard stage.gain.is_finite() && stage.gain != 0.0 else {
    raise Invalid("stage gain must be finite and nonzero")
  }
  guard valid_frequency(stage.gain_frequency) else {
    raise Invalid("invalid gain frequency")
  }
  if stage.decimation is Some(d) {
    guard d.input_rate.is_finite() && d.input_rate > 0.0 else {
      raise Invalid("decimation input sample rate must be finite and positive")
    }
    guard d.factor > 0 && d.delay.is_finite() && d.correction.is_finite() else {
      raise Invalid("invalid decimation factor or time correction")
    }
  }
  let shifted = stage.gain_frequency != reference
  let (transfer, normalization, reset) = match stage.filter {
    GainOnly => (Flat, 1.0, false)
    PolesZeros(domain, a0, norm_frequency, zeros, poles) => {
      guard a0.is_finite() && a0 != 0.0 && valid_frequency(norm_frequency) else {
        raise Invalid("invalid poles and zeros normalization")
      }
      guard zeros.all(finite) && poles.all(finite) else {
        raise Invalid("non-finite pole or zero root")
      }
      if domain == @model.ZTransform && zeros.is_empty() && poles.is_empty() {
        (Flat, 1.0, false)
      } else {
        (
          Roots(axis_for(domain, stage.decimation), zeros, poles),
          a0,
          norm_frequency != reference || shifted,
        )
      }
    }
    Fir(symmetry, taps) => (prepare_fir(symmetry, taps, stage), 1.0, shifted)
    Coefficients(domain, numerator, denominator) => {
      let transfer = if numerator.is_empty() && denominator.is_empty() {
        Flat
      } else if domain == @model.ZTransform && denominator.is_empty() {
        prepare_fir(@model.Asymmetric, numerator, stage)
      } else {
        guard !numerator.is_empty() else {
          raise Invalid("missing numerator coefficients")
        }
        guard numerator.all(x => x.is_finite()) &&
          denominator.all(x => x.is_finite()) else {
          raise Invalid("non-finite coefficient")
        }
        Rational(axis_for(domain, stage.decimation), numerator, denominator)
      }
      (transfer, 1.0, shifted)
    }
    Unsupported(name) => raise Invalid("unsupported filter \{name}")
    ResponseList(points) => (Tabulated(prepare_table(points)), 1.0, false)
  }
  // evalresp transfers the gain to the overall reference when either reference
  // differs. In the cascade the two overall-reference factors cancel exactly.
  let scale = if reset {
    let magnitude = amplitude_at(
      transfer,
      stage.gain_frequency,
      "gain frequency",
    )
    ignore(amplitude_at(transfer, reference, "sensitivity frequency"))
    stage.gain / magnitude
  } else {
    stage.gain * normalization
  }
  guard scale.is_finite() else {
    raise Invalid("non-finite stage normalization")
  }
  { number: stage.number, transfer, scale, }
}

///|
/// Evaluate the forward response at each nonnegative frequency in the supplied
/// order. Native uses the recorded input unit. Displacement, Velocity and
/// Acceleration give output per metre, metre/second and metre/second².
/// Stage gains and filter normalizations carry the full calibration.
pub fn evaluate(
  channel : @model.Channel,
  frequencies : Array[Double],
  motion~ : @model.Motion = @model.Native,
) -> Result[Array[@model.Value], String] {
  Ok(evaluate_channel(channel, frequencies, motion)) catch {
    Invalid(message) => Err(message)
  }
}

///|
fn ordered_stages(
  channel : @model.Channel,
) -> Array[@model.Stage] raise ResponseError {
  guard !channel.stages.is_empty() else {
    raise Invalid("channel has no response stages")
  }
  let ordered = channel.stages.copy()
  ordered.sort_by_key(stage => stage.number)
  for index, stage in ordered {
    guard stage.number > 0 &&
      (index == 0 || stage.number != ordered[index - 1].number) else {
      raise Invalid("invalid or duplicate stage \{stage.number}")
    }
  }
  ordered
}

///|
fn evaluate_channel(
  channel : @model.Channel,
  frequencies : Array[Double],
  motion : @model.Motion,
) -> Array[@model.Value] raise ResponseError {
  let ordered = ordered_stages(channel)
  check_decimation_rates(ordered, channel.sample_rate)
  let (input, _) = response_units(ordered, channel.sensitivity)
  let mut reference = 0.0
  for stage in ordered {
    if stage.gain_frequency != 0.0 {
      reference = stage.gain_frequency
    }
  }
  if channel.sensitivity is Some(sensitivity) {
    guard sensitivity.value.is_finite() &&
      valid_frequency(sensitivity.frequency) else {
      raise Invalid("invalid instrument sensitivity or frequency")
    }
    if sensitivity.value != 0.0 {
      reference = sensitivity.frequency
    }
  }
  let (power, units_per_metre) = conversion(
    input.map(i => i.name).unwrap_or(""),
    motion,
  )
  let stages = ordered.map(stage => {
    prepare(stage, reference) catch {
      Invalid(message) => raise Invalid("stage \{stage.number} \{message}")
    }
  })
  frequencies.map(frequency => {
    guard valid_frequency(frequency) else {
      raise Invalid(
        "frequency must be finite and nonnegative, got \{frequency} Hz",
      )
    }
    let mut value : @model.Cpx = { re: 1, im: 0, }
    for stage in stages {
      let z = stage.transfer.at(frequency, scale=stage.scale) catch {
        Invalid(message) =>
          raise Invalid("\{message} (stage \{stage.number}, \{frequency} Hz)")
      }
      value = multiply(value, z)
      guard finite(value) else {
        raise Invalid(
          "non-finite response at stage \{stage.number}, \{frequency} Hz",
        )
      }
    }
    let z = convert_motion(value, TAU * frequency, power, units_per_metre)
    guard finite(z) else {
      raise Invalid("non-finite converted response at \{frequency} Hz")
    }
    { frequency, re: z.re, im: z.im, }
  })
}
