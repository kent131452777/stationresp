///|
/// A nanosecond-precision UTC instant in Gregorian years 0001 through 9999.
/// Ordering and elapsed-time arithmetic include the published leap seconds.
#derive(Eq, Compare)
pub struct UtcInstant {
  priv seconds : Int64
  priv fraction : Int32
}

///|
let month_lengths : FixedArray[Int32] = [
  31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31,
]

///|
fn days_before_year(year : Int32) -> Int32 {
  let y = year - 1
  365 * y + y / 4 - y / 100 + y / 400
}

///|
fn days_in_month(year : Int32, month : Int32) -> Int32 {
  if month == 2 && year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) {
    29
  } else {
    month_lengths[month - 1]
  }
}

///|
/// Parse a StationXML timestamp and normalize its explicit time-zone offset.
pub fn UtcInstant::parse(text : String) -> Result[UtcInstant, String] {
  Ok(clock(text)) catch {
    BadTime(s) => Err(s)
  }
}

///|
/// Construct UTC from the one-based day of year and time in a miniSEED header.
pub fn UtcInstant::from_ordinal(
  year : Int32,
  day : Int32,
  hour : Int32,
  minute : Int32,
  second : Int32,
  nanosecond : Int32,
) -> Result[UtcInstant, String] {
  guard year >= 1 && year <= 9999 else {
    return Err("UTC year must be 0001 through 9999")
  }
  let before = days_before_year(year)
  guard day >= 1 && day <= days_before_year(year + 1) - before else {
    return Err("invalid UTC day of year")
  }
  guard hour >= 0 &&
    hour < 24 &&
    minute >= 0 &&
    minute < 60 &&
    second >= 0 &&
    second <= 60 &&
    nanosecond >= 0 &&
    nanosecond < 1000000000 else {
    return Err("invalid UTC time of day")
  }
  let civil = (before + day - 1).to_int64() * 86400L +
    (hour * 3600 + minute * 60 + second.min(59)).to_int64()
  Ok(from_civil(civil, second == 60, nanosecond)) catch {
    BadTime(s) => Err(s)
  }
}

///|
/// Advance by nonnegative elapsed seconds and a fractional part in
/// 0–999,999,999 nanoseconds.
pub fn UtcInstant::offset(
  self : UtcInstant,
  seconds : Int64,
  nanoseconds : Int32,
) -> Result[UtcInstant, String] {
  guard seconds >= 0L && nanoseconds >= 0 && nanoseconds < 1000000000 else {
    return Err("invalid UTC elapsed seconds or fractional nanoseconds")
  }
  let total_fraction = self.fraction + nanoseconds
  let carry = (total_fraction / 1000000000).to_int64()
  let end_exclusive = days_before_year(10000).to_int64() * 86400L +
    leap_midnights.length().to_int64()
  guard seconds < end_exclusive - self.seconds - carry else {
    return Err("sample timestamp exceeds UTC year 9999")
  }
  Ok({
    seconds: self.seconds + seconds + carry,
    fraction: total_fraction % 1000000000,
  })
}

///|
fn padded(value : Int32, width : Int32) -> String {
  value.to_string().pad_start(width, '0')
}

///|
/// Format UTC with nine fractional digits, preserving an inserted second as :60.
pub fn UtcInstant::to_utc(self : UtcInstant) -> String {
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
  let mut day = days - days_before_year(year) + 1
  let mut month = 1
  while day > days_in_month(year, month) {
    day -= days_in_month(year, month)
    month += 1
  }
  let tod = (civil % 86400L).to_int()
  let second = if leap { 60 } else { tod % 60 }
  "\{padded(year, 4)}-\{padded(month, 2)}-\{padded(day, 2)}T\{padded(tod / 3600, 2)}:\{padded(tod / 60 % 60, 2)}:\{padded(second, 2)}.\{padded(self.fraction, 9)}Z"
}
