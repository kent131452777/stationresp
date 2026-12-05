///| Divide observed complex Fourier coefficients by the forward response at

///|
/// the same frequencies. An unobservable frequency has no physical inverse.
pub fn correct_spectrum(
  observed : Array[@model.Value],
  response : Array[@model.Value],
) -> Result[Array[@model.Value], String] {
  guard observed.length() == response.length() else {
    return Err("spectrum and response lengths differ")
  }
  let out : Array[@model.Value] = []
  for i in 0..<observed.length() {
    let x = observed[i]
    let h = response[i]
    guard x.frequency == h.frequency &&
      x.frequency.is_finite() &&
      x.frequency >= 0.0 else {
      return Err(
        "spectrum and response frequencies do not match at bin " + i.to_string(),
      )
    }
    guard x.re.is_finite() &&
      x.im.is_finite() &&
      h.re.is_finite() &&
      h.im.is_finite() else {
      return Err("non-finite complex coefficient at bin " + i.to_string())
    }
    let scale = h.re.abs().max(h.im.abs())
    guard scale > 0.0 else {
      return Err(
        "zero instrument response at " + h.frequency.to_string() + " Hz",
      )
    }
    let u = h.re / scale
    let v = h.im / scale
    let denom = u * u + v * v
    let a = x.re / scale
    let b = x.im / scale
    let re = (a * u + b * v) / denom
    let im = (b * u - a * v) / denom
    guard re.is_finite() && im.is_finite() else {
      return Err(
        "calibrated spectrum outside numeric range at bin " + i.to_string(),
      )
    }
    out.push({ frequency: x.frequency, re, im, })
  }
  Ok(out)
}
