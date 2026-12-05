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
) -> @record.Record raise ArchiveError {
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
      return @record.parse(bytes) catch {
        e => raise Invalid(Show::to_string(e))
      }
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
  let start = checked(
    @epoch.UtcInstant::from_ordinal(
      h.year,
      h.day,
      h.hour,
      h.minute,
      h.second,
      h.nanosecond,
    ),
  )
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
      first,
      end,
      first_time: sample_instant(start, h.rate, first),
      last_time: sample_instant(start, h.rate, end - 1),
    })
  }
}

///|
fn select_segments(
  data : Bytes,
  channels : Array[@station.Channel],
  source : String?,
  from : @epoch.UtcInstant?,
  until : @epoch.UtcInstant?,
) -> Array[Segment] raise ArchiveError {
  guard !data.is_empty() else { raise Invalid("empty miniSEED archive") }
  if from is Some(lo) && until is Some(hi) && lo > hi {
    raise Invalid("time window end precedes its start")
  }
  let aliases = @hashset.HashSet([])
  if source is Some(id) {
    for c in channels {
      if @station.channel_id(c) == id && c.source_id is Some(explicit) {
        aliases.insert(explicit)
      }
    }
  }
  let segments : Array[Segment] = []
  let sources = @hashset.HashSet([])
  let mut offset = 0
  while offset < data.length() {
    let record = read_record(data, offset) catch {
      Invalid(message) => raise Invalid("miniSEED byte \{offset}: \{message}")
    }
    let id = record.header.source_id
    let matches = match source {
      None => true
      Some(wanted) =>
        id == wanted ||
        @epoch.canonical_id(id) == wanted ||
        aliases.contains(id)
    }
    if matches {
      let selected = selected_segment(record, offset, from, until) catch {
        Invalid(message) =>
          raise Invalid("miniSEED byte \{offset} (\{id}): \{message}")
      }
      if selected is Some(s) {
        sources.insert(id)
        segments.push(s)
      }
    }
    offset += record.byte_length
  }
  guard !segments.is_empty() else {
    let who = source.map(id => " for " + id).unwrap_or("")
    raise Invalid(
      "no matching numeric waveform samples" + who + " in the selected window",
    )
  }
  if sources.length() > 1 {
    let ids = sources.to_array()
    ids.sort()
    raise Invalid(
      "multiple waveform sources in the selected window; select one source ID: " +
      ids.join(", "),
    )
  }
  segments.sort_by_key(s => s.first_time)
  segments
}
