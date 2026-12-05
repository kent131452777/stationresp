///|
test "only StationXML angles on the channel determine its tilted axis" {
  let xml =
    #|<s:FDSNStationXML xmlns:s="http://www.fdsn.org/xml/station/1" xmlns:x="urn:instrument">
    #|  <s:Network code="XX"><s:Station code="AB"><s:Channel code="BH1" locationCode="">
    #|    <x:Azimuth>17</x:Azimuth><x:Mount><s:Dip>81</s:Dip></x:Mount>
    #|    <s:Sensor><s:Azimuth>19</s:Azimuth></s:Sensor>
    #|    <s:Azimuth unit="DEGREES"> 135.5 </s:Azimuth>
    #|    <s:Dip x:unit="RADIANS">-3.25E1</s:Dip>
    #|    <s:SampleRate>40</s:SampleRate>
    #|  </s:Channel></s:Station></s:Network>
    #|</s:FDSNStationXML>
  let result = parse_oriented(xml)
  guard result is Ok([axis]) else { fail(repr(result)) }
  assert_eq((axis.azimuth, axis.dip), (Some(135.5), Some(-32.5)))
  assert_eq(
    (axis.channel.channel, axis.channel.sample_rate),
    ("BH1", Some(40.0)),
  )
}

///|
test "angle bounds include both verticals and preserve absent or zero components" {
  for
    (fields, azimuth, dip) in [
      ("<Azimuth>0</Azimuth><Dip>-90</Dip>", Some(0.0), Some(-90.0)),
      (
        "<Azimuth>359.999999</Azimuth><Dip>+90</Dip>",
        Some(359.999999),
        Some(90.0),
      ),
      ("<Azimuth>0</Azimuth>", Some(0.0), None),
      ("<Dip>0</Dip>", None, Some(0.0)),
      ("", None, None),
    ] {
    let result = parse_oriented(inventory(fields))
    guard result is Ok([axis]) else { fail(repr(result)) }
    assert_eq((axis.azimuth, axis.dip), (azimuth, dip))
  }
}

///|
test "orientation is attached to each channel occurrence across station epochs" {
  let xml =
    #|<FDSNStationXML xmlns="http://www.fdsn.org/xml/station/1">
    #|  <Network code="XX" startDate="2010-01-01T00:00:00Z">
    #|    <Station code="AB" endDate="2020-01-01T00:00:00Z">
    #|      <Channel code="BH1" locationCode="" sourceID="urn:test:axis"><Azimuth>30</Azimuth><Dip>0</Dip></Channel>
    #|    </Station>
    #|    <Station code="AB" startDate="2020-01-01T00:00:00Z">
    #|      <Channel code="BH1" locationCode="" sourceID="urn:test:axis"><Azimuth>45</Azimuth><Dip>10</Dip></Channel>
    #|      <Channel code="BH1" locationCode="" sourceID="urn:test:axis"><Azimuth>90</Azimuth><Dip>-20</Dip></Channel>
    #|    </Station>
    #|  </Network>
    #|</FDSNStationXML>
  let result = parse_oriented(xml)
  guard result is Ok([first, second, third]) else { fail(repr(result)) }
  assert_eq(
    [
      (first.azimuth, first.dip),
      (second.azimuth, second.dip),
      (third.azimuth, third.dip),
    ],
    [
      (Some(30.0), Some(0.0)),
      (Some(45.0), Some(10.0)),
      (Some(90.0), Some(-20.0)),
    ],
  )
  assert_eq(first.channel.parents[1].end, Some("2020-01-01T00:00:00Z"))
  assert_eq(second.channel.parents[1].start, Some("2020-01-01T00:00:00Z"))
  assert_eq(parse(xml), Ok([first.channel, second.channel, third.channel]))
}

///|
test "oriented import diagnoses invalid angles while scalar import still reads the response" {
  let response = "<SampleRate>40</SampleRate><Response>\{stage_xml(1, "")}</Response>"
  let scalar = parse(inventory(response))
  guard scalar is Ok([{ stages: [stage], .. }]) else { fail(repr(scalar)) }
  assert_eq(stage.gain, 3.5)
  for
    (field, body) in [
      ("Azimuth", "<Azimuth>360</Azimuth>"),
      ("Azimuth", "<Azimuth>-0.1</Azimuth>"),
      ("Dip", "<Dip>-90.001</Dip>"),
      ("Dip", "<Dip>90.001</Dip>"),
      ("Azimuth", "<Azimuth>13</Azimuth><Azimuth>13</Azimuth>"),
      ("Dip", "<Dip>0</Dip><Dip>1</Dip>"),
      ("Azimuth", "<Azimuth unit='RADIANS'>1</Azimuth>"),
      ("Dip", "<Dip unit='degrees'>1</Dip>"),
      ("Azimuth", "<Azimuth/>"),
      ("Dip", "<Dip><Value>1</Value></Dip>"),
      ("Azimuth", "<Azimuth>NaN</Azimuth>"),
      ("Dip", "<Dip>1e999</Dip>"),
    ] {
    let xml = inventory(body + response)
    assert_eq(parse(xml), scalar)
    assert_true(
      parse_oriented(xml) is Err(message) && message.contains("<\{field}>"),
      msg=body,
    )
  }
}
