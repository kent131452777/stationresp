///|
/// Four cosine-prefilter corners in Hz, in ascending order.
#derive(Debug, Eq)
pub(all) struct Band {
  low_stop : Double
  low_pass : Double
  high_pass : Double
  high_stop : Double
}

///|
fn weight(b : Band, f : Double) -> Double {
  if f <= b.low_stop || f >= b.high_stop {
    return 0.0
  }
  if f < b.low_pass {
    return (
        1.0 - @math.cos(@math.PI * (f - b.low_stop) / (b.low_pass - b.low_stop))
      ) *
      0.5
  }
  if f > b.high_pass {
    return (
        1.0 +
        @math.cos(@math.PI * (f - b.high_pass) / (b.high_stop - b.high_pass))
      ) *
      0.5
  }
  1.0
}

///|
/// In-place radix-2 transform. Only power-of-two work buffers reach here.
fn fft(re : Array[Double], im : Array[Double], inverse : Bool) -> Unit {
  let n = re.length()
  let mut j = 0
  for i in 1..<n {
    let mut bit = n >> 1
    while (j & bit) != 0 {
      j = j ^ bit
      bit = bit >> 1
    }
    j = j ^ bit
    if i < j {
      let r = re[i]
      let t = im[i]
      re[i] = re[j]
      im[i] = im[j]
      re[j] = r
      im[j] = t
    }
  }
  let mut size = 2
  while size <= n {
    let half = size / 2
    let direction = if inverse { 1.0 } else { -1.0 }
    // Each angle is shared across all blocks in this stage.
    for k in 0..<half {
      let angle = direction * 2.0 * @math.PI * k.to_double() / size.to_double()
      let wr = @math.cos(angle)
      let wi = @math.sin(angle)
      let mut i = k
      while i < n {
        let p = i + half
        let tr = wr * re[p] - wi * im[p]
        let ti = wr * im[p] + wi * re[p]
        re[p] = re[i] - tr
        im[p] = im[i] - ti
        re[i] += tr
        im[i] += ti
        i += size
      }
    }
    size *= 2
  }
  if inverse {
    for i in 0..<n {
      re[i] /= n.to_double()
      im[i] /= n.to_double()
    }
  }
}

///| Remove instrument response from a contiguous, uniformly sampled real

///| record. Demean, cosine taper at both ends, pad to at least twice its

///|
/// length, invert within `band`, and return the original sample count.
pub fn calibrate(
  counts : Array[Double],
  sample_rate : Double,
  band : Band,
  response : (Array[Double]) -> Result[Array[@model.Value], String],
  taper_fraction~ : Double = 0.05,
) -> Result[Array[Double], String] {
  let n = counts.length()
  guard n >= 2 && n <= 268435456 else {
    return Err(
      "trace length must fit a padded radix-2 transform and include at least two samples",
    )
  }
  guard sample_rate.is_finite() &&
    sample_rate > 0.0 &&
    0.0 <= band.low_stop &&
    band.low_stop < band.low_pass &&
    band.low_pass <= band.high_pass &&
    band.high_pass < band.high_stop &&
    band.high_stop <= sample_rate / 2.0 else {
    return Err(
      "four band corners must satisfy 0 <= f1 < f2 <= f3 < f4 <= Nyquist",
    )
  }
  guard taper_fraction >= 0.0 && taper_fraction <= 0.5 else {
    return Err("taper fraction must be between 0 and 0.5 per end")
  }
  let mut nfft = 1
  while nfft < 2 * n {
    nfft *= 2
  }
  let re = Array::make(nfft, 0.0)
  let im = Array::make(nfft, 0.0)
  let mut mean = 0.0
  for x in counts {
    guard x.is_finite() else { return Err("non-finite waveform sample") }
    mean += x / n.to_double()
  }
  let edge = (taper_fraction * (n - 1).to_double()).to_int()
  for i in 0..<n {
    let d = i.min(n - 1 - i)
    let w = if d < edge {
      0.5 * (1.0 - @math.cos(@math.PI * d.to_double() / edge.to_double()))
    } else {
      1.0
    }
    re[i] = (counts[i] - mean) * w
  }
  fft(re, im, false)
  let bins : Array[Int32] = []
  let input : Array[@model.Value] = []
  for k in 1..<(nfft / 2) {
    let f = k.to_double() * sample_rate / nfft.to_double()
    let w = weight(band, f)
    if w > 0.0 {
      bins.push(k)
      input.push({ frequency: f, re: re[k] * w, im: im[k] * w, })
    }
  }
  guard !bins.is_empty() else {
    return Err("no Fourier bins in the selected band for this trace length")
  }
  let h = match response(input.map(fn(x) { x.frequency })) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  let ground = match @spectrum.correct_spectrum(input, h) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  for i in 0..<nfft {
    re[i] = 0.0
    im[i] = 0.0
  }
  for i in 0..<bins.length() {
    let k = bins[i]
    re[k] = ground[i].re
    im[k] = ground[i].im
    re[nfft - k] = ground[i].re
    im[nfft - k] = -ground[i].im
  }
  fft(re, im, true)
  let out = Array::makei(n, fn(i) { re[i] })
  guard out.every(fn(x) { x.is_finite() }) else {
    return Err("calibrated trace outside numeric range")
  }
  Ok(out)
}
