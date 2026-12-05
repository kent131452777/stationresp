///|
priv enum Axis {
  Laplace(Double)
  UnitCircle(Double)
}

///|
const FLOAT_EPSILON : Double = 2.220446049250313e-16

///|
priv struct CompensatedSum {
  mut high : Double
  mut low : Double
}

///|
fn CompensatedSum::add(self : CompensatedSum, term : Double) -> Unit {
  let next = self.high + term
  self.low += if self.high.abs() >= term.abs() {
    self.high - next + term
  } else {
    term - next + self.high
  }
  self.high = next
}

///|
priv struct FirResponse {
  symmetry : @model.Symmetry
  taps : Array[Double]
  rate : Double
  correction : Double
  divisor : Double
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
/// Reduce in turns before multiplying by 2π. Quarter cycles then use the
/// exact Cartesian axes, and neighboring frequencies retain their small offset.
fn phasor(turns : Double) -> @model.Cpx {
  let cycle = turns % 1.0
  let quadrant = (4.0 * cycle + 0.5).to_int()
  let z = cis(TAU * (cycle - 0.25 * quadrant.to_double()))
  match quadrant {
    1 => { re: -z.im, im: z.re, }
    2 => { re: -z.re, im: -z.im, }
    3 => { re: z.im, im: -z.re, }
    _ => z
  }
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
      let forward = phasor(cycles)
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
fn polynomial(
  coefficients : Array[Double],
  point : @model.Cpx,
  digital~ : Bool = false,
) -> @model.Cpx {
  if digital && (point.re == 0 || point.im == 0) {
    let quadrant = if point.im == 1 {
      1
    } else if point.re == -1 {
      2
    } else if point.im == -1 {
      3
    } else {
      0
    }
    let real : CompensatedSum = { high: 0, low: 0, }
    let imag : CompensatedSum = { high: 0, low: 0, }
    for i, coefficient in coefficients {
      match ((i & 3) * quadrant) & 3 {
        0 => real.add(coefficient)
        1 => imag.add(coefficient)
        2 => real.add(-coefficient)
        _ => imag.add(-coefficient)
      }
    }
    return { re: real.high + real.low, im: imag.high + imag.low, }
  }
  let mut re = 0.0
  let mut im = 0.0
  for i = coefficients.length() - 1; i >= 0; i = i - 1 {
    let next_re = re * point.re - im * point.im + coefficients[i]
    im = re * point.im + im * point.re
    re = next_re
  }
  if digital {
    // Componentwise roundoff in complex Horner evaluation on |z|=1.
    // The scale is local to these taps and independent of instrument gain.
    let norm = coefficients.fold(init=0.0, (sum, x) => sum + x.abs())
    let roundoff = 4.0 *
      FLOAT_EPSILON *
      coefficients.length().to_double() *
      norm
    if roundoff.is_finite() && @math.hypot(re, im) <= roundoff {
      return { re: 0, im: 0, }
    }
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
    return FirTaps({
      symmetry,
      taps,
      rate: d.input_rate,
      correction: 0,
      divisor: 1,
    })
  }
  // evalresp checks the DC sum only for a full list of taps, before detecting
  // exact mirror symmetry. Pre-normalized partial lists retain their scale.
  let sum = taps.fold(init=0.0, (acc, tap) => acc + tap)
  guard sum.is_finite() else { raise Invalid("non-finite FIR coefficient sum") }
  let divisor = if sum < 0.98 || sum > 1.02 {
    let total_abs = taps.fold(init=0.0, (acc, tap) => acc + tap.abs())
    let roundoff = total_abs * (FLOAT_EPSILON * taps.length().to_double())
    // A high-pass filter has no DC gain to normalize. Its stated stage gain
    // anchors the response at the recorded calibration frequency instead.
    if sum.abs() <= roundoff {
      let at_gain = polynomial(
        taps,
        UnitCircle(d.input_rate).point(stage.gain_frequency, inverse_z=true),
        digital=true,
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
  } else {
    1.0
  }
  // Keep the original taps. Dividing individual coefficients before evaluating
  // can spoil an exact cancellation even at DC or Nyquist.
  let length = taps.length()
  for i in 0..<(length / 2) {
    if taps[i] != taps[length - 1 - i] {
      return FirTaps({
        symmetry: @model.Asymmetric,
        taps,
        rate: d.input_rate,
        correction: d.correction,
        divisor,
      })
    }
  }
  let symmetry = if length % 2 == 0 { @model.Even } else { @model.Odd }
  FirTaps({
    symmetry,
    taps: taps[:(length + 1) / 2].to_owned(),
    rate: d.input_rate,
    correction: 0,
    divisor,
  })
}

///|
fn FirResponse::at(self : FirResponse, frequency : Double) -> @model.Cpx {
  let taps = self.taps
  if self.symmetry == @model.Asymmetric {
    let raw = polynomial(
      taps,
      UnitCircle(self.rate).point(frequency, inverse_z=true),
      digital=true,
    )
    return multiply(
      { re: raw.re / self.divisor, im: raw.im / self.divisor, },
      cis(TAU * frequency * self.correction),
    )
  }
  // Symmetric SEED-style responses have their linear sample delay removed.
  // Odd-length filters have a center tap, even-length filters a half-sample center.
  let odd = self.symmetry == @model.Odd
  let last = taps.length() - 1
  let count = if odd { last } else { taps.length() }
  let offset = if odd { 0.0 } else { 0.5 }
  // Half-integer lags recur after two sample-rate periods.
  let turns = frequency % (2.0 * self.rate) / self.rate
  let total : CompensatedSum = {
    high: if odd {
      taps[last]
    } else {
      0.0
    },
    low: 0.0,
  }
  let mut uncertainty = 0.0
  for i in 0..<count {
    let lag = (last - i).to_double() + offset
    let z = phasor(turns * lag)
    let term = 2.0 * (taps[i] * z.re)
    total.add(term)
    if z.re != 0 && z.im != 0 {
      uncertainty += 4.0 * FLOAT_EPSILON * (1.0 + lag) * taps[i].abs()
    }
  }
  let amplitude = total.high + total.low
  if uncertainty.is_finite() && amplitude.abs() <= uncertainty {
    return { re: 0, im: 0, }
  }
  { re: amplitude / self.divisor, im: 0, }
}
