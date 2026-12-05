///|
fn inventory(contents : String) -> String {
  "<FDSNStationXML xmlns='http://www.fdsn.org/xml/station/1' schemaVersion='1.2'><Network code='XX'><Station code='AB'><Channel code='BHZ' locationCode=''>" +
  contents +
  "</Channel></Station></Network></FDSNStationXML>"
}

///|
test "prefixed inventory keeps parent epochs and ignores foreign lookalikes" {
  let xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<!-- names and attributes deliberately reuse station element names -->
    #|<s:FDSNStationXML xmlns:s="http://www.fdsn.org/xml/station/1" xmlns:x="urn:extension" schemaVersion="1.2">
    #|  <s:Network code="I&#x55;" startDate="1988-01-01T00:00:00Z">
    #|    <s:Station x:code="INVALID" code="ANMO" endDate="2012-02-01T00:00:00Z">
    #|      <x:Channel code="WRONG"><s:Channel code="ALSO_WRONG"/></x:Channel>
    #|      <s:Channel code="BHZ" locationCode="" startDate="2008-06-30T20:00:00Z" endDate="2011-02-18T19:11:00Z">
    #|        <x:SampleRate>4000</x:SampleRate>
    #|        <s:SampleRate> 2<!-- split text -->E+1 </s:SampleRate>
    #|        <s:Response><s:InstrumentSensitivity>
    #|          <s:Value>+3.27511E9</s:Value><s:Frequency>.02</s:Frequency>
    #|          <s:InputUnits><s:Name><![CDATA[m/s]]></s:Name></s:InputUnits>
    #|          <s:OutputUnits><s:Name>v&amp;c</s:Name></s:OutputUnits>
    #|        </s:InstrumentSensitivity></s:Response>
    #|      </s:Channel>
    #|      <s:Channel code="BHN" locationCode="10"/>
    #|    </s:Station>
    #|  </s:Network>
    #|</s:FDSNStationXML>
  let result = parse(xml)
  guard result is Ok([first, second]) else {
    fail("unexpected inventory: \{repr(result)}")
  }
  assert_eq([first.network, first.station, first.location, first.channel], [
    "IU", "ANMO", "", "BHZ",
  ])
  assert_eq(first.epoch, {
    start: Some("2008-06-30T20:00:00Z"),
    end: Some("2011-02-18T19:11:00Z"),
  })
  assert_eq(first.parents, [
    { start: Some("1988-01-01T00:00:00Z"), end: None, },
    { start: None, end: Some("2012-02-01T00:00:00Z"), },
  ])
  assert_eq(first.sample_rate, Some(20.0))
  assert_eq(
    first.sensitivity,
    Some({
      value: 3275110000.0,
      frequency: 0.02,
      input_unit: "m/s",
      output_unit: "v&c",
    }),
  )
  assert_eq([second.channel, second.location], ["BHN", "10"])
  assert_eq(
    (second.sample_rate, second.sensitivity, second.stages),
    (None, None, []),
  )
}

///|
test "default namespaces can be rebound by an extension" {
  let xml = inventory(
    "<Response xmlns='urn:vendor'><InstrumentSensitivity/></Response><SampleRate>5e-2</SampleRate>",
  )
  let result = parse(xml)
  guard result is Ok([ch]) else {
    fail("unexpected inventory: \{repr(result)}")
  }
  assert_eq((ch.sample_rate, ch.sensitivity), (Some(0.05), None))
}

///|
test "invalid documents, missing NSLC, duplicate sample rates and bad decimal data are errors" {
  for
    xml in [
      "<html/>",
      "<FDSNStationXML xmlns='urn:other'/>",
      inventory("").replace(old="code='XX'", new=""),
      inventory("").replace(old="locationCode=''", new=""),
      inventory("").replace(old="code='BHZ'", new="code='&invalid;'"),
      inventory("").replace(old="</Station>", new="</Network>"),
      inventory("<SampleRate>20</SampleRate><SampleRate>2</SampleRate>"),
      inventory("<SampleRate>1_000</SampleRate>"),
      inventory("<SampleRate>1x</SampleRate>"),
      inventory("<SampleRate>1e999</SampleRate>"),
      inventory("<SampleRate><Value>20</Value></SampleRate>"),
      inventory(
        "<Response><InstrumentSensitivity><Value>4</Value></InstrumentSensitivity></Response>",
      ),
    ] {
    assert_true(parse(xml) is Err(_), msg="expected an error for \{xml}")
  }
}
