///|
/// UTC modified Julian days on which new TAI−UTC offsets took effect.
/// Data: IERS Bulletin C 72, https://hpiers.obspm.fr/iers/bul/bulc/Leap_Second.dat
let leap_midnights : FixedArray[Int32] = [
  41499, 41683, 42048, 42413, 42778, 43144, 43509, 43874, 44239, 44786, 45151, 45516,
  46247, 47161, 47892, 48257, 48804, 49169, 49534, 50083, 50630, 51179, 53736, 54832,
  56109, 57204, 57754,
]

///|
fn leap_midnight(index : Int32) -> Int64 {
  // MJD 0 is 1858-11-17, 678575 days from proleptic Gregorian 0001-01-01.
  (leap_midnights[index] + 678575).to_int64() * 86400L
}

///|
/// Count completed leap seconds by comparing the following midnights in the
/// same coordinate system as the caller (civil or elapsed SI seconds).
fn completed_leaps(seconds : Int64, elapsed~ : Bool) -> Int32 {
  let mut lo = 0
  let mut hi = leap_midnights.length()
  while lo < hi {
    let mid = (lo + hi) / 2
    let midnight = leap_midnight(mid) +
      (if elapsed { (mid + 1).to_int64() } else { 0L })
    if midnight <= seconds {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

///|
/// Civil seconds use 86,400 seconds per day; a leap label shares the preceding
/// 23:59:59 civil second. Store each actual second distinctly on the timeline.
fn from_civil(
  civil : Int64,
  leap : Bool,
  fraction : Int32,
) -> UtcInstant raise ClockError {
  guard civil >= 0L && civil < days_before_year(10000).to_int64() * 86400L else {
    raise BadTime("UTC date outside years 0001 through 9999")
  }
  let completed = completed_leaps(civil, elapsed=false)
  if leap &&
    (
      completed == leap_midnights.length() ||
      civil + 1L != leap_midnight(completed)
    ) {
    raise BadTime("invalid UTC leap second")
  }
  {
    seconds: civil + completed.to_int64() + (if leap { 1L } else { 0L }),
    fraction,
  }
}

///|
fn civil_time(seconds : Int64) -> (Int64, Bool) {
  let completed = completed_leaps(seconds, elapsed=true)
  let civil = seconds - completed.to_int64()
  if completed < leap_midnights.length() && civil == leap_midnight(completed) {
    (civil - 1L, true)
  } else {
    (civil, false)
  }
}
