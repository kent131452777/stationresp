///|
fn put16be(out : Array[Byte], at : Int32, n : Int32) -> Unit {
  out[at] = (n >> 8).to_byte()
  out[at + 1] = n.to_byte()
}

///|
// Each independent fixed header records an absolute time on its own clock.
// Payload is little-endian signed 16-bit. Blockette 100 stores 40/3 as binary32.
fn legacy_trace(
  count : Int32,
  minutes~ : Int32 = 0,
  seconds~ : Int32 = 0,
  ticks~ : Int32 = 0,
  micros? : Int32,
  fractional~ : Bool = false,
  factor~ : Int32 = 30,
) -> Bytes {
  let exp = if count > 200 { 13 } else { 9 }
  let data_at = 96
  let buf = Array::make(1 << exp, b'\x00')
  let prefix = b"000001D LAB  00BHZXX"
  for i in 0..<prefix.length() {
    buf[i] = prefix[i]
  }
  put16be(buf, 20, 2020)
  put16be(buf, 22, 1)
  buf[25] = minutes.to_byte()
  buf[26] = seconds.to_byte()
  put16be(buf, 28, ticks)
  put16be(buf, 30, count)
  put16be(buf, 32, factor)
  put16be(buf, 34, 1)
  put16be(buf, 44, data_at)
  put16be(buf, 46, 48)
  put16be(buf, 48, 1000)
  buf[52] = 1
  buf[54] = exp.to_byte()
  let mut block = 48
  let mut n = 1
  if fractional {
    put16be(buf, block + 2, 56)
    block = 56
    put16be(buf, block, 100)
    let rate = b"\x41\x55\x55\x55"
    for i in 0..<4 {
      buf[block + 4 + i] = rate[i]
    }
    n += 1
  }
  if micros is Some(us) {
    let next = if fractional { 68 } else { 56 }
    put16be(buf, block + 2, next)
    block = next
    put16be(buf, block, 1001)
    buf[block + 4] = 90
    buf[block + 5] = us.to_byte()
    n += 1
  }
  buf[39] = n.to_byte()
  for i in 0..<count {
    let value = 17 * i % 97 - 48
    buf[data_at + 2 * i] = value.to_byte()
    buf[data_at + 2 * i + 1] = (value >> 8).to_byte()
  }
  Bytes::from_array(buf)
}

///|
fn[T] successful(result : Result[T, String]) -> T raise {
  match result {
    Ok(value) => value
    Err(message) => fail(message)
  }
}

///|
test "a long binary32 blockette-100 record uses its own clock for time and FFT" {
  let recorded = 13.333333015441895
  let channel = test_channel(rate=40.0 / 3.0)
  let raw = legacy_trace(2200, fractional=true)
  let data = successful(calibrate([channel], raw, archive_band))
  let counts = Array::makei(2200, i => (17 * i % 97 - 48).to_double())
  let reference = successful(
    @trace.calibrate(counts, recorded, archive_band, fn(fs) {
      @station.evaluate(channel, fs)
    }),
  )
  assert_eq(data.times[1120], "2020-01-01T00:01:24.000002003Z")
  assert_true(data.values == reference)
}

///|
test "long consecutive blockette-100 records still detect a full missing interval" {
  let channels = [test_channel(rate=40.0 / 3.0)]
  let raw = legacy_trace(2200, fractional=true)
  let joined = raw + legacy_trace(2200, fractional=true, minutes=2, seconds=45)
  let data = successful(calibrate(channels, joined, archive_band))
  assert_eq(data.times[2200], "2020-01-01T00:02:45.000000000Z")
  let gap = raw +
    legacy_trace(2200, fractional=true, minutes=2, seconds=45, ticks=750)
  let bad = calibrate(channels, gap, archive_band)
  err_has(bad, "gap")
  err_has(bad, "byte 8192")
}

///|
test "a 100-microsecond fixed header admits a rounded 30 Hz boundary and retains its recorded UTC" {
  let channels = [test_channel(rate=30.0)]
  let raw = legacy_trace(100)
  let continuous = raw + legacy_trace(100, seconds=3, ticks=3333)
  let data = successful(calibrate(channels, continuous, archive_band))
  assert_eq(data.times[100], "2020-01-01T00:00:03.333300000Z")
  let gap = raw + legacy_trace(100, seconds=3, ticks=3667)
  err_has(calibrate(channels, gap, archive_band), "gap")
}

///|
test "blockette-1001 timing precision distinguishes a 33-microsecond clock step" {
  let channels = [test_channel(rate=30.0)]
  let raw = legacy_trace(100, micros=0)
  let coarse = raw + legacy_trace(100, seconds=3, ticks=3333, micros=0)
  err_has(calibrate(channels, coarse, archive_band), "gap")
  let fine = raw + legacy_trace(100, seconds=3, ticks=3333, micros=33)
  let data = successful(calibrate(channels, fine, archive_band))
  assert_eq(data.times[100], "2020-01-01T00:00:03.333333000Z")
}

///|
test "coarse timestamp precision never hides missing samples at high sampling rates" {
  let raw = legacy_trace(3, factor=30000)
  let next = legacy_trace(3, factor=30000, ticks=2)
  err_has(
    calibrate([test_channel(rate=30000.0)], raw + next, archive_band),
    "gap",
  )
}

///|
test "an FFT cannot mix distinct record rates that individually match nominal metadata" {
  let raw = packet(0) + packet(1, rate=4.00000025)
  err_has(calibrate([test_channel()], raw, archive_band), "rate")
}
