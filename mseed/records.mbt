///|
priv suberror ArchiveError {
  Invalid(String)
}

///|
fn[T] checked(result : Result[T, String]) -> T raise ArchiveError {
  match result {
    Ok(v) => v
    Err(message) => raise Invalid(message)
  }
}

///|
// miniSEED 2 may keep its length blockette after other blockettes. Expand
// only the header prefix until framing succeeds, then copy exactly one record.
fn read_record(
  data : Bytes,
  offset : Int32,
) -> (@record.Record, Bytes) raise ArchiveError {
  let available = data.length() - offset
  let mut size = available.min(64)
  while size > 0 {
    let prefix = data[offset:offset + size].to_owned()
    let length = @record.record_length(prefix) catch {
      e => raise Invalid(Show::to_string(e))
    }
    if length is Some(n) {
      guard n > 0 && n <= available else {
        raise Invalid(
          "truncated record (declared \{n} bytes, available \{available})",
        )
      }
      let bytes = if n == size {
        prefix
      } else {
        data[offset:offset + n].to_owned()
      }
      let record = @record.parse(bytes) catch {
        e => raise Invalid(Show::to_string(e))
      }
      return (record, bytes)
    }
    // All legacy blockette offsets are 16-bit. A length cannot first become
    // discoverable beyond the largest offset plus the length blockette.
    if size == available || size == 65543 {
      break
    }
    size = (size * 2).min(65543).min(available)
  }
  raise Invalid("incomplete miniSEED record header")
}

///|
priv struct Segment {
  record : @record.Record
  byte_offset : Int32
  start : @epoch.UtcInstant
  time_quantum_ns : Int32
  first : Int32
  end : Int32
  first_time : @epoch.UtcInstant
  last_time : @epoch.UtcInstant
}

///|
fn sample_instant(
  start : @epoch.UtcInstant,
  rate : Double,
  index : Int32,
) -> @epoch.UtcInstant raise ArchiveError {
  if index == 0 {
    return start
  }
  let elapsed = @wave.sample_duration_ns(rate, index.to_int64()) catch {
    e => raise Invalid(Show::to_string(e))
  }
  let seconds = elapsed / 1000000000N
  guard seconds <= 9223372036854775807N else {
    raise Invalid("sample timestamp exceeds the calendar range")
  }
  checked(start.offset(seconds.to_int64(), (elapsed % 1000000000N).to_int()))
}

