///|
// The expanded selection is calibrated before the original half-open window
// is cropped. In zero-context mode selection and results keep their old shape.
priv struct EventWindow {
  from : @epoch.UtcInstant?
  until : @epoch.UtcInstant?
  output_from : @epoch.UtcInstant?
  output_until : @epoch.UtcInstant?
}

///|
fn EventWindow::new(
  from : String?,
  until : String?,
  context_seconds : Double,
) -> EventWindow raise ArchiveError {
  guard context_seconds.is_finite() && context_seconds >= 0.0 else {
    raise Invalid("event context must be finite and nonnegative")
  }
  let lo = from.map(t => checked(@epoch.UtcInstant::parse(t)))
  let hi = until.map(t => checked(@epoch.UtcInstant::parse(t)))
  if context_seconds == 0.0 {
    return { from: lo, until: hi, output_from: None, output_until: None, }
  }
  guard lo is Some(start) && hi is Some(end) && start < end else {
    raise Invalid(
      "positive event context requires both from and until with from < until",
    )
  }
  let ns = context_seconds * 1.0e9 + 0.5
  guard ns.is_finite() && ns >= 1.0 && ns < 9.223372036854776e18 else {
    raise Invalid(
      "event context must round to a positive signed nanosecond duration",
    )
  }
  let duration = ns.to_int64()
  {
    from: Some(checked(start.shift_ns(-duration))),
    until: Some(checked(end.shift_ns(duration))),
    output_from: lo,
    output_until: hi,
  }
}

///|
fn EventWindow::check_coverage(
  self : EventWindow,
  trace : RecordedTrace,
) -> Unit raise ArchiveError {
  if self.output_from is None {
    return
  }
  let lo = self.from.unwrap()
  let hi = self.until.unwrap()
  let first = trace.times[0]
  let last = trace.times[trace.times.length() - 1]
  let starts = first < sample_instant(lo, trace.rate, 1)
  // An otherwise valid trace may end within one interval of year 10000.
  // A next sample outside the calendar still covers every valid upper bound.
  let ends = (sample_instant(last, trace.rate, 1) >= hi) catch {
    Invalid(_) => true
  }
  guard starts && ends else {
    raise Invalid(
      "insufficient real waveform context for \{trace.source_id}: need [\{lo.to_utc()}, \{hi.to_utc()}), available samples \{first.to_utc()} through \{last.to_utc()}",
    )
  }
}

///|
fn EventWindow::indexes(
  self : EventWindow,
  times : Array[@epoch.UtcInstant],
) -> (Int32, Int32) raise ArchiveError {
  guard self.output_from is Some(lo) && self.output_until is Some(hi) else {
    return (0, times.length())
  }
  let mut first = 0
  while first < times.length() && times[first] < lo {
    first += 1
  }
  let mut end = first
  while end < times.length() && times[end] < hi {
    end += 1
  }
  guard first < end else {
    raise Invalid("no samples in the requested event window")
  }
  (first, end)
}
