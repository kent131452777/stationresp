///|
/// Calibrated geographic motion. Up is positive upward and north is true
/// north. Each row carries the actual UTC of the first NSLC in lexical order.
pub(all) struct ZneTrace {
  times : Array[String]
  up : Array[Double]
  north : Array[Double]
  east : Array[Double]
}

///|
fn clip_segments(
  segments : Array[Segment],
  lo : @epoch.UtcInstant?,
  hi : @epoch.UtcInstant?,
) -> Array[Segment] raise ArchiveError {
  let out : Array[Segment] = []
  for s in segments {
    if (lo is Some(t) && s.last_time < t) ||
      (hi is Some(t) && s.first_time >= t) {
      continue
    }
    let first = if lo is Some(t) && s.first_time < t {
      lower_bound(s.start, s.record, t)
    } else {
      s.first
    }
    let end = if hi is Some(t) && s.last_time >= t {
      lower_bound(s.start, s.record, t)
    } else {
      s.end
    }
    if first == s.first && end == s.end {
      out.push(s)
    } else if first < end {
      let rate = s.record.header.rate
      out.push({
        ..s,
        first,
        end,
        first_time: sample_instant(s.start, rate, first),
        last_time: sample_instant(s.start, rate, end - 1),
      })
    }
  }
  guard !out.is_empty() else {
    raise Invalid("the three waveform streams have no common sample overlap")
  }
  // Clipping can give two overlapping records the same starting sample.
  out.sort_by_key(s => s.first_time)
  out
}

///|
fn clock_tolerance_ns(rate : Double) -> Double {
  (5.0e7 / rate).min(2000.0)
}

///|
fn common_segments(
  streams : Array[Array[Segment]],
  mixed_rates~ : Bool = false,
) -> Array[Array[Segment]] raise ArchiveError {
  let mut latest = streams[0][0]
  let mut earliest_end = last_sample(streams[0])
  for stream in streams[1:] {
    if stream[0].first_time > latest.first_time {
      latest = stream[0]
    }
    let end = last_sample(stream)
    if end < earliest_end {
      earliest_end = end
    }
  }
  guard latest.first_time < earliest_end else {
    raise Invalid(
      "the three waveform streams need at least two samples of overlap",
    )
  }
  // Before the archive is split, its last sample may have a different
  // rate from its first. Keep the widest admissible pair of clock offsets
  // here. The actual per-group bounds and sample checks run afterwards.
  let (from, until) = if mixed_rates {
    (
      latest.first_time.shift_ns(-4000L).to_option(),
      earliest_end.shift_ns(4001L).to_option(),
    )
  } else {
    zne_bounds(latest, earliest_end)
  }
  streams.map(stream => clip_segments(stream, from, until))
}

///|
fn zne_bounds(
  latest : Segment,
  earliest_end : @epoch.UtcInstant,
) -> (@epoch.UtcInstant?, @epoch.UtcInstant?) {
  // Two valid clocks may lie on opposite sides of the reference. Retain
  // both endpoints as candidates, then test every sample against the actual
  // reference clock using a *single* tolerance. Round only this search
  // margin to the nearest nanosecond: a binary32 rate can be just above an
  // integer tolerance at the reference rate. Adjacent samples are much
  // farther apart than this one-tenth-interval search margin.
  let both = 2.0 * clock_tolerance_ns(frequency(latest.record.header.rate))
  let margin = (both + 0.5).to_int64()
  let from = latest.first_time.shift_ns(-margin).to_option()
  let until = earliest_end.shift_ns(margin + 1L).to_option()
  (from, until)
}

///|
fn shared_selection(
  selections : Array[ArchiveSelection],
  channels : Array[@station.Channel],
) -> Array[Array[Segment]] raise ArchiveError {
  let mut streams = selections.map(s => s.segments)
  let mut removed = true
  while removed {
    streams = common_segments(streams)
    removed = false
    let mut ambiguity : String? = None
    for i, stream in streams {
      let selection = selections[i]
      let active = stream.filter(s => {
        selection.owns(channels, s, true) catch {
          Invalid(message) => {
            ambiguity = Some(message)
            true
          }
        }
      })
      guard !active.is_empty() else {
        raise Invalid(
          "no matching waveform source for " +
          selection.wanted.unwrap() +
          " in the common window",
        )
      }
      if active.length() != stream.length() {
        streams[i] = active
        removed = true
      }
    }
    // A recorder may have moved at an epoch boundary. Removing its old
    // records can narrow common coverage again. Each retry discards records.
    if !removed && ambiguity is Some(message) {
      raise Invalid(message)
    }
  }
  streams
}

