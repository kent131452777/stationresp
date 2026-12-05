///|
priv enum Axis {
  Laplace(Double)
  UnitCircle(Double)
}

///|
fn axis_for(
  domain : @model.Domain,
  decimation : @model.Decimation?,
) -> Axis raise ResponseError {
  match domain {
    LaplaceHertz => Laplace(1.0)
    LaplaceRadians => Laplace(TAU)
    ZTransform => {
      guard decimation is Some(d) else {
        raise Invalid("digital filter needs a decimation input sample rate")
      }
      UnitCircle(d.input_rate)
    }
  }
}

///|
fn cis(phase : Double) -> @model.Cpx {
  { re: @math.cos(phase), im: @math.sin(phase), }
}

///|
fn Axis::point(
  self : Axis,
  frequency : Double,
  inverse_z~ : Bool = false,
) -> @model.Cpx {
  match self {
    Laplace(scale) => { re: 0, im: scale * frequency, }
    UnitCircle(rate) => {
      let cycles = frequency % rate / rate
      let forward : @model.Cpx = match cycles {
        0.0 => { re: 1, im: 0, }
        0.25 => { re: 0, im: 1, }
        0.5 => { re: -1, im: 0, }
        0.75 => { re: 0, im: -1, }
        _ => cis(TAU * cycles)
      }
      if inverse_z {
        { re: forward.re, im: -forward.im, }
      } else {
        forward
      }
    }
  }
}

///|
/// Coefficients are ordered from constant to highest power. Horner evaluation
/// needs one complex multiply per tap at the already-computed point.
fn polynomial(coefficients : Array[Double], point : @model.Cpx) -> @model.Cpx {
  let mut re = 0.0
  let mut im = 0.0
  for i = coefficients.length() - 1; i >= 0; i = i - 1 {
    let next_re = re * point.re - im * point.im + coefficients[i]
    im = re * point.im + im * point.re
    re = next_re
  }
  { re, im, }
}

///|
fn divide(
  numerator : @model.Cpx,
  denominator : @model.Cpx,
) -> @model.Cpx raise ResponseError {
  let scale = denominator.re.abs().max(denominator.im.abs())
  guard scale > 0.0 else { raise Invalid("zero denominator") }
  let br = denominator.re / scale
  let bi = denominator.im / scale
  let ar = numerator.re / scale
  let ai = numerator.im / scale
  let squared = br * br + bi * bi
  { re: (ar * br + ai * bi) / squared, im: (ai * br - ar * bi) / squared, }
}

///|
fn prepare_fir(
  symmetry : @model.Symmetry,
  taps : Array[Double],
  stage : @model.Stage,
) -> Transfer raise ResponseError {
  if taps.is_empty() {
    return Flat
  }
  guard stage.decimation is Some(d) else {
    raise Invalid("FIR needs a decimation input sample rate")
  }
  guard taps.all(x => x.is_finite()) else {
    raise Invalid("non-finite FIR coefficient")
  }
  if symmetry != @model.Asymmetric {
    return FirTaps(symmetry, taps, d.input_rate, 0)
  }
  // evalresp checks the DC sum only for a full list of taps, before detecting
  // exact mirror symmetry. Pre-normalized partial lists retain their scale.
  let sum = taps.fold(init=0.0, (acc, tap) => acc + tap)
  guard sum.is_finite() else { raise Invalid("non-finite FIR coefficient sum") }
  let normalized = if sum < 0.98 || sum > 1.02 {
    let total_abs = taps.fold(init=0.0, (acc, tap) => acc + tap.abs())
    let roundoff = total_abs *
      (2.220446049250313e-16 * taps.length().to_double())
    // A high-pass filter has no DC gain to normalize. Its stated stage gain
    // anchors the response at the recorded calibration frequency instead.
    let divisor = if sum.abs() <= roundoff {
      let at_gain = polynomial(
        taps,
        UnitCircle(d.input_rate).point(stage.gain_frequency, inverse_z=true),
      )
      let amplitude = @math.hypot(at_gain.re, at_gain.im)
      guard amplitude.is_finite() && amplitude > roundoff else {
        raise Invalid(
          "FIR has zero response at gain frequency \{stage.gain_frequency} Hz",
        )
      }
      amplitude
    } else {
      sum
    }
    taps.map(tap => tap / divisor)
  } else {
    taps
  }
  let length = normalized.length()
  for i in 0..<(length / 2) {
    if normalized[i] != normalized[length - 1 - i] {
      return FirTaps(@model.Asymmetric, normalized, d.input_rate, d.correction)
    }
  }
  let symmetry = if length % 2 == 0 { @model.Even } else { @model.Odd }
  FirTaps(symmetry, normalized[:(length + 1) / 2].to_owned(), d.input_rate, 0.0)
}

///|
fn fir_response(
  symmetry : @model.Symmetry,
  taps : Array[Double],
  rate : Double,
  correction : Double,
  frequency : Double,
) -> @model.Cpx {
  let omega = TAU * frequency
  if symmetry == @model.Asymmetric {
    let raw = polynomial(
      taps,
      UnitCircle(rate).point(frequency, inverse_z=true),
    )
    return multiply(raw, cis(omega * correction))
  }
  // Symmetric SEED-style responses have their linear sample delay removed.
  // Odd-length filters have a center tap, even-length filters a half-sample center.
  let odd = symmetry == @model.Odd
  let last = taps.length() - 1
  let count = if odd { last } else { taps.length() }
  let offset = if odd { 0.0 } else { 0.5 }
  let theta = omega / rate
  let mut side = 0.0
  for i in 0..<count {
    side += taps[i] * @math.cos(theta * ((last - i).to_double() + offset))
  }
  { re: 2.0 * side + (if odd { taps[last] } else { 0.0 }), im: 0.0, }
}
