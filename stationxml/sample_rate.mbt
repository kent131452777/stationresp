///|
fn positive_count(e : Element) -> @bigint.BigInt raise ReadError {
  let text = e.value()
  let digits = match text[:] {
    ['+', .. rest] => rest
    rest => rest
  }
  guard !digits.is_empty() && digits.iter().all(c => c.is_ascii_digit()) else {
    raise e.error("expected a positive integer count")
  }
  let n = @string.parse_bigint(digits, radix=10) catch {
    _ => raise e.error("invalid count")
  }
  guard n > 0N else { raise e.error("count must be positive") }
  n
}

///|
/// XML integer counts are unbounded. Round their quotient once to binary64,
/// even when either integer alone would overflow or lose significant digits.
fn ratio_hz(
  e : Element,
  n : @bigint.BigInt,
  d : @bigint.BigInt,
) -> Double raise ReadError {
  if n.bit_length() <= 53 && d.bit_length() <= 53 {
    return n.to_double() / d.to_double()
  }
  let bits = n.bit_length() - d.bit_length()
  guard bits >= -1075 && bits <= 1024 else {
    raise e.error("sample rate outside the finite positive range")
  }
  let below = if bits >= 0 { n < d << bits } else { n << -bits < d }
  let exponent = if below { bits - 1 } else { bits }
  let place = (exponent - 52).max(-1074)
  let (top, bottom) = if place >= 0 {
    (n, d << place)
  } else {
    (n << -place, d)
  }
  let whole = top / bottom
  let twice_remainder = (top - whole * bottom) << 1
  let rounded = if twice_remainder > bottom ||
    (twice_remainder == bottom && (whole & 1N) != 0N) {
    whole + 1N
  } else {
    whole
  }
  let hz = @math.scalbn(rounded.to_double(), place)
  guard hz.is_finite() && hz > 0.0 else {
    raise e.error("sample rate outside the finite positive range")
  }
  hz
}

///|
/// Compare the ratio against the written decimal's rounding interval. This
/// handles a finite decimal sample rate such as 0.000023148 for 2/86400 Hz.
fn agrees_with_decimal(
  e : Element,
  n : @bigint.BigInt,
  d : @bigint.BigInt,
) -> Bool raise ReadError {
  let text = e.value().to_lower()
  let (mantissa, exponent) = match text.split_once("e") {
    None => (text[:], 0)
    Some((m, exp)) => (m, e.integer(exp.to_owned()))
  }
  let decimals = match mantissa.split_once(".") {
    Some((_, fraction)) => fraction.length()
    None => 0
  }
  let digits = mantissa.to_owned().replace(old=".", new="")
  let value = @string.parse_bigint(digits, radix=10) catch {
    _ => raise e.error("invalid decimal rate")
  }
  let place = exponent - decimals
  let power = 10N.pow(@bigint.BigInt::from_int(place.abs()))
  let (top, bottom) = if place < 0 { (n * power, d) } else { (n, d * power) }
  (top - value * bottom).abs() << 1 <= bottom
}

///|
fn channel_rate(channel : Element) -> Double? raise ReadError {
  let scalar = channel.one("SampleRate")
  let nominal = scalar.map(e => e.decimal())
  if nominal is Some(v) && v < 0.0 {
    raise channel.error("SampleRate must be nonnegative")
  }
  guard channel.one("SampleRateRatio") is Some(ratio) else { return nominal }
  ratio.check_fields(["NumberSamples", "NumberSeconds"])
  let samples = positive_count(ratio.required("NumberSamples"))
  let seconds = positive_count(ratio.required("NumberSeconds"))
  let rate = ratio_hz(ratio, samples, seconds)
  if (scalar, nominal) is (Some(field), Some(v)) && v != rate {
    guard v > 0.0 && agrees_with_decimal(field, samples, seconds) else {
      raise ratio.error(
        "SampleRateRatio conflicts with the published SampleRate",
      )
    }
  }
  Some(rate)
}
