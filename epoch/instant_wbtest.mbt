///|
test "UTC instants normalize time zones and miniSEED ordinal dates to nanoseconds" {
  let reading = UtcInstant::from_ordinal(2000, 60, 3, 4, 5, 1).unwrap()
  assert_true(
    reading == UtcInstant::parse("2000-02-29T04:04:05.000000001+01:00").unwrap(),
  )
  assert_eq(reading.to_utc(), "2000-02-29T03:04:05.000000001Z")
  assert_eq(
    UtcInstant::from_ordinal(1900, 60, 0, 0, 0, 0).unwrap().to_utc(),
    "1900-03-01T00:00:00.000000000Z",
  )
  assert_true(UtcInstant::parse("2004-12-31T24:00Z") is Err(_))
  assert_eq(
    UtcInstant::parse("2004-12-31T24:00:00Z").unwrap().to_utc(),
    "2005-01-01T00:00:00.000000000Z",
  )
}

///|
test "nanosecond arithmetic crosses into and out of an inserted UTC second" {
  let before = UtcInstant::parse("2017-01-01T00:59:59.999999999+01:00").unwrap()
  let inserted = before.offset(0L, 1).unwrap()
  let midnight = before.offset(1L, 1).unwrap()
  assert_eq(inserted.to_utc(), "2016-12-31T23:59:60.000000000Z")
  assert_eq(midnight.to_utc(), "2017-01-01T00:00:00.000000000Z")
  assert_true(before < inserted && inserted < midnight)
  let last = UtcInstant::from_ordinal(2016, 366, 23, 59, 60, 999999999).unwrap()
  assert_true(last.offset(0L, 1).unwrap() == midnight)
  let old = UtcInstant::parse("1972-01-01").unwrap()
  assert_true(old.offset(1420156827L, 0).unwrap() == midnight)
}

///|
test "offset and ordinal constructors enforce the supported Gregorian range" {
  let first = UtcInstant::from_ordinal(1, 1, 0, 0, 0, 0).unwrap()
  let last = first.offset(315537897626L, 999999999).unwrap()
  assert_eq(first.to_utc(), "0001-01-01T00:00:00.000000000Z")
  assert_eq(last.to_utc(), "9999-12-31T23:59:59.999999999Z")
  assert_true(last.offset(0L, 1) is Err(_))
  assert_true(last.offset(9223372036854775807L, 0) is Err(_))
  assert_true(first.offset(-1L, 0) is Err(_))
  assert_true(first.offset(0L, 1000000000) is Err(_))
  assert_true(first.offset(0L, -1) is Err(_))
  assert_true(UtcInstant::parse("0001-01-01T00:00:00+00:01") is Err(_))
  assert_true(UtcInstant::parse("9999-12-31T24:00:00Z") is Err(_))
  assert_true(UtcInstant::parse("9999-12-31T23:59:59-01:00") is Err(_))
  assert_true(UtcInstant::from_ordinal(2017, 366, 0, 0, 0, 0) is Err(_))
  assert_true(UtcInstant::from_ordinal(0, 1, 0, 0, 0, 0) is Err(_))
  assert_true(UtcInstant::from_ordinal(10000, 1, 0, 0, 0, 0) is Err(_))
  assert_true(UtcInstant::from_ordinal(2016, 0, 0, 0, 0, 0) is Err(_))
  assert_true(UtcInstant::from_ordinal(2016, 366, 24, 0, 0, 0) is Err(_))
  assert_true(UtcInstant::from_ordinal(2016, 366, 0, 60, 0, 0) is Err(_))
  assert_true(UtcInstant::from_ordinal(2016, 366, 0, 0, 61, 0) is Err(_))
  assert_true(UtcInstant::from_ordinal(2016, 366, 23, 59, 59, -1) is Err(_))
  assert_true(UtcInstant::from_ordinal(2016, 365, 23, 59, 60, 0) is Err(_))
}
