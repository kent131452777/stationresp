///|
/// A continuous span of recorded samples with one response epoch and rate.
/// Both UTC bounds identify actual samples; the final sample is included.
pub(all) struct InspectionSpan {
  source_id : String
  channel_id : String?
  first_time : String
  last_time : String
  sample_rate_hz : Double
  sample_count : Int64
  record_count : Int32
  response_start : String?
  response_end : String?
}

///|
/// A diagnostic attached to original input bytes and sample-clock timestamps.
/// `duration_seconds` is populated for a gap, measured from the expected next
/// sample to the first recorded sample after the gap.
pub(all) struct InspectionIssue {
  kind : String
  severity : String
  source_id : String
  first_time : String
  last_time : String
  byte_offset : Int32
  message : String
  duration_seconds : Double?
}

///|
/// Counts describe selected raw samples, including any reported overlaps.
/// Each input record counts once globally, even if an epoch boundary splits it.
pub(all) struct ArchiveInspection {
  schema_version : Int32
  has_errors : Bool
  record_count : Int32
  sample_count : Int64
  spans : Array[InspectionSpan]
  issues : Array[InspectionIssue]
}

///|
priv struct InspectionGroup {
  segments : Array[Segment]
  channel : @station.Channel?
  problem : String?
}

///|
// Epoch diagnostics include the probe timestamp for readers. It must not
// turn the same unresolved ownership into one separate span per input record.
fn inspection_problem_key(message : String) -> String {
  if message.has_prefix("no matching channel epoch for ") {
    "missing_epoch"
  } else if message.has_prefix("overlapping channel epochs for ") {
    "overlapping_epochs"
  } else {
    message
  }
}

///|
fn inspection_issue(
  s : Segment,
  kind : String,
  severity : String,
  message : String,
  first_time~ : String = s.first_time.to_utc(),
  last_time~ : String = s.last_time.to_utc(),
  duration_seconds? : Double,
) -> InspectionIssue {
  {
    kind,
    severity,
    message,
    source_id: s.record.header.source_id,
    first_time,
    last_time,
    byte_offset: s.byte_offset,
    duration_seconds,
  }
}

///|
fn inspect_payload(s : Segment) -> Unit raise ArchiveError {
  let hz = frequency(s.record.header.rate)
  guard hz.is_finite() && hz > 0.0 else {
    raise Invalid(
      "miniSEED byte \{s.byte_offset}: waveform needs a finite positive sampling frequency",
    )
  }
  let samples = @wave.samples_f64_range(s.record, s.first, s.end) catch {
    e => raise Invalid("miniSEED byte \{s.byte_offset}: " + Show::to_string(e))
  }
  let mut previous = s.first_time
  for i, value in samples {
    guard value.is_finite() else {
      raise Invalid(
        "miniSEED byte \{s.byte_offset}: non-finite sample at index \{s.first + i}",
      )
    }
    let time = sample_instant(s.start, s.record.header.rate, s.first + i)
    guard i == 0 || time > previous else {
      raise Invalid(
        "miniSEED byte \{s.byte_offset}: duplicate sample timestamp",
      )
    }
    previous = time
  }
}

