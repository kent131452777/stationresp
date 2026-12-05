///|
/// Ground-motion samples for a single calibrated source, with UTC timestamps
/// in chronological order and physical units determined by the requested motion.
pub(all) struct CalibratedTrace {
  source_id : String
  times : Array[String]
  values : Array[Double]
}

///|
/// Calibrate one continuous trace from a miniSEED 2/3 archive. The UTC window
/// includes `from` and excludes `until`. Selected records can arrive out of
/// order; gaps, overlapping samples and response changes are reported.
pub fn calibrate(
  channels : Array[@station.Channel],
  data : Bytes,
  band : @station.Band,
  source_id? : String,
  from? : String,
  until? : String,
  motion~ : @station.Motion = Velocity,
  taper_fraction~ : Double = 0.05,
) -> Result[CalibratedTrace, String] {
  try {
    let lo = from.map(t => checked(@epoch.UtcInstant::parse(t)))
    let hi = until.map(t => checked(@epoch.UtcInstant::parse(t)))
    let segments = select_segments(data, channels, source_id, lo, hi)
    let first = segments[0]
    let id = first.record.header.source_id
    let mut last = first.last_time
    for s in segments {
      if s.last_time > last {
        last = s.last_time
      }
    }
    let channel = checked(
      @station.select_window(
        channels,
        id,
        first.first_time.to_utc(),
        last.to_utc(),
      ),
    )
    guard channel.sample_rate is Some(expected) &&
      expected.is_finite() &&
      expected > 0.0 else {
      raise Invalid(
        "missing or invalid StationXML channel sample rate for " + id,
      )
    }
    let times : Array[String] = []
    let counts : Array[Double] = []
    for s in segments {
      let rate = s.record.header.rate
      let hz = if rate < 0.0 { -1.0 / rate } else { rate }
      // The miniSEED 2 blockette-100 field is binary32. Compare at its
      // representable precision as well as checking the complete sample grid.
      guard hz.is_finite() && (hz - expected).abs() / expected <= 1.0e-7 else {
        raise Invalid(
          "miniSEED byte \{s.byte_offset} (\{id}): record rate \{hz} Hz disagrees with StationXML rate \{expected} Hz",
        )
      }
      let samples = @wave.samples_f64_range(s.record, s.first, s.end) catch {
        e =>
          raise Invalid(
            "miniSEED byte \{s.byte_offset} (\{id}): " + Show::to_string(e),
          )
      }
      for index, x in samples {
        let t = sample_instant(s.start, rate, s.first + index) catch {
          Invalid(message) =>
            raise Invalid("miniSEED byte \{s.byte_offset} (\{id}): \{message}")
        }
        times.push(t.to_utc())
        counts.push(x)
      }
    }
    let values = checked(
      @station.calibrate_trace(
        channels,
        id,
        times,
        counts,
        band,
        motion~,
        taper_fraction~,
      ),
    )
    Ok({ source_id: id, times, values, })
  } catch {
    Invalid(message) => Err(message)
  }
}
