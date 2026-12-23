///|
// Include the first sample after a closing endpoint because StationXML ends
// are inclusive. A shared start is a separate cut and belongs to the new epoch.
fn epoch_cuts(
  channels : Array[@station.Channel],
  id : String,
) -> Array[@epoch.UtcInstant] raise ArchiveError {
  let cuts : Array[@epoch.UtcInstant] = []
  for c in channels {
    if @epoch.matches_id(c, id) {
      let (lo, hi) = checked(@epoch.effective_interval(c))
      if lo is Some(t) {
        cuts.push(t)
      }
      if hi is Some(t) && t.shift_ns(1L) is Ok(after) {
        cuts.push(after)
      }
    }
  }
  cuts.sort()
  cuts
}

///|
fn split_epochs(
  s : Segment,
  cuts : Array[@epoch.UtcInstant],
) -> Array[Segment] raise ArchiveError {
  let indexes = [s.first]
  for t in cuts {
    if t > s.first_time && t <= s.last_time {
      let index = lower_bound(s.start, s.record, t)
      if index > indexes[indexes.length() - 1] {
        indexes.push(index)
      }
    }
  }
  indexes.push(s.end)
  Array::makei(indexes.length() - 1, i => {
    let first = indexes[i]
    let end = indexes[i + 1]
    {
      ..s,
      first,
      end,
      first_time: sample_instant(s.start, s.record.header.rate, first),
      last_time: sample_instant(s.start, s.record.header.rate, end - 1),
    }
  })
}

///|
// Group before any FFT. Each group has one source, one response and a
// continuous clock. Identical rates may use different miniSEED representations.
fn continuous_groups(
  channels : Array[@station.Channel],
  selection : ArchiveSelection,
) -> Array[Array[Segment]] raise ArchiveError {
  let by_source : Map[String, Array[Segment]] = Map([])
  for s in selection.segments {
    let id = s.record.header.source_id
    match by_source.get(id) {
      Some(segments) => segments.push(s)
      None => by_source.set(id, [s])
    }
  }
  let sources = by_source.keys().to_array()
  sources.sort()
  let groups : Array[Array[Segment]] = []
  for id in sources {
    let cuts = epoch_cuts(channels, id)
    let mut group : Array[Segment] = []
    let mut owner : @station.Channel? = None
    for record in by_source[id] {
      for piece in split_epochs(record, cuts) {
        let c = checked(
          @station.select_window(
            channels,
            id,
            piece.first_time.to_utc(),
            piece.last_time.to_utc(),
          ),
        )
        if !selection.matches_owner(id, c) {
          continue
        }
        if !group.is_empty() {
          let previous = group[group.length() - 1]
          check_sample_order(previous, piece)
          let same_rate = same_frequency(
            frequency(group[0].record.header.rate),
            frequency(piece.record.header.rate),
          )
          let same_epoch = owner == Some(c) &&
            @station.select_window(
              channels,
              id,
              group[0].first_time.to_utc(),
              piece.last_time.to_utc(),
            )
            is Ok(_)
          // A new instrument or rate establishes its own sampling grid.
          // Only samples sharing the active grid require boundary continuity.
          if !same_rate || !same_epoch || has_gap(previous, piece) {
            groups.push(group)
            group = []
          }
        }
        group.push(piece)
        owner = Some(c)
      }
    }
    if !group.is_empty() {
      groups.push(group)
    }
  }
  guard !groups.is_empty() else {
    raise Invalid("no matching numeric waveform samples in the selected window")
  }
  groups
}

///|
/// Calibrate all selected sources into independent continuous traces, ordered
/// by recorded source ID and then UTC. Gaps, sample-rate changes and response
/// handovers start new traces, including handovers inside a record. Each trace
/// is demeaned, tapered and deconvolved separately. No samples are filled or
/// omitted. Overlaps, missing/ambiguous metadata and uncalibratable segments
/// return an error for the complete batch. `from` is inclusive, `until` exclusive.
/// Each buffer in `extra_inputs` must contain complete records. All inputs share one timeline.
pub fn calibrate_archive(
  channels : Array[@station.Channel],
  data : Bytes,
  band : @station.Band,
  source_id? : String,
  from? : String,
  until? : String,
  motion~ : @station.Motion = Velocity,
  taper_fraction~ : Double = 0.05,
  recorded_unit~ : String = "counts",
  extra_inputs~ : Array[Bytes] = [],
) -> Result[Array[CalibratedTrace], String] {
  try {
    let lo = from.map(t => checked(@epoch.UtcInstant::parse(t)))
    let hi = until.map(t => checked(@epoch.UtcInstant::parse(t)))
    let selection = select_segments(
        extra_inputs~,
        data,
        channels,
        [source_id],
        lo,
        hi,
        ownership=AfterEpochCuts,
      )[0]
    let groups = continuous_groups(channels, selection)
    Ok(
      groups.map(segments => {
        let first = segments[0]
        let id = first.record.header.source_id
        try {
          let trace = decode_trace(channels, segments, recorded_unit)
          {
            source_id: trace.source_id,
            times: trace.times.map(t => t.to_utc()),
            values: trace.calibrate(band, motion, taper_fraction),
          }
        } catch {
          Invalid(message) =>
            raise Invalid("\{id} at \{first.first_time.to_utc()}: \{message}")
        }
      }),
    )
  } catch {
    Invalid(message) => Err(message)
  }
}