///|
fn inspect_group(
  group : InspectionGroup,
  spans : Array[InspectionSpan],
  issues : Array[InspectionIssue],
  recorded_unit : String,
) -> Unit raise ArchiveError {
  let first = group.segments[0]
  let last = group.segments[group.segments.length() - 1]
  let offsets : @hashset.HashSet[Int32] = @hashset.HashSet([])
  let mut sample_count = 0L
  for s in group.segments {
    sample_count += (s.end - s.first).to_int64()
    offsets.insert(s.byte_offset)
  }
  let (response_start, response_end) = match group.channel {
    Some(channel) => {
      let (lo, hi) = checked(@epoch.effective_interval(channel))
      (lo.map(t => t.to_utc()), hi.map(t => t.to_utc()))
    }
    None => (None, None)
  }
  spans.push({
    source_id: first.record.header.source_id,
    channel_id: group.channel.map(c => @station.channel_id(c)),
    first_time: first.first_time.to_utc(),
    last_time: last.last_time.to_utc(),
    sample_rate_hz: frequency(first.record.header.rate),
    sample_count,
    record_count: offsets.length(),
    response_start,
    response_end,
  })
  if group.problem is Some(problem) {
    issues.push(
      inspection_issue(
        first,
        "metadata",
        "error",
        problem,
        last_time=last.last_time.to_utc(),
      ),
    )
  }
  if group.channel is Some(channel) {
    match channel.sample_rate {
      Some(expected) if expected.is_finite() && expected > 0.0 => {
        let mismatches = group.segments.filter(s => {
          let hz = frequency(s.record.header.rate)
          !hz.is_finite() || (hz - expected).abs() / expected > 1.0e-7
        })
        if !mismatches.is_empty() {
          let s = mismatches[0]
          let hz = frequency(s.record.header.rate)
          issues.push(
            inspection_issue(
              s,
              "sample_rate",
              "error",
              "record rate \{hz} Hz disagrees with StationXML rate \{expected} Hz",
              last_time=mismatches[mismatches.length() - 1].last_time.to_utc(),
            ),
          )
        }
      }
      _ =>
        issues.push(
          inspection_issue(
            first,
            "sample_rate",
            "error",
            "missing or invalid StationXML channel sample rate",
            last_time=last.last_time.to_utc(),
          ),
        )
    }
    if @station.check_recorded_unit(channel, recorded_unit) is Err(message) {
      issues.push(
        inspection_issue(
          first,
          "recorded_unit",
          "error",
          message,
          last_time=last.last_time.to_utc(),
        ),
      )
    }
  }
}

///|
fn inspect_boundary(
  channels : Array[@station.Channel],
  previous : Segment,
  current : Segment,
  issues : Array[InspectionIssue],
) -> Unit raise ArchiveError {
  if current.first_time <= previous.last_time {
    issues.push(
      inspection_issue(
        current,
        "overlap",
        "error",
        "duplicate or overlapping samples; earlier coverage ends at \{previous.last_time.to_utc()}",
      ),
    )
    return
  }
  let id = current.record.header.source_id
  let before = previous.last_time.to_utc()
  let after = current.first_time.to_utc()
  let changed_response = @station.select(channels, id, before) is Ok(_) &&
    @station.select(channels, id, after) is Ok(_) &&
    @station.select_window(channels, id, before, after) is Err(_)
  // A new instrument/rate can start between old ticks. It cannot hide a
  // missing next sample that still belongs to the previous response epoch.
  if changed_response ||
    !same_frequency(
      frequency(previous.record.header.rate),
      frequency(current.record.header.rate),
    ) {
    let expected = sample_instant(
      previous.start,
      previous.record.header.rate,
      previous.end,
    )
    if expected >= current.first_time ||
      @station.select_window(channels, id, before, expected.to_utc()) is Err(_) {
      return
    }
  }
  match (Ok(has_gap(previous, current)) catch { Invalid(e) => Err(e) }) {
    Err(message) =>
      issues.push(inspection_issue(current, "clock_overlap", "error", message))
    Ok(true) => {
      let expected = sample_instant(
        previous.start,
        previous.record.header.rate,
        previous.end,
      )
      issues.push(
        inspection_issue(
          current,
          "gap",
          "warning",
          "missing waveform between expected next sample and recorded sample; use separate continuous segments",
          first_time=expected.to_utc(),
          last_time=current.first_time.to_utc(),
          duration_seconds=current.first_time.seconds_since(expected),
        ),
      )
    }
    Ok(false) => ()
  }
}

