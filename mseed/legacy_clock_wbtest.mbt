///|
fn legacy_clock_record(
  little : Bool,
  before~ : Bool = false,
  applied~ : Bool = false,
  ticks~ : Int32 = 0,
  micros? : Int32,
) -> Bytes {
  let raw = Array::make(256, b'\x00')
  let codes = b"000001D ANMO 00BHZIU"
  for i in 0..<codes.length() {
    raw[i] = codes[i]
  }
  let word = fn(at : Int32, value : Int32) {
    raw[at] = (if little { value } else { value >> 8 }).to_byte()
    raw[at + 1] = (if little { value >> 8 } else { value }).to_byte()
  }
  word(20, if before { 2008 } else { 2009 })
  word(22, if before { 366 } else { 1 })
  if before {
    raw[24] = 23
    raw[25] = 59
    raw[26] = 59
    word(28, 9999)
  }
  word(30, 20)
  word(32, 20)
  word(34, 1)
  raw[36] = if applied { 2 } else { 0 }
  raw[39] = if micros is Some(_) { 2 } else { 1 }
  word(40, if little { ticks } else { ticks >> 16 })
  word(42, if little { ticks >> 16 } else { ticks })
  word(44, 64)
  word(46, 48)
  word(48, 1000)
  raw[52] = 1
  // Deliberately use the opposite order for samples and the fixed header.
  raw[53] = if little { 1 } else { 0 }
  raw[54] = 8
  if micros is Some(us) {
    word(50, 56)
    word(56, 1001)
    raw[60] = 100
    raw[61] = us.to_byte()
  }
  Bytes::from_array(raw)
}

///|
test "legacy clock corrections respect inserted UTC seconds and header byte order" {
  for little in [false, true] {
    let backward = legacy_clock_record(little, micros=-10)
    let (a, fine) = legacy_clock(backward, @record.parse(backward))
    assert_eq(a.to_utc(), "2008-12-31T23:59:60.999990000Z")
    assert_eq(fine, 1000)
    let forward = legacy_clock_record(little, before=true, ticks=1)
    let (b, coarse) = legacy_clock(forward, @record.parse(forward))
    assert_eq(b.to_utc(), "2008-12-31T23:59:60.000000000Z")
    assert_eq(coarse, 100000)
    let signed = legacy_clock_record(little, ticks=-10000)
    let (c, _) = legacy_clock(signed, @record.parse(signed))
    assert_eq(c.to_utc(), "2008-12-31T23:59:60.000000000Z")
    let already = legacy_clock_record(
      little,
      applied=true,
      ticks=109000,
      micros=-3,
    )
    let (d, _) = legacy_clock(already, @record.parse(already))
    assert_eq(d.to_utc(), "2008-12-31T23:59:60.999997000Z")
  }
}

///|
test "a historic header can byte-swap to a modern year while its blockette chain has just one valid order" {
  let base = legacy_clock_record(false)
  let raw = Bytes::makei(65536, i => {
    match i {
      20 => 7
      21 => 8 // 1800, or 2055 if read little-endian
      30 | 31 => 1 // 257 samples in either order
      44 | 45 => 64 // both candidate first blockette offsets precede data
      54 => 16 // 65536 bytes
      _ => if i < base.length() { base[i] } else { 0 }
    }
  })
  let (start, precision) = legacy_clock(raw, @record.parse(raw))
  assert_eq(start.to_utc(), "1800-01-01T00:00:00.000000000Z")
  assert_eq(precision, 100000)
}
