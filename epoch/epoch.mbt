///|
#derive(Eq, Compare)
priv struct Stamp {
  seconds : Int64
  leap : Int32
  fraction : Int32
}

///|
priv suberror ClockError {
  BadTime(String)
}

///|
fn digits(s : String, pos : Int32, width : Int32) -> Int32 raise ClockError {
  guard pos + width <= s.length() else {
    raise BadTime("incomplete time: " + s)
  }
  let mut n = 0
  for j in 0..<width {
    let ch = s.at(pos + j).to_int() - 48
    guard ch >= 0 && ch <= 9 else { raise BadTime("expected digits in " + s) }
    n = n * 10 + ch
  }
  n
}

///|
fn clock(s : String) -> Stamp raise ClockError {
  let n = s.length()
  guard n >= 10 && s.at(4) == 45 && s.at(7) == 45 else {
    raise BadTime("expected ISO date: " + s)
  }
  let year = digits(s, 0, 4)
  let month = digits(s, 5, 2)
  let day = digits(s, 8, 2)
  let leap_year = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
  let months = [
    31,
    if leap_year {
      29
    } else {
      28
    },
    31,
    30,
    31,
    30,
    31,
    31,
    30,
    31,
    30,
    31,
  ]
  guard year > 0 &&
    month >= 1 &&
    month <= 12 &&
    day >= 1 &&
    day <= months[month - 1] else {
    raise BadTime("invalid calendar date: " + s)
  }
  let y = year - 1
  let mut days = 365 * y + y / 4 - y / 100 + y / 400 + day - 1
  for i in 0..<(month - 1) {
    days += months[i]
  }
  let mut hour = 0
  let mut minute = 0
  let mut second = 0
  let mut frac = 0
  let mut pos = 10
  if pos < n && (s.at(pos) == 84 || s.at(pos) == 116) {
    guard n >= 19 && s.at(13) == 58 && s.at(16) == 58 else {
      raise BadTime("expected hh:mm:ss in " + s)
    }
    hour = digits(s, 11, 2)
    minute = digits(s, 14, 2)
    second = digits(s, 17, 2)
    guard hour <= 24 && minute < 60 && second <= 60 else {
      raise BadTime("invalid clock time: " + s)
    }
    pos = 19
    if pos < n && s.at(pos) == 46 {
      pos += 1
      let start = pos
      let mut scale = 100000000
      while pos < n && s.at(pos) >= 48 && s.at(pos) <= 57 {
        let digit = s.at(pos).to_int() - 48
        guard scale != 0 || digit == 0 else {
          raise BadTime("time exceeds nanosecond precision: " + s)
        }
        frac += digit * scale
        scale /= 10
        pos += 1
      }
      guard pos > start else { raise BadTime("empty fractional second: " + s) }
    }
    guard hour < 24 || (minute == 0 && second == 0 && frac == 0) else {
      raise BadTime("invalid end of day: " + s)
    }
  }
  let mut zone = 0
  if pos < n {
    if s.at(pos) == 90 || s.at(pos) == 122 {
      guard pos + 1 == n else { raise BadTime("trailing time text: " + s) }
    } else {
      guard (s.at(pos) == 43 || s.at(pos) == 45) &&
        pos + 6 == n &&
        s.at(pos + 3) == 58 else {
        raise BadTime("invalid time offset: " + s)
      }
      let h = digits(s, pos + 1, 2)
      let m = digits(s, pos + 4, 2)
      guard h <= 14 && m < 60 && (h != 14 || m == 0) else {
        raise BadTime("invalid time offset: " + s)
      }
      zone = (h * 3600 + m * 60) * (if s.at(pos) == 43 { 1 } else { -1 })
    }
  }
  let seconds = days.to_int64() * 86400L +
    (hour * 3600 + minute * 60 + second.min(59) - zone).to_int64()
  guard second != 60 || known_leap_second(seconds) else {
    raise BadTime("invalid UTC leap second: " + s)
  }
  { seconds, leap: if second == 60 { 1 } else { 0 }, fraction: frac, }
}

///|
/// Compare two ISO civil timestamps as UTC instants, retaining nanoseconds.
pub fn compare_time(a : String, b : String) -> Result[Int32, String] {
  try {
    let x = clock(a)
    let y = clock(b)
    Ok(if x < y { -1 } else if x > y { 1 } else { 0 })
  } catch {
    BadTime(s) => Err(s)
  }
}

///|
/// Dotted network.station.location.channel, including an empty location.
pub fn channel_id(c : @model.Channel) -> String {
  c.network + "." + c.station + "." + c.location + "." + c.channel
}

///|
fn canonical_id(id : String) -> String {
  if id.has_prefix("FDSN:") {
    let p = id[5:].split("_").to_array()
    if p.length() == 6 &&
      p[3].length() == 1 &&
      p[4].length() == 1 &&
      p[5].length() == 1 {
      return p[0].to_owned() +
        "." +
        p[1].to_owned() +
        "." +
        p[2].to_owned() +
        "." +
        p[3].to_owned() +
        p[4].to_owned() +
        p[5].to_owned()
    }
  }
  id
}

///|
fn matches_id(c : @model.Channel, id : String) -> Bool {
  if c.source_id == Some(id) {
    return true
  }
  if id.has_prefix("FDSN:") && c.source_id is Some(_) {
    return false
  }
  channel_id(c) == canonical_id(id)
}

///|
fn interval(c : @model.Channel) -> (Stamp?, Stamp?) raise ClockError {
  let mut start : Stamp? = None
  let mut end : Stamp? = None
  for bounds in c.parents + [c.epoch] {
    if bounds.start is Some(s) {
      let t = clock(s)
      if start is Some(current) {
        if t > current {
          start = Some(t)
        }
      } else {
        start = Some(t)
      }
    }
    if bounds.end is Some(s) {
      let t = clock(s)
      if end is Some(current) {
        if t < current {
          end = Some(t)
        }
      } else {
        end = Some(t)
      }
    }
  }
  if start is Some(a) && end is Some(b) && a > b {
    raise BadTime(
      "inconsistent network, station or channel dates for " + channel_id(c),
    )
  }
  (start, end)
}

///|
/// Select the sole active response at a UTC instant. At a shared handover
/// endpoint select the opening epoch; report other overlaps explicitly.
pub fn select(
  channels : Array[@model.Channel],
  id : String,
  at : String,
) -> Result[@model.Channel, String] {
  try {
    let t = clock(at)
    let matches : Array[(@model.Channel, Stamp?, Stamp?)] = []
    for c in channels {
      if !matches_id(c, id) {
        continue
      }
      let (a, b) = interval(c)
      if a is Some(lo) && t < lo {
        continue
      }
      if b is Some(hi) && t > hi {
        continue
      }
      matches.push((c, a, b))
    }
    if matches.length() == 1 {
      return Ok(matches[0].0)
    }
    if matches.is_empty() {
      return Err("no matching channel epoch for " + id + " at " + at)
    }
    let opening = matches.filter(fn(item) { item.1 == Some(t) })
    if opening.length() == 1 &&
      matches
      .filter(fn(item) { item.1 != Some(t) })
      .every(fn(item) { item.2 == Some(t) }) {
      return Ok(opening[0].0)
    }
    Err("overlapping channel epochs for " + id + " at " + at)
  } catch {
    BadTime(s) => Err(s)
  }
}
