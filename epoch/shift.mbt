///|
/// Apply a signed instrument clock correction, in elapsed nanoseconds.
pub fn UtcInstant::shift_ns(
  self : UtcInstant,
  delta : Int64,
) -> Result[UtcInstant, String] {
  let mut whole = self.seconds + delta / 1_000_000_000L
  let mut fraction = self.fraction + (delta % 1_000_000_000L).to_int()
  if fraction < 0 {
    whole -= 1L
    fraction += 1_000_000_000
  } else if fraction >= 1_000_000_000 {
    whole += 1L
    fraction -= 1_000_000_000
  }
  let limit = days_before_year(10000).to_int64() * 86400L +
    leap_midnights.length().to_int64()
  guard whole >= 0L && whole < limit else {
    return Err("clock correction exceeds the UTC calendar range")
  }
  Ok({ seconds: whole, fraction, })
}
