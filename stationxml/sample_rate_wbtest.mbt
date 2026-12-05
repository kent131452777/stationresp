///|
fn sample_ratio(samples : String, seconds : String) -> String {
  "<SampleRateRatio><NumberSamples>\{samples}</NumberSamples><NumberSeconds>\{seconds}</NumberSeconds></SampleRateRatio>"
}

///|
test "twice-daily sampling recovers exact midnight and noon intervals from the reported ratio" {
  let ratio = sample_ratio("2", "86400")
  for
    scalar in [
      "<SampleRate>0.000023148</SampleRate>", "<SampleRate>2.3148E-5</SampleRate>",
      "",
    ] {
    let result = parse(inventory(scalar + ratio))
    guard result is Ok([{ sample_rate: Some(rate), .. }]) else {
      fail(repr(result))
    }
    assert_eq(rate, 1.0 / 43200.0)
    assert_eq(1.0 / rate, 43200.0)
    assert_eq(2.0 / rate, 86400.0)
  }
}

///|
test "integer sample ratios support large counters and do not change agreeing or standalone rates" {
  let long_factor = "0".repeat(325)
  for
    (body, expected) in [
      (
        "<SampleRate>2E+01</SampleRate>" +
        sample_ratio("+40000000000", "2000000000"),
        20.0,
      ),
      ("<SampleRate>20</SampleRate>", 20.0),
      ("<SampleRate>0</SampleRate>", 0.0),
      (
        "<SampleRate>0.33333333333333331</SampleRate>" + sample_ratio("1", "3"),
        1.0 / 3.0,
      ),
      (sample_ratio("2" + long_factor, "1" + long_factor), 2.0),
      (sample_ratio("9007199254740993", "3"), 3002399751580331.0),
      (sample_ratio("9007199254740995", "9007199254740992"), 1.0000000000000004),
      ("<SampleRate>0.04</SampleRate>" + sample_ratio("35", "1000"), 0.035),
    ] {
    let result = parse(inventory(body))
    guard result is Ok([channel]) else { fail(repr(result)) }
    assert_eq(channel.sample_rate, Some(expected))
  }
}

///|
test "invalid counts, duplicate or incomplete ratios and contradictory scalar rates are diagnosed" {
  for
    body in [
      sample_ratio("0", "60"),
      sample_ratio("20", "0"),
      sample_ratio("-1", "-2"),
      sample_ratio("1.2", "3"),
      sample_ratio("2", "1e3"),
      sample_ratio("1_000", "60"),
      "<SampleRateRatio><NumberSamples>2</NumberSamples></SampleRateRatio>",
      sample_ratio("2", "3") + sample_ratio("2", "3"),
      "<SampleRate>20.0</SampleRate>" + sample_ratio("201", "10"),
      "<SampleRate>0</SampleRate>" + sample_ratio("1", "3"),
      sample_ratio("1" + "0".repeat(400), "1"),
      sample_ratio("1", "1" + "0".repeat(400)),
    ] {
    assert_true(
      parse(inventory(body)) is Err(message) && !message.is_empty(),
      msg=body,
    )
  }
}

///|
test "extended and custom channel source IDs retain the authored URI" {
  for id in ["FDSN:XX_AB__H_PRESSURE_VERTICAL", "urn:sensors:probe/A%2FB"] {
    let xml = inventory("").replace(
      old="locationCode=''",
      new="locationCode='' sourceID='\{id}'",
    )
    guard parse(xml) is Ok([ch]) else {
      fail("unable to read explicit sourceID")
    }
    assert_eq(ch.source_id, Some(id))
  }
  let foreign = inventory("").replace(
    old="locationCode=''",
    new="locationCode='' xmlns:v='urn:vendor' v:sourceID='wrong'",
  )
  guard parse(foreign) is Ok([ch]) else { fail("unable to read channel") }
  assert_eq(ch.source_id, None)
}
