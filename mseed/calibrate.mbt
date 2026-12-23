///|
/// Ground-motion samples for a single calibrated source, with UTC timestamps
/// in chronological order and physical units determined by the requested motion.
pub(all) struct CalibratedTrace {
  source_id : String
  times : Array[String]
  values : Array[Double]
}

///|
priv struct RecordedTrace {
  source_id : String
  channel : @station.Channel
  rate : Double
  times : Array[@epoch.UtcInstant]
  counts : Array[Double]
}

///|
fn last_sample(segments : Array[Segment]) -> @epoch.UtcInstant {
  let mut last = segments[0].last_time
  for s in segments {
    if s.last_time > last {
      last = s.last_time
    }
  }
  last
}

///|
fn decode_trace(
  channels : Array[@station.Channel],
  segments : Array[Segment],
  recorded_unit : String,
) -> RecordedTrace raise ArchiveError {
  let first = segments[0]
  let id = single_source(segments)
  let channel = checked(
    @station.select_window(
      channels,
      id,
      first.first_time.to_utc(),
      last_sample(segments).to_utc(),
    ),
  )
  checked(@station.check_recorded_unit(channel, recorded_unit))
  guard channel.sample_rate is Some(expected) &&
    expected.is_finite() &&
    expected > 0.0 else {
    raise Invalid("missing or invalid StationXML channel sample rate for " + id)
  }
  let times : Array[@epoch.UtcInstant] = []
  let counts : Array[Double] = []
  let fft_hz = frequency(first.record.header.rate)
  for record_index, s in segments {
    let rate = s.record.header.rate
    let hz = frequency(rate)
    // StationXML may express a nominal rate more precisely than a legacy
    // binary32 blockette 100. Physical sample times still use the header.
    guard hz.is_finite() && (hz - expected).abs() / expected <= 1.0e-7 else {
      raise Invalid(
        "miniSEED byte \{s.byte_offset} (\{id}): record rate \{hz} Hz disagrees with StationXML rate \{expected} Hz",
      )
    }
    if record_index > 0 {
      guard same_frequency(hz, fft_hz) else {
        raise Invalid(
          "miniSEED byte \{s.byte_offset} (\{id}): sample rate changes from \{fft_hz} to \{hz} Hz",
        )
      }
      check_boundary(segments[record_index - 1], s)
    }
    let samples = @wave.samples_f64_range(s.record, s.first, s.end) catch {
      e =>
        raise Invalid(
          "miniSEED byte \{s.byte_offset} (\{id}): " + Show::to_string(e),
        )
    }
    let mut previous = s.first_time
    for index, x in samples {
      let t = if index == 0 {
        s.first_time
      } else {
        sample_instant(s.start, rate, s.first + index) catch {
          Invalid(message) =>
            raise Invalid("miniSEED byte \{s.byte_offset} (\{id}): \{message}")
        }
      }
      if index > 0 && t <= previous {
        raise Invalid(
          "miniSEED byte \{s.byte_offset} (\{id}): duplicate timestamp at record sample \{s.first + index}",
        )
      }
      previous = t
      times.push(t)
      counts.push(x)
    }
  }
  { source_id: id, channel, rate: fft_hz, times, counts, }
}

///|
fn RecordedTrace::calibrate(
  self : RecordedTrace,
  band : @station.Band,
  motion : @station.Motion,
  taper_fraction : Double,
) -> Array[Double] raise ArchiveError {
  checked(
    @trace.calibrate(
      self.counts,
      self.rate,
      band,
      fn(fs) { @station.evaluate(self.channel, fs, motion~) },
      taper_fraction~,
    ),
  )
}

///|
/// Calibrate one continuous trace from a miniSEED 2/3 archive. The UTC window
/// includes `from` and excludes `until`. Each record provides its UTC start and
/// sampling interval. The FFT uses the first selected record's frequency.
/// Record boundaries are checked at their timestamp precision. Gaps, overlaps
/// and changes of rate or response are reported before calibration.
/// Numeric samples default to counts. For analog recordings, set
/// `recorded_unit` to the output unit stated in StationXML.
/// Positive `context_seconds` uses real data before/after both UTC bounds for
/// calibration, then returns only the original window. Full context is required.
/// Each buffer in `extra_inputs` must contain complete records. All inputs share one timeline.
pub fn calibrate(
  channels : Array[@station.Channel],
  data : Bytes,
  band : @station.Band,
  source_id? : String,
  from? : String,
  until? : String,
  context_seconds~ : Double = 0.0,
  motion~ : @station.Motion = Velocity,
  taper_fraction~ : Double = 0.05,
  recorded_unit~ : String = "counts",
  extra_inputs~ : Array[Bytes] = [],
) -> Result[CalibratedTrace, String] {
  try {
    let window = EventWindow::new(from, until, context_seconds)
    let streams = select_segments(
      extra_inputs~,
      data,
      channels,
      [source_id],
      window.from,
      window.until,
    )
    let trace = decode_trace(channels, streams[0].segments, recorded_unit)
    window.check_coverage(trace, streams[0].segments)
    let (first, end) = window.indexes(trace.times)
    let values = trace.calibrate(band, motion, taper_fraction)
    Ok({
      source_id: trace.source_id,
      times: trace.times[first:end].map(t => t.to_utc()),
      values: values[first:end].to_owned(),
    })
  } catch {
    Invalid(message) => Err(message)
  }
}
