///|
test "StationXML's declared default normalization applies to an empty NormalizationFactor" {
  let xml = "<PolesZeros>\{stage_units}<PzTransferFunctionType>LAPLACE (HERTZ)</PzTransferFunctionType><NormalizationFactor/><NormalizationFrequency>0</NormalizationFrequency></PolesZeros>"
  let stages = read_stages(stage_xml(1, xml))
  guard stages is [s] else { fail("expected one stage") }
  assert_eq(s.filter, @model.PolesZeros(@model.LaplaceHertz, 1, 0, [], []))
  assert_true(
    parse(
      stages_xml(
        stage_xml(1, xml.replace(old="<NormalizationFactor/>", new="")),
      ),
    )
    is Err(_),
  )
}

///|
test "declared decimation time units convert to seconds and unknown units are errors" {
  let xml =
    #|<Decimation><InputSampleRate>100</InputSampleRate><Factor>2</Factor><Offset>1</Offset>
    #|<Delay unit="ms">125</Delay><Correction unit="MICROSECONDS">-1000</Correction></Decimation>
  let stages = read_stages(stage_xml(1, xml))
  guard stages is [{ decimation: Some(d), .. }] else {
    fail("expected decimation")
  }
  assert_eq((d.delay, d.correction), (0.125, -0.001))
  for
    (old, new) in [
      ("ms", "samples"),
      ("<Offset>1", "<Offset>2"),
      ("<Factor>2", "<Factor>0"),
    ] {
    assert_true(
      parse(stages_xml(stage_xml(1, xml.replace(old~, new~)))) is Err(_),
    )
  }
}

///|
test "partially indexed FIR terms fill the remaining slots in authored order" {
  let fir =
    #|<Symmetry>NONE</Symmetry>
    #|<NumeratorCoefficient>2</NumeratorCoefficient><NumeratorCoefficient i="0">1</NumeratorCoefficient>
    #|<NumeratorCoefficient>3</NumeratorCoefficient>
  let stages = read_stages(stage_xml(1, "<FIR>\{stage_units}\{fir}</FIR>"))
  guard stages is [s] else { fail("expected FIR") }
  assert_eq(s.filter, @model.Fir(@model.Asymmetric, [1, 2, 3]))
}

///|
test "misspelled standard response terms cannot silently turn a filter into unity" {
  let cf = "<Coefficients>\{stage_units}<CfTransferFunctionType>DIGITAL</CfTransferFunctionType><Numrator>2</Numrator></Coefficients>"
  let pz = "<PolesZeros>\{stage_units}<PzTransferFunctionType>LAPLACE (HERTZ)</PzTransferFunctionType><NormalizationFactor>1</NormalizationFactor><NormalizationFrequency>0</NormalizationFrequency><Polee/></PolesZeros>"
  for
    body in [
      stage_xml(1, cf),
      stage_xml(1, pz),
      "<Stages>\{stage_xml(1, "")}</Stages>",
      stage_xml(1, "bad text"),
    ] {
    assert_true(
      parse(stages_xml(body)) is Err(_),
      msg="unexpectedly accepted \{body}",
    )
  }
  let foreign = cf.replace(
    old="<Numrator>2</Numrator>",
    new="<v:Numerator xmlns:v='urn:vendor'>9</v:Numerator>",
  )
  let stages = read_stages(stage_xml(1, foreign))
  guard stages is [s] else { fail("expected coefficient stage") }
  assert_eq(s.filter, @model.Coefficients(@model.ZTransform, [], []))
}
