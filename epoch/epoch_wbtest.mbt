///|
fn station(
  start : String?,
  end : String?,
  parents~ : Array[@model.Epoch] = [],
) -> @model.Channel {
  {
    network: "IU",
    source_id: None,
    station: "ANMO",
    location: "",
    channel: "BHZ",
    epoch: { start, end, },
    parents,
    sample_rate: Some(20.0),
    sensitivity: None,
    stages: [],
  }
}

///|
test "select an epoch by absolute instant across time zones and midnight" {
  let a = station(Some("2009-01-01"), Some("2010-03-01T00:00:00Z"))
  let b = station(Some("2010-03-01T00:00:00Z"), None)
  assert_true(
    select([a, b], "IU.ANMO..BHZ", "2010-02-28T18:59:59.999999999-05:00").unwrap().epoch.start ==
    Some("2009-01-01"),
  )
  assert_true(
    select([b, a], "IU.ANMO..BHZ", "2010-03-01T01:00:00+01:00").unwrap().epoch.start ==
    Some("2010-03-01T00:00:00Z"),
  )
}

///|
test "parent epochs, ambiguity and a missing channel are reported" {
  let a = station(None, None, parents=[
    { start: Some("2010-02-28"), end: Some("2011-01-01"), },
  ])
  assert_true(select([a], "IU.ANMO..BHZ", "2010-02-27") is Err(_))
  assert_true(select([a, a], "IU.ANMO..BHZ", "2010-03-03") is Err(_))
  assert_true(select([a], "IU.ANMO.00.BHZ", "2010-03-03") is Err(_))
  assert_true(select([a], "IU.ANMO..BHZ", "2011-01-01") is Ok(_))
}

///|
test "Gregorian dates, timezone and fractional-second precision" {
  assert_true(
    compare_time(
      "2000-02-29T00:00:00.123456789Z", "2000-02-29T02:00:00.123456789+02:00",
    ) ==
    Ok(0),
  )
  assert_true(
    compare_time("2016-12-31T23:59:59.999Z", "2016-12-31T23:59:60Z") == Ok(-1),
  )
  assert_true(compare_time("2016-12-31T23:59:60.999Z", "2017-01-01") == Ok(-1))
  for
    bad in [
      "1900-02-29", "2024-02-30", "2024-01-01T12:60:00Z", "2024-01-01T00:00:00+14:01",
      "2024-01-01T00:00:00.1234567891Z",
    ] {
    assert_true(compare_time(bad, "2010-01-01") is Err(_))
  }
}