///|
fn orientation(
  inventory : Array[@station.OrientedChannel],
  c : @station.Channel,
) -> (Double, Double) raise ArchiveError {
  let id = @station.channel_id(c)
  let entries = inventory.filter(entry => entry.channel == c)
  guard entries is [entry] else {
    raise Invalid("missing or ambiguous orientation for channel epoch " + id)
  }
  guard entry.dip is Some(dip) else { raise Invalid("missing dip for " + id) }
  match entry.azimuth {
    Some(azimuth) => (azimuth, dip)
    None if dip.abs() == 90.0 => (0.0, dip)
    None => raise Invalid("missing azimuth for nonvertical channel " + id)
  }
}

///|
fn check_component_clock(
  reference : RecordedTrace,
  other : RecordedTrace,
) -> Unit raise ArchiveError {
  guard reference.times.length() == other.times.length() else {
    raise Invalid(
      "gap or clock offset on the common sample grid: \{reference.source_id} has \{reference.times.length()} samples, \{other.source_id} has \{other.times.length()}",
    )
  }
  let tolerance = clock_tolerance_ns(reference.rate).to_int()
  for i, t in reference.times {
    let actual = other.times[i]
    if actual != t {
      let (lo, hi) = if actual < t { (actual, t) } else { (t, actual) }
      if lo.offset(0L, tolerance) is Ok(limit) && hi > limit {
        raise Invalid(
          "component clock offset at sample \{i}: \{reference.source_id} at \{t.to_utc()}, \{other.source_id} at \{actual.to_utc()}",
        )
      }
    }
  }
}

///|
/// Calibrate three explicit channel selectors from one station and location.
/// The half-open UTC window is intersected with all three actual sample grids
/// before demeaning, tapering or response removal. Each axis is corrected to
/// the requested SI motion and then rotated using its active StationXML
/// azimuth and dip. Gaps and incompatible clocks or responses are errors.
fn calibrated_zne(
  inventory : Array[@station.OrientedChannel],
  data : Bytes,
  sources : Array[String],
  band : @station.Band,
  from? : String,
  until? : String,
  context_seconds~ : Double = 0.0,
  motion~ : @station.Motion = Velocity,
  taper_fraction~ : Double = 0.05,
  recorded_unit~ : String = "counts",
  extra_inputs~ : Array[Bytes] = [],
) -> Result[(ZneTrace, @station.Channel, Double), String] {
  try {
    let (channels, window, selections) = zne_input(
      extra_inputs~,
      inventory,
      data,
      sources,
      from,
      until,
      context_seconds,
      motion,
    )
    let clipped = shared_selection(selections, channels)
    Ok(
      calibrate_zne_window(
        inventory, channels, clipped, sources, band, window, motion, taper_fraction,
        recorded_unit,
      ),
    )
  } catch {
    Invalid(message) => Err(message)
  }
}

///|
fn zne_input(
  inventory : Array[@station.OrientedChannel],
  data : Bytes,
  sources : Array[String],
  from : String?,
  until : String?,
  context_seconds : Double,
  motion : @station.Motion,
  ownership~ : OwnerResolution = CommonWindow,
  extra_inputs~ : Array[Bytes] = [],
) -> (Array[@station.Channel], EventWindow, Array[ArchiveSelection]) raise ArchiveError {
  guard sources.length() == 3 && sources.every(s => !s.trim().is_empty()) else {
    raise Invalid("ZNE calibration requires three explicit source IDs")
  }
  guard motion != Native else {
    raise Invalid(
      "ZNE motion must be displacement, velocity or acceleration in SI units",
    )
  }
  let window = EventWindow::new(from, until, context_seconds)
  let channels = inventory.map(entry => entry.channel)
  let selections = select_segments(
    extra_inputs~,
    data,
    channels,
    sources.map(s => Some(s)),
    window.from,
    window.until,
    ownership~,
  )
  (channels, window, selections)
}