///|
fn lower_bound(
  start : @epoch.UtcInstant,
  record : @record.Record,
  bound : @epoch.UtcInstant,
) -> Int32 {
  if bound <= start {
    return 0
  }
  let mut lo = 1
  let mut hi = record.sample_count
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    // Start and rate have been checked. An unrepresentable positive offset
    // falls beyond every representable upper or lower window bound.
    let before = (sample_instant(start, record.header.rate, mid) < bound) catch {
      _ => false
    }
    if before {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

///|
fn selected_segment(
  record : @record.Record,
  raw : Bytes,
  byte_offset : Int32,
  from : @epoch.UtcInstant?,
  until : @epoch.UtcInstant?,
) -> Segment? raise ArchiveError {
  // Text, opaque data and legacy timing records do not contain waveform samples.
  if record.encoding == 0 ||
    record.encoding == 100 ||
    (
      record.version == 2 &&
      record.sample_count == 0 &&
      record.payload.is_empty()
    ) {
    return None
  }
  let h = record.header
  let (start, time_quantum_ns) = if record.version == 2 {
    legacy_clock(raw, record)
  } else {
    (
      checked(
        @epoch.UtcInstant::from_ordinal(
          h.year,
          h.day,
          h.hour,
          h.minute,
          h.second,
          h.nanosecond,
        ),
      ),
      1,
    )
  }
  if until is Some(t) && start >= t {
    return None
  }
  guard record.sample_count > 0 else {
    raise Invalid("numeric record has no declared waveform sample count")
  }
  if record.sample_count == 1 && from is Some(t) && start < t {
    return None
  }
  guard h.rate.is_finite() && h.rate != 0.0 else {
    raise Invalid("waveform needs a finite, nonzero sample rate")
  }
  let first = match from {
    Some(t) => lower_bound(start, record, t)
    None => 0
  }
  let end = match until {
    Some(t) => lower_bound(start, record, t)
    None => record.sample_count
  }
  if first == end {
    None
  } else {
    Some({
      record,
      byte_offset,
      start,
      time_quantum_ns,
      first,
      end,
      first_time: sample_instant(start, h.rate, first),
      last_time: sample_instant(start, h.rate, end - 1),
    })
  }
}

///|
// A recorder URI or extended FDSN ID can be reassigned between NSLCs. Probe
// the first actual sample that intersects each candidate's inherited epoch.
// select() resolves a shared end/start instant in favor of its opening owner.
fn active_alias(
  channels : Array[@station.Channel],
  candidates : Array[@station.Channel],
  wanted : String,
  segment : Segment,
  resolve_owner : Bool,
) -> Bool raise ArchiveError {
  let id = segment.record.header.source_id
  let conventional = @epoch.canonical_id(id) == wanted
  for c in candidates {
    if c.source_id != Some(id) && !(c.source_id is None && conventional) {
      continue
    }
    let (lo, hi) = checked(@epoch.effective_interval(c))
    if (lo is Some(t) && t > segment.last_time) ||
      (hi is Some(t) && t < segment.first_time) {
      continue
    }
    let probe = if lo is Some(t) && t > segment.first_time {
      let i = lower_bound(segment.start, segment.record, t)
      sample_instant(segment.start, segment.record.header.rate, i)
    } else {
      segment.first_time
    }
    if hi is Some(t) && probe > t {
      continue
    }
    // A three-component scan first needs the possible coverage of each
    // alias. Ownership is resolved on the smaller shared interval so an
    // unrelated, overlapping historic epoch cannot invalidate that trace.
    if !resolve_owner {
      return true
    }
    let owner = checked(@station.select(channels, id, probe.to_utc()))
    if @station.channel_id(owner) == wanted {
      return true
    }
  }
  false
}

///|
priv struct ArchiveSelection {
  wanted : String?
  candidates : Array[@station.Channel]
  aliases : @hashset.HashSet[String]
  explicit_sources : @hashset.HashSet[String]
  segments : Array[Segment]
}

///|
fn ArchiveSelection::new(
  channels : Array[@station.Channel],
  wanted : String?,
  explicit_sources : @hashset.HashSet[String],
) -> ArchiveSelection {
  let candidates = channels.filter(c => Some(@station.channel_id(c)) == wanted)
  let aliases = @hashset.HashSet([])
  for c in candidates {
    if c.source_id is Some(id) {
      aliases.insert(id)
    }
  }
  { wanted, candidates, aliases, explicit_sources, segments: [], }
}

///|
fn ArchiveSelection::owns(
  self : ArchiveSelection,
  channels : Array[@station.Channel],
  s : Segment,
  resolve_owner : Bool,
) -> Bool raise ArchiveError {
  let id = s.record.header.source_id
  match self.wanted {
    Some(name) if name != id &&
      (name != @epoch.canonical_id(id) || self.explicit_sources.contains(id)) =>
      active_alias(channels, self.candidates, name, s, resolve_owner) catch {
        Invalid(message) =>
          raise Invalid("miniSEED byte \{s.byte_offset} (\{id}): \{message}")
      }
    _ => true
  }
}

///|
// A batch must distinguish a known recorder move from a hole in the
// response metadata. Decide ownership only after splitting the record.
priv enum OwnerResolution {
  Immediate
  CommonWindow
  AfterEpochCuts
}

///|
fn ArchiveSelection::matches_owner(
  self : ArchiveSelection,
  id : String,
  channel : @station.Channel,
) -> Bool {
  match self.wanted {
    None => true
    Some(name) => name == id || name == @station.channel_id(channel)
  }
}

///|
// Scan and validate each archive record once, even when several selectors
// match it. Decoding numeric payloads waits until the FFT window is known.
fn scan_input(
  data : Bytes,
  base : Int32,
  selections : Array[ArchiveSelection],
  channels : Array[@station.Channel],
  from : @epoch.UtcInstant?,
  until : @epoch.UtcInstant?,
  ownership : OwnerResolution,
) -> Unit raise ArchiveError {
  let mut cursor = 0
  while cursor < data.length() {
    let offset = base + cursor
    let (record, raw) = read_record(data, cursor) catch {
      Invalid(message) => raise Invalid("miniSEED byte \{offset}: \{message}")
    }
    let id = record.header.source_id
    let conventional = @epoch.canonical_id(id)
    let matches = selections.filter(selection => {
      match selection.wanted {
        None => true
        Some(s) =>
          s == id || s == conventional || selection.aliases.contains(id)
      }
    })
    if !matches.is_empty() {
      let selected = selected_segment(record, raw, offset, from, until) catch {
        Invalid(message) =>
          raise Invalid("miniSEED byte \{offset} (\{id}): \{message}")
      }
      if selected is Some(s) {
        for selection in matches {
          if ownership is AfterEpochCuts ||
            selection.owns(channels, s, ownership is Immediate) {
            selection.segments.push(s)
          }
        }
      }
    }
    cursor += record.byte_length
  }
}

///|
fn select_segments(
  data : Bytes,
  channels : Array[@station.Channel],
  wanted : Array[String?],
  from : @epoch.UtcInstant?,
  until : @epoch.UtcInstant?,
  extra_inputs~ : Array[Bytes] = [],
  ownership~ : OwnerResolution = Immediate,
) -> Array[ArchiveSelection] raise ArchiveError {
  if from is Some(lo) && until is Some(hi) && lo > hi {
    raise Invalid("time window end precedes its start")
  }
  let explicit_sources = @hashset.HashSet([])
  for c in channels {
    if c.source_id is Some(id) {
      explicit_sources.insert(id)
    }
  }
  let selections = wanted.map(id => {
    ArchiveSelection::new(channels, id, explicit_sources)
  })
  // Frame each physical input independently. Logical byte offsets stay
  // unique across files, including records outside the requested window.
  let mut base = 0
  for i in 0..<=extra_inputs.length() {
    let bytes = if i == 0 { data } else { extra_inputs[i - 1] }
    guard !bytes.is_empty() else {
      if extra_inputs.is_empty() {
        raise Invalid("empty miniSEED archive")
      }
      raise Invalid("empty miniSEED input \{i + 1}")
    }
    guard bytes.length() <= 2147483647 - base else {
      raise Invalid("combined miniSEED inputs exceed 2147483647 bytes")
    }
    scan_input(bytes, base, selections, channels, from, until, ownership)
    base += bytes.length()
  }
  for selection in selections {
    guard !selection.segments.is_empty() else {
      let who = selection.wanted.map(id => " for " + id).unwrap_or("")
      raise Invalid(
        "no matching numeric waveform samples" + who + " in the selected window",
      )
    }
    selection.segments.sort_by_key(s => s.first_time)
  }
  selections
}

///|
// Aliases can refer to several stored source IDs. Check them on the actual
// calibration window, after any common-coverage trimming.
fn single_source(segments : Array[Segment]) -> String raise ArchiveError {
  let sources = @hashset.HashSet([])
  for s in segments {
    sources.insert(s.record.header.source_id)
  }
  if sources.length() > 1 {
    let ids = sources.to_array()
    ids.sort()
    raise Invalid(
      "multiple waveform sources in the selected window; select one source ID: " +
      ids.join(", "),
    )
  }
  segments[0].record.header.source_id
}
