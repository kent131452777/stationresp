///|
test "signed instrument time corrections traverse both sides of a positive leap second" {
  let midnight = UtcInstant::parse("2009-01-01T00:00:00Z").unwrap()
  let earlier = midnight.shift_ns(-10000L).unwrap()
  assert_eq(earlier.to_utc(), "2008-12-31T23:59:60.999990000Z")
  assert_true(earlier.shift_ns(10000L).unwrap() == midnight)
  let before = UtcInstant::parse("2008-12-31T23:59:59.9999Z").unwrap()
  assert_eq(
    before.shift_ns(100000L).unwrap().to_utc(),
    "2008-12-31T23:59:60.000000000Z",
  )
  assert_true(midnight.shift_ns(-1000100000L).unwrap() == before)
}

///|
test "signed corrections respect Gregorian limits and can span days" {
  let first = UtcInstant::parse("0001-01-01").unwrap()
  let last = UtcInstant::parse("9999-12-31T23:59:59.999999999Z").unwrap()
  assert_true(first.shift_ns(-1L) is Err(_))
  assert_true(last.shift_ns(1L) is Err(_))
  let start = UtcInstant::parse("2009-01-04").unwrap()
  assert_eq(
    start.shift_ns(-259200000000000L).unwrap().to_utc(),
    "2009-01-01T00:00:00.000000000Z",
  )
  assert_true(start.shift_ns(0L).unwrap() == start)
}