///|
// Compare the actual record rates on every shared slice. Two different
// binary64 frequencies can both round to the same initial binary32 rate.
// Sample counts, not record indexes, align differently packetized axes.
fn check_component_rates(
  a : Array[Segment],
  b : Array[Segment],
) -> Unit raise ArchiveError {
  let mut i = 0
  let mut j = 0
  let mut a_end = a[0].end - a[0].first
  let mut b_end = b[0].end - b[0].first
  while i < a.length() && j < b.length() {
    let x = frequency(a[i].record.header.rate)
    let y = frequency(b[j].record.header.rate)
    guard same_frequency(x, y) else {
      raise Invalid(
        "component sample rates differ: \{x} and \{y} Hz at miniSEED bytes \{a[i].byte_offset} and \{b[j].byte_offset}",
      )
    }
    let stop = a_end.min(b_end)
    if a_end == stop {
      i += 1
      if i < a.length() {
        a_end += a[i].end - a[i].first
      }
    }
    if b_end == stop {
      j += 1
      if j < b.length() {
        b_end += b[j].end - b[j].first
      }
    }
  }
}

///|
// Only samples in this one continuous intersection reach the signal processing.
fn calibrate_zne_window(
  inventory : Array[@station.OrientedChannel],
  channels : Array[@station.Channel],
  clipped : Array[Array[Segment]],
  sources : Array[String],
  band : @station.Band,
  window : EventWindow,
  motion : @station.Motion,
  taper_fraction : Double,
  recorded_unit : String,
) -> (ZneTrace, @station.Channel, Double) raise ArchiveError {
  let traces : Array[RecordedTrace] = []
  for i, segments in clipped {
    let trace = decode_trace(channels, segments, recorded_unit)
    if sources[i] != trace.source_id &&
      sources[i] != @station.channel_id(trace.channel) {
      raise Invalid(
        "selected source \{sources[i]} does not own \{trace.source_id} throughout the common window",
      )
    }
    window.check_coverage(trace, segments)
    for previous in clipped[:i] {
      check_component_rates(previous, segments)
    }
    traces.push(trace)
  }
  traces.sort_by_key(t => @station.channel_id(t.channel))
  let reference = traces[0]
  guard reference.times.length() >= 2 else {
    raise Invalid(
      "the three waveform streams need at least two samples of overlap",
    )
  }
  for i in 1..<3 {
    let other = traces[i]
    guard reference.channel.network == other.channel.network &&
      reference.channel.station == other.channel.station &&
      reference.channel.location == other.channel.location else {
      raise Invalid(
        "the components must share one network, station and location",
      )
    }
    for previous in traces[:i] {
      if other.channel.channel == previous.channel.channel ||
        other.source_id == previous.source_id {
        raise Invalid(
          "ZNE calibration requires three distinct waveform channels",
        )
      }
    }
    check_component_clock(reference, other)
  }
  let (first, end) = window.indexes(reference.times)
  let axes = traces.map(t => orientation(inventory, t.channel))
  let rotation = checked(@rotation.Rotation::new(axes[0], axes[1], axes[2]))
  let corrected = traces.map(t => {
    t.calibrate(band, motion, taper_fraction) catch {
      Invalid(message) => raise Invalid("\{t.source_id}: \{message}")
    }
  })
  let up : Array[Double] = []
  let north : Array[Double] = []
  let east : Array[Double] = []
  for i in first..<end {
    let (z, n, e) = rotation.apply(
      corrected[0][i],
      corrected[1][i],
      corrected[2][i],
    )
    guard z.is_finite() && n.is_finite() && e.is_finite() else {
      raise Invalid("rotated motion outside numeric range at sample \{i}")
    }
    up.push(z)
    north.push(n)
    east.push(e)
  }
  (
    { times: reference.times[first:end].map(t => t.to_utc()), up, north, east, },
    reference.channel,
    reference.rate,
  )
}

///|
/// Calibrate the common sample window and rotate to geographic SI motion.
/// Positive context expands both bounds for calibration and crops the result.
/// Each buffer in `extra_inputs` must contain complete records. All inputs share one timeline.
pub fn calibrate_zne(
  inventory : Array[@station.OrientedChannel],
  data : Bytes,
  sources : Array[String],
  band : @station.Band,
  from? : String,
  until? : String,
  context_seconds~ : Double = 0.0,
  motion~ : @station.Motion = Velocity,
  taper_fraction~ : Double = 0.05,
  recorded_unit~ : String = "counts",
  extra_inputs~ : Array[Bytes] = [],
) -> Result[ZneTrace, String] {
  calibrated_zne(
    extra_inputs~,
    inventory,
    data,
    sources,
    band,
    from?,
    until?,
    context_seconds~,
    motion~,
    taper_fraction~,
    recorded_unit~,
  ).map(result => result.0)
}
