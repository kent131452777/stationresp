///|
// Different recorder IDs for one selector can succeed each other, never
// overlap. continuous_groups sorts by recorder, so restore UTC order here.
fn axis_groups(
  channels : Array[@station.Channel],
  selection : ArchiveSelection,
) -> Array[Array[Segment]] raise ArchiveError {
  let groups = continuous_groups(channels, selection)
  groups.sort_by_key(g => g[0].first_time)
  for i in 1..<groups.length() {
    let previous = groups[i - 1]
    check_sample_order(previous[previous.length() - 1], groups[i][0])
  }
  groups
}

///|
// Group records have already been checked for overlap. Locate both ends
// without rescanning a long continuous axis once for each gap on another.
fn group_window(
  group : Array[Segment],
  from : @epoch.UtcInstant?,
  until : @epoch.UtcInstant?,
) -> Array[Segment] raise ArchiveError {
  let mut first = 0
  let mut end = group.length()
  if from is Some(t) {
    let mut right = end
    while first < right {
      let mid = first + (right - first) / 2
      if group[mid].last_time < t {
        first = mid + 1
      } else {
        right = mid
      }
    }
  }
  if until is Some(t) {
    let mut left = first
    while left < end {
      let mid = left + (end - left) / 2
      if group[mid].first_time >= t {
        end = mid
      } else {
        left = mid + 1
      }
    }
  }
  clip_segments(group[first:end].to_owned(), from, until)
}

///|
fn calibrated_zne_archive(
  inventory : Array[@station.OrientedChannel],
  data : Bytes,
  sources : Array[String],
  band : @station.Band,
  from : String?,
  until : String?,
  motion : @station.Motion,
  taper_fraction : Double,
  recorded_unit : String,
  extra_inputs~ : Array[Bytes] = [],
) -> Array[(ZneTrace, @station.Channel, Double)] raise ArchiveError {
  let (channels, window, selections) = zne_input(
    extra_inputs~,
    inventory,
    data,
    sources,
    from,
    until,
    0.0,
    motion,
    ownership=AfterEpochCuts,
  )
  let span = common_segments(selections.map(s => s.segments), mixed_rates=true)
  let groups = Array::makei(3, i => {
    axis_groups(channels, { ..selections[i], segments: span[i], })
  })
  let cursor = [0, 0, 0]
  let out : Array[(ZneTrace, @station.Channel, Double)] = []
  let used : Array[@epoch.UtcInstant?] = [None, None, None]
  while cursor[0] < groups[0].length() &&
        cursor[1] < groups[1].length() &&
        cursor[2] < groups[2].length() {
    let active = Array::makei(3, i => groups[i][cursor[i]])
    let ends = active.map(g => g[g.length() - 1].last_time)
    let mut latest = active[0][0]
    let mut stop = ends[0]
    for i in 1..<3 {
      if active[i][0].first_time > latest.first_time {
        latest = active[i][0]
      }
      if ends[i] < stop {
        stop = ends[i]
      }
    }
    let (lo, hi) = zne_bounds(latest, stop)
    // Even one isolated common observation must be reported, not dropped.
    if lo is Some(t) && t > stop {
      for i in 0..<3 {
        if ends[i] == stop {
          cursor[i] += 1
        }
      }
      continue
    }
    let number = out.length() + 1
    try {
      guard latest.first_time < stop else {
        raise Invalid(
          "the three waveform streams need at least two samples of overlap",
        )
      }
      let clipped = active.map(g => group_window(g, lo, hi))
      for i, g in clipped {
        if used[i] is Some(last) && g[0].first_time <= last {
          raise Invalid("overlap between common sample windows")
        }
      }
      let result = calibrate_zne_window(
        inventory, channels, clipped, sources, band, window, motion, taper_fraction,
        recorded_unit,
      )
      if !out.is_empty() {
        let first = out[0].1
        let c = result.1
        guard first.network == c.network &&
          first.station == c.station &&
          first.location == c.location else {
          raise Invalid(
            "all segments must share one network, station and location",
          )
        }
      }
      out.push(result)
      // Advance every exhausted group, including clocks a few ns later
      // than the earliest end. Every iteration advances at least one axis.
      for i, g in clipped {
        let last = g[g.length() - 1].last_time
        used[i] = Some(last)
        if ends[i] == last {
          cursor[i] += 1
        }
      }
    } catch {
      Invalid(message) =>
        raise Invalid(
          "ZNE segment \{number} at \{latest.first_time.to_utc()}: \{message}",
        )
    }
  }
  guard !out.is_empty() else {
    raise Invalid("the three waveform streams have no common sample overlap")
  }
  out
}

///|
/// Intersect three explicit selectors at one station and location. Return
/// geographic motion in UTC order. Any gap, recorder change, rate change or
/// response boundary splits all three axes before calibration. No gap filling
/// or resampling. Select samples in [from, until). Any invalid common window,
/// including one with only one sample, fails the whole batch.
/// Each buffer in `extra_inputs` must contain complete records. All inputs share one timeline.
pub fn calibrate_zne_archive(
  inventory : Array[@station.OrientedChannel],
  data : Bytes,
  sources : Array[String],
  band : @station.Band,
  from? : String,
  until? : String,
  motion~ : @station.Motion = Velocity,
  taper_fraction~ : Double = 0.05,
  recorded_unit~ : String = "counts",
  extra_inputs~ : Array[Bytes] = [],
) -> Result[Array[ZneTrace], String] {
  Ok(
    calibrated_zne_archive(
      extra_inputs~,
      inventory,
      data,
      sources,
      band,
      from,
      until,
      motion,
      taper_fraction,
      recorded_unit,
    ).map(result => result.0),
  ) catch {
    Invalid(message) => Err(message)
  }
}
