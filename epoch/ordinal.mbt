///|
/// UTC year, one-based day of year, hour, minute, second and nanosecond.
pub fn UtcInstant::to_ordinal(
  self : UtcInstant,
) -> (Int32, Int32, Int32, Int32, Int32, Int32) {
  let (civil, leap) = civil_time(self.seconds)
  let days = (civil / 86400L).to_int()
  let mut year = 1
  let mut hi = 10000
  while year + 1 < hi {
    let mid = (year + hi) / 2
    if days_before_year(mid) <= days {
      year = mid
    } else {
      hi = mid
    }
  }
  let tod = (civil % 86400L).to_int()
  (
    year,
    days - days_before_year(year) + 1,
    tod / 3600,
    tod / 60 % 60,
    if leap {
      60
    } else {
      tod % 60
    },
    self.fraction,
  )
}

///|
/// Elapsed seconds, including inserted UTC seconds. Subtraction precedes conversion.
pub fn UtcInstant::seconds_since(
  self : UtcInstant,
  earlier : UtcInstant,
) -> Double {
  (self.seconds - earlier.seconds).to_double() +
  (self.fraction - earlier.fraction).to_double() * 1.0e-9
}

///|
/// Whether either endpoint is an inserted second or the interval crosses one.
pub fn UtcInstant::crosses_leap_second(
  self : UtcInstant,
  other : UtcInstant,
) -> Bool {
  let (a, a_leap) = civil_time(self.seconds)
  let (b, b_leap) = civil_time(other.seconds)
  a_leap || b_leap || self.seconds - a != other.seconds - b
}
