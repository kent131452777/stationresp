///|
fn frequency(rate : Double) -> Double {
  if rate < 0.0 {
    -1.0 / rate
  } else {
    rate
  }
}

///|
// A period reciprocal can differ by a binary64 rounding. A legacy binary32
// may also represent the same physical frequency as a more precise header.
fn same_frequency(a : Double, b : Double) -> Bool {
  (a - b).abs() <= 1.0e-15 * a.max(b) ||
  a == Float::from_double(b).to_double() ||
  b == Float::from_double(a).to_double()
}

///|
fn check_sample_order(
  previous : Segment,
  current : Segment,
) -> Unit raise ArchiveError {
  let at = current.byte_offset
  let id = current.record.header.source_id
  let actual = current.first_time
  guard actual > previous.last_time else {
    raise Invalid(
      "miniSEED byte \{at} (\{id}): duplicate or overlapping samples at \{actual.to_utc()}",
    )
  }
}

///|
// A positive missing interval can separate independent traces. Backward or
// overlapping sample grids are errors even when processing a batch.
fn has_gap(previous : Segment, current : Segment) -> Bool raise ArchiveError {
  check_sample_order(previous, current)
  let at = current.byte_offset
  let id = current.record.header.source_id
  let actual = current.first_time
  let expected = sample_instant(
    previous.start,
    previous.record.header.rate,
    previous.end,
  ) catch {
    Invalid(message) => raise Invalid("miniSEED byte \{at} (\{id}): \{message}")
  }
  if expected == actual {
    return false
  }
  // Legacy starts can be truncated or rounded to 100 us (without B1001) or
  // 1 us. Keep the 2 us observation allowance for clocks carried into v3.
  // Even a coarse clock cannot excuse a difference larger than 5% of a sample.
  let quantum = previous.time_quantum_ns.max(current.time_quantum_ns).max(2000)
  let hz = frequency(previous.record.header.rate).max(
    frequency(current.record.header.rate),
  )
  let allowance = (quantum + 1).to_double().min(5.0e7 / hz).to_int()
  let (lo, hi) = if expected < actual {
    (expected, actual)
  } else {
    (actual, expected)
  }
  // If lo + allowance falls beyond year 9999, every representable hi is within it.
  if lo.offset(0L, allowance) is Ok(limit) && hi > limit {
    if actual > expected {
      return true
    }
    raise Invalid(
      "miniSEED byte \{at} (\{id}): gap, overlap or clock offset; expected \{expected.to_utc()}, recorded \{actual.to_utc()}",
    )
  }
  false
}

///|
fn check_boundary(
  previous : Segment,
  current : Segment,
) -> Unit raise ArchiveError {
  if has_gap(previous, current) {
    let expected = sample_instant(
      previous.start,
      previous.record.header.rate,
      previous.end,
    )
    raise Invalid(
      "miniSEED byte \{current.byte_offset} (\{current.record.header.source_id}): gap, overlap or clock offset; expected \{expected.to_utc()}, recorded \{current.first_time.to_utc()}",
    )
  }
}
