///|
fn header_word(raw : Bytes, at : Int32, little : Bool) -> Int32 {
  let a = raw[at].to_int()
  let b = raw[at + 1].to_int()
  if little {
    a | (b << 8)
  } else {
    (a << 8) | b
  }
}

///|
// The fixed header and the samples may use different byte orders. Test the
// full record bounds and the sample count already decoded by SteimPack.
fn clock_order_score(
  raw : Bytes,
  record : @record.Record,
  little : Bool,
) -> Int32 {
  let year = header_word(raw, 20, little)
  let day = header_word(raw, 22, little)
  let last_day = if year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) {
    366
  } else {
    365
  }
  let data = header_word(raw, 44, little)
  let first = header_word(raw, 46, little)
  if day < 1 ||
    day > last_day ||
    header_word(raw, 28, little) > 9999 ||
    header_word(raw, 30, little) != record.sample_count ||
    first < 48 ||
    first + 4 > raw.length() ||
    data > raw.length() ||
    (data != 0 && first + 4 > data) {
    -1
  } else if year >= 1900 && year <= 2500 {
    1
  } else {
    0
  }
}

///|
fn clock_header_little(raw : Bytes, record : @record.Record) -> Bool {
  let big = clock_order_score(raw, record, false)
  let little = clock_order_score(raw, record, true)
  let preferred = little > big
  if big < 0 || little < 0 {
    return preferred
  }
  // Rare ambiguous headers: let the original decoder validate the preferred
  // blockette chain with an unambiguous day (3 byte-swaps to 768). Choosing
  // the same chain matters when a historic year also swaps to a modern year.
  let probe = Bytes::makei(raw.length(), i => {
    match i {
      22 => if preferred { 3 } else { 0 }
      23 => if preferred { 0 } else { 3 }
      _ => raw[i]
    }
  })
  let valid = try {
    ignore(@record.parse(probe))
    true
  } catch {
    _ => false
  }
  if valid {
    preferred
  } else {
    !preferred
  }
}

///|
// This receives the entire record after framing and blockette validation.
// Apply the two signed SEED 2 corrections to elapsed UTC so they can enter
// a leap second from either side. The presence of 1001 sets time precision.
fn legacy_clock(
  raw : Bytes,
  record : @record.Record,
) -> (@epoch.UtcInstant, Int32) raise ArchiveError {
  let little = clock_header_little(raw, record)
  let base = checked(
    @epoch.UtcInstant::from_ordinal(
      header_word(raw, 20, little),
      header_word(raw, 22, little),
      raw[24].to_int(),
      raw[25].to_int(),
      raw[26].to_int(),
      header_word(raw, 28, little) * 100000,
    ),
  )
  let mut correction = 0L
  if (raw[36].to_int() & 2) == 0 {
    let a = header_word(raw, 40, little)
    let b = header_word(raw, 42, little)
    let ticks = if little { a | (b << 16) } else { (a << 16) | b }
    correction = ticks.to_int64() * 100000L
  }
  let mut block = header_word(raw, 46, little)
  let mut precision = 100000
  for _ in 0..<raw[39].to_int() {
    if header_word(raw, block, little) == 1001 {
      let byte = raw[block + 5].to_int()
      let micros = if byte >= 128 { byte - 256 } else { byte }
      correction += micros.to_int64() * 1000L
      precision = 1000
      break
    }
    block = header_word(raw, block + 2, little)
  }
  (checked(base.shift_ns(correction)), precision)
}