///|
/// Inspect selected waveform payloads, continuity and StationXML ownership
/// before calibration. Missing/conflicting metadata, mismatched rates/units
/// and overlaps are collected as errors. Gaps and valid response/rate changes
/// split spans. This does not choose a frequency band or run deconvolution.
/// `from` is inclusive and `until` exclusive. Unreadable input returns Err.
/// Issue offsets count bytes in argument order, starting at zero in the first input.
/// Each buffer in `extra_inputs` must contain complete records. All inputs share one timeline.
pub fn inspect_archive(
  channels : Array[@station.Channel],
  data : Bytes,
  source_id? : String,
  from? : String,
  until? : String,
  recorded_unit~ : String = "counts",
  extra_inputs~ : Array[Bytes] = [],
) -> Result[ArchiveInspection, String] {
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
    let by_source : Map[String, Array[Segment]] = Map([])
    for s in selection.segments {
      match by_source.get(s.record.header.source_id) {
        Some(records) => records.push(s)
        None => by_source.set(s.record.header.source_id, [s])
      }
    }
    let sources = by_source.keys().to_array()
    sources.sort()
    let spans : Array[InspectionSpan] = []
    let issues : Array[InspectionIssue] = []
    let selected_offsets : @hashset.HashSet[Int32] = @hashset.HashSet([])
    let mut sample_count = 0L
    for id in sources {
      // Invalid inherited dates have no usable cuts. Keep those channels in
      // ownership selection so the report includes their metadata diagnostic.
      let cuts = epoch_cuts(
        channels.filter(c => @epoch.effective_interval(c) is Ok(_)),
        id,
      )
      let mut group : InspectionGroup? = None
      let mut frontier : Segment? = None
      for record in by_source[id] {
        let pieces = split_epochs(record, cuts).filter(piece => {
          // Resolve a shared endpoint in favor of its opening alias. An
          // unresolved owner stays visible so its metadata error is reported.
          match @station.select(channels, id, piece.first_time.to_utc()) {
            Ok(c) => selection.matches_owner(id, c)
            Err(_) => true
          }
        })
        if pieces.is_empty() {
          continue
        }
        // Decode selected samples, rather than trusting the record header's count.
        for piece in pieces {
          inspect_payload(piece)
        }
        selected_offsets.insert(record.byte_offset)
        for piece in pieces {
          sample_count += (piece.end - piece.first).to_int64()
        }
        let visible = {
          ..record,
          first: pieces[0].first,
          end: pieces[pieces.length() - 1].end,
          first_time: pieces[0].first_time,
          last_time: pieces[pieces.length() - 1].last_time,
        }
        if frontier is Some(previous) {
          inspect_boundary(channels, previous, visible, issues)
        }
        if frontier is None ||
          (frontier is Some(previous) && visible.last_time > previous.last_time) {
          frontier = Some(visible)
        }
        for piece in pieces {
          let (channel, problem) = match
            @station.select_window(
              channels,
              id,
              piece.first_time.to_utc(),
              piece.last_time.to_utc(),
            ) {
            Ok(channel) => (Some(channel), None)
            Err(message) => (None, Some(message))
          }
          if group is Some(current) {
            let previous = current.segments[current.segments.length() - 1]
            let same_rate = same_frequency(
              frequency(current.segments[0].record.header.rate),
              frequency(piece.record.header.rate),
            )
            let same_response = current.channel == channel &&
              current.problem.map(inspection_problem_key) ==
              problem.map(inspection_problem_key) &&
              (
                channel is None ||
                @station.select_window(
                  channels,
                  id,
                  current.segments[0].first_time.to_utc(),
                  piece.last_time.to_utc(),
                )
                is Ok(_)
              )
            let continuous = try !has_gap(previous, piece) catch {
              _ => false
            }
            if same_rate && same_response && continuous {
              current.segments.push(piece)
              continue
            }
            inspect_group(current, spans, issues, recorded_unit)
            if !same_rate {
              issues.push(
                inspection_issue(
                  piece,
                  "rate_change",
                  "info",
                  "sample rate changes from \{frequency(current.segments[0].record.header.rate)} to \{frequency(piece.record.header.rate)} Hz",
                ),
              )
            }
            if current.channel is Some(_) &&
              channel is Some(_) &&
              !same_response {
              issues.push(
                inspection_issue(
                  piece, "response_change", "info", "StationXML response epoch changes; calibrate spans independently",
                ),
              )
            }
          }
          group = Some({ segments: [piece], channel, problem, })
        }
      }
      if group is Some(current) {
        inspect_group(current, spans, issues, recorded_unit)
      }
    }
    guard !spans.is_empty() else {
      raise Invalid(
        "no matching numeric waveform samples in the selected window",
      )
    }
    spans.sort_by_key(s => (s.source_id, s.first_time))
    issues.sort_by_key(i => (i.source_id, i.first_time, i.byte_offset, i.kind))
    Ok({
      schema_version: 1,
      has_errors: issues.any(i => i.severity == "error"),
      record_count: selected_offsets.length(),
      sample_count,
      spans,
      issues,
    })
  } catch {
    Invalid(message) => Err(message)
  }
}
