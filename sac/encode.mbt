///|
/// SAC station/channel identifiers and the actual calibration sample rate.
/// Azimuth is clockwise from true north, dip is downward from horizontal.
pub(all) struct Header {
  network : String
  station : String
  location : String
  channel : String
  sample_rate : Double
  azimuth : Double?
  dip : Double?
}

///|
pub(all) struct Encoded {
  data : Bytes
  max_time_error_seconds : Double
}

///|
priv suberror SacError {
  Invalid(String)
}

///|
fn[T] checked(value : Result[T, String]) -> T raise SacError {
  match value {
    Ok(v) => v
    Err(e) => raise Invalid(e)
  }
}

///|
fn put_float(data : FixedArray[Byte], word : Int32, value : Double) -> Unit {
  data.unsafe_write_uint32_le(
    word * 4,
    Float::from_double(value).reinterpret_as_uint(),
  )
}

///|
fn put_int(data : FixedArray[Byte], word : Int32, value : Int32) -> Unit {
  data.unsafe_write_uint32_le(word * 4, value.reinterpret_as_uint())
}

///|
fn put_text(
  data : FixedArray[Byte],
  slot : Int32,
  value : String,
) -> Unit raise SacError {
  guard value.length() <= 8 && value.iter().all(c => c >= ' ' && c <= '~') else {
    raise Invalid(
      "SAC identifier needs at most eight printable ASCII characters: " + value,
    )
  }
  let at = 440 + slot * 8
  for i in 0..<8 {
    data[at + i] = if i < value.length() {
      value.at(i).to_int().to_byte()
    } else {
      b' '
    }
  }
}

///|
/// Write a little-endian SAC v6 evenly sampled time series. Input is SI motion,
/// output is nm, nm/s or nm/s², with IDEP and KUSER0 indicating the quantity.
/// SAC stores binary32 samples and timing. Report the maximum change from the
/// supplied UTC labels, rejecting changes beyond 5% of a sample interval.
pub fn encode(
  header : Header,
  times : Array[String],
  values : Array[Double],
  motion : @model.Motion,
) -> Result[Encoded, String] {
  try {
    let n = values.length()
    guard n > 0 && n <= 536870753 && times.length() == n else {
      raise Invalid(
        "SAC needs equal nonempty time and sample arrays within its size limit",
      )
    }
    guard header.sample_rate.is_finite() && header.sample_rate > 0.0 else {
      raise Invalid("SAC sample rate must be positive and finite")
    }
    let delta = Float::from_double(1.0 / header.sample_rate).to_double()
    guard delta.is_finite() && delta > 0.0 else {
      raise Invalid("SAC sample interval exceeds binary32 range")
    }
    let (idep, unit) = match motion {
      Displacement => (6, "nm")
      Velocity => (7, "nm/s")
      Acceleration => (8, "nm/s^2")
      Native =>
        raise Invalid(
          "SAC export requires displacement, velocity or acceleration",
        )
    }
    let start = checked(@epoch.UtcInstant::parse(times[0]))
    let (year, day, hour, minute, second, nano) = start.to_ordinal()
    let begin = Float::from_double((nano % 1000000).to_double() * 1.0e-9).to_double()
    let begin_error = begin - (nano % 1000000).to_double() * 1.0e-9
    let end = Float::from_double(begin + (n - 1).to_double() * delta).to_double()
    guard end.is_finite() else {
      raise Invalid("SAC end time exceeds binary32 range")
    }
    let data = FixedArray::make(632 + 4 * n, b'\x00')
    for word in 0..<70 {
      put_float(data, word, -12345.0)
    }
    for word in 70..<105 {
      put_int(data, word, -12345)
    }
    for slot in 0..<24 {
      put_text(data, slot, "-12345")
    }
    put_text(data, 2, "")
    let mut max_error = 0.0
    let mut low = 3.4028234663852886e38
    let mut high = -3.4028234663852886e38
    let mut sum = 0.0
    let mut correction = 0.0
    let mut previous = start
    for i, x in values {
      let time = checked(@epoch.UtcInstant::parse(times[i]))
      guard !start.crosses_leap_second(time) else {
        raise Invalid(
          "SAC UTC cannot express an inserted leap second; use CSV for this interval",
        )
      }
      guard i == 0 || time > previous else {
        raise Invalid("SAC sample times must increase")
      }
      previous = time
      let error = (begin_error +
      i.to_double() * delta -
      time.seconds_since(start)).abs()
      guard error <= 0.05 / header.sample_rate else {
        raise Invalid(
          "SAC clock differs by more than 5% of a sample at index \{i}",
        )
      }
      max_error = max_error.max(error)
      let rounded = Float::from_double(x * 1.0e9).to_double()
      guard rounded.is_finite() && (x == 0.0 || rounded != 0.0) else {
        raise Invalid(
          "SAC sample \{i} overflows or underflows binary32 nanometre units",
        )
      }
      low = low.min(rounded)
      high = high.max(rounded)
      // Compensated summation preserves small samples when large values cancel.
      // NPTS times the largest binary32 value is well within Double range.
      let next = sum + rounded
      correction += if sum.abs() >= rounded.abs() {
        sum - next + rounded
      } else {
        rounded - next + sum
      }
      sum = next
      put_float(data, 158 + i, rounded)
    }
    put_float(data, 0, delta)
    put_float(data, 1, low)
    put_float(data, 2, high)
    put_float(data, 5, begin)
    put_float(data, 6, end)
    put_float(data, 56, (sum + correction) / n.to_double())
    for i, value in [year, day, hour, minute, second, nano / 1000000] {
      put_int(data, 70 + i, value)
    }
    put_int(data, 76, 6)
    put_int(data, 79, n)
    put_int(data, 85, 1)
    put_int(data, 86, idep)
    put_int(data, 87, 5)
    put_int(data, 105, 1)
    put_int(data, 107, 1)
    if header.azimuth is Some(azimuth) {
      guard azimuth.is_finite() && azimuth >= 0.0 && azimuth <= 360.0 else {
        raise Invalid("SAC azimuth must be within 0..360 degrees")
      }
      put_float(data, 57, azimuth)
    }
    if header.dip is Some(dip) {
      guard dip.is_finite() && dip >= -90.0 && dip <= 90.0 else {
        raise Invalid("SAC dip must be within -90..90 degrees")
      }
      put_float(data, 58, dip + 90.0)
    }
    put_text(data, 0, header.station)
    put_text(data, 3, header.location)
    put_text(data, 17, unit)
    put_text(data, 20, header.channel)
    put_text(data, 21, header.network)
    Ok({ data: Bytes::from_array(data), max_time_error_seconds: max_error, })
  } catch {
    Invalid(message) => Err(message)
  }
}
