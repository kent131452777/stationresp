///|
priv suberror ResponseError {
  Invalid(String)
}

///|
const TAU : Double = 6.283185307179586

///|
priv enum Transfer {
  Flat
  Roots(@model.Domain, Array[@model.Cpx], Array[@model.Cpx])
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
) -> @model.Cpx raise ResponseError {
  match self {
    Flat => { re: 1, im: 0, }
    Roots(domain, zeros, poles) => {
      let argument : @model.Cpx = match domain {
        LaplaceHertz => { re: 0, im: frequency, }
        LaplaceRadians => { re: 0, im: TAU * frequency, }
        ZTransform =>
          raise Invalid("digital poles and zeros need an input sample rate")
      }
      roots_response(argument, zeros, poles)
    }
  }
}

///|
/// Accumulating log magnitudes keeps high-order pole/zero products in range.
/// A pole and zero that coincide at the requested frequency are removable.
fn roots_response(
  argument : @model.Cpx,
  zeros : Array[@model.Cpx],
  poles : Array[@model.Cpx],
) -> @model.Cpx raise ResponseError {
  let mut log_amplitude = 0.0
  let mut phase = 0.0
  let mut zero_order = 0
  for (roots, sign) in [(zeros, 1), (poles, -1)] {
    for root in roots {
      let re = argument.re - root.re
      let im = argument.im - root.im
      if re == 0.0 && im == 0.0 {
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
  let amplitude = @math.exp(log_amplitude)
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
  let (transfer, normalization, reset) = match stage.filter {
    GainOnly => (Flat, 1.0, false)
    PolesZeros(domain, a0, norm_frequency, zeros, poles) => {
      guard a0.is_finite() && a0 != 0.0 && valid_frequency(norm_frequency) else {
        raise Invalid("invalid poles and zeros normalization")
      }
      guard zeros.all(finite) && poles.all(finite) else {
        raise Invalid("non-finite pole or zero root")
      }
      (
        Roots(domain, zeros, poles),
        a0,
        norm_frequency != reference || stage.gain_frequency != reference,
      )
    }
    Unsupported(name) => raise Invalid("unsupported filter \{name}")
    _ => raise Invalid("unsupported filter")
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
/// order. Each result is the complex output per unit of input. Stage gains and
/// filter normalizations carry the calibration through the full cascade.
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
fn evaluate_channel(
  channel : @model.Channel,
  frequencies : Array[Double],
  motion : @model.Motion,
) -> Array[@model.Value] raise ResponseError {
  guard !channel.stages.is_empty() else {
    raise Invalid("channel has no response stages")
  }
  guard motion == @model.Native else {
    raise Invalid("unsupported motion unit")
  }
  let ordered = channel.stages.copy()
  ordered.sort_by_key(stage => stage.number)
  let mut reference = 0.0
  for index, stage in ordered {
    guard stage.number > 0 &&
      (index == 0 || stage.number != ordered[index - 1].number) else {
      raise Invalid("invalid or duplicate stage \{stage.number}")
    }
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
      let z = stage.transfer.at(frequency) catch {
        Invalid(message) =>
          raise Invalid(
            "stage \{stage.number} at \{frequency} Hz has a \{message}",
          )
      }
      value = multiply(value, {
        re: stage.scale * z.re,
        im: stage.scale * z.im,
      })
      guard finite(value) else {
        raise Invalid(
          "non-finite response at stage \{stage.number}, \{frequency} Hz",
        )
      }
    }
    { frequency, re: value.re, im: value.im, }
  })
}
