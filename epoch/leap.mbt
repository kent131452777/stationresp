///|
/// UTC modified Julian days on which new TAI−UTC offsets took effect.
/// Data: IERS Bulletin C 72, https://hpiers.obspm.fr/iers/bul/bulc/Leap_Second.dat
let leap_midnights : FixedArray[Int32] = [
  41499, 41683, 42048, 42413, 42778, 43144, 43509, 43874, 44239, 44786, 45151, 45516,
  46247, 47161, 47892, 48257, 48804, 49169, 49534, 50083, 50630, 51179, 53736, 54832,
  56109, 57204, 57754,
]

///|
fn Stamp::continuous_seconds(self : Stamp) -> Int64 {
  // MJD 0 is 1858-11-17, 678575 days from proleptic Gregorian 0001-01-01.
  let mjd = (self.seconds / 86400L).to_int() - 678575
  let mut lo = 0
  let mut hi = leap_midnights.length()
  while lo < hi {
    let mid = (lo + hi) / 2
    if leap_midnights[mid] <= mjd {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  self.seconds + (lo + self.leap).to_int64()
}

///|
fn known_leap_second(seconds : Int64) -> Bool {
  if (seconds + 1L) % 86400L != 0L {
    return false
  }
  let next_mjd = ((seconds + 1L) / 86400L).to_int() - 678575
  for day in leap_midnights {
    if day == next_mjd {
      return true
    }
  }
  false
}
