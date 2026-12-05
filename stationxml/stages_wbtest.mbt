///|
let stage_units = "<InputUnits><Name>m/s</Name></InputUnits><OutputUnits><Name>V</Name></OutputUnits>"

///|
let calibration = "<StageGain><Value>3.5</Value><Frequency>2.5e-1</Frequency></StageGain>"

///|
fn stage_xml(n : Int32, body : String, gain~ : String = calibration) -> String {
  "<Stage number='\{n}'>\{body}\{gain}</Stage>"
}

///|
fn stages_xml(body : String) -> String {
  inventory("<Response>\{body}</Response>")
}

///|
fn read_stages(body : String) -> Array[@model.Stage] raise {
  let result = parse(stages_xml(body))
  guard result is Ok([ch]) else {
    fail("unexpected inventory: \{repr(result)}")
  }
  ch.stages
}

///|
test "PZ curves retain domain, A0, reference frequency and numbered complex roots" {
  let roots =
    #|<NormalizationFactor>+1.125e2</NormalizationFactor><NormalizationFrequency>2e-2</NormalizationFrequency>
    #|<Zero number="1"><Real>0</Real><Imaginary>2</Imaginary></Zero>
    #|<Zero number="0"><Real>0</Real><Imaginary>0</Imaginary></Zero>
    #|<Pole number="3"><Real>-0.5</Real><Imaginary>-1.5</Imaginary></Pole>
    #|<Pole number="2"><Real>-0.5</Real><Imaginary>1.5</Imaginary></Pole>
  for
    (kind, domain) in [
      ("LAPLACE (RADIANS/SECOND)", @model.LaplaceRadians),
      ("LAPLACE (HERTZ)", @model.LaplaceHertz),
      ("DIGITAL (Z-TRANSFORM)", @model.ZTransform),
    ] {
    let filter = "<PolesZeros>\{stage_units}<PzTransferFunctionType>\{kind}</PzTransferFunctionType>\{roots}</PolesZeros>"
    let stages = read_stages(stage_xml(1, filter))
    guard stages is [s] else { fail("expected one PZ stage") }
    assert_eq(
      s.filter,
      @model.PolesZeros(
        domain,
        112.5,
        0.02,
        [{ re: 0, im: 0, }, { re: 0, im: 2, }],
        [{ re: -0.5, im: 1.5, }, { re: -0.5, im: -1.5, }],
      ),
    )
    assert_eq(
      (s.input_unit, s.output_unit, s.gain, s.gain_frequency),
      ("m/s", "V", 3.5, 0.25),
    )
  }
}

///|
test "coefficient domains are explicit and numerator and denominator indexes are independent" {
  for
    (kind, domain) in [
      ("ANALOG (RADIANS/SECOND)", @model.LaplaceRadians),
      ("ANALOG (HERTZ)", @model.LaplaceHertz),
      ("DIGITAL", @model.ZTransform),
    ] {
    let terms =
      #|<Numerator number="2">5</Numerator><Numerator number="1">3</Numerator>
      #|<Denominator number="1">-0.2</Denominator><Denominator number="0">1</Denominator>
    let xml = "<Coefficients>\{stage_units}<CfTransferFunctionType>\{kind}</CfTransferFunctionType>\{terms}</Coefficients>"
    let stages = read_stages(stage_xml(1, xml))
    guard stages is [s] else { fail("expected one coefficients stage") }
    assert_eq(s.filter, @model.Coefficients(domain, [3, 5], [1, -0.2]))
  }
}

///|
test "FIR symmetry and decimation preserve the compact coefficients, offset and both time fields" {
  let decimation =
    #|<Decimation><InputSampleRate>4E1</InputSampleRate><Factor>4</Factor>
    #|<Offset>2</Offset><Delay>.125</Delay><Correction>-.25</Correction></Decimation>
  for
    (code, symmetry) in [
      ("NONE", @model.Asymmetric),
      ("EVEN", @model.Even),
      ("ODD", @model.Odd),
    ] {
    let fir = "<FIR>\{stage_units}<Symmetry>\{code}</Symmetry><NumeratorCoefficient i='2'>.75</NumeratorCoefficient><NumeratorCoefficient i='1'>.25</NumeratorCoefficient></FIR>"
    let stages = read_stages(stage_xml(1, fir + decimation))
    guard stages is [s] else { fail("expected one FIR stage") }
    assert_eq(s.filter, @model.Fir(symmetry, [0.25, 0.75]))
    assert_eq(
      s.decimation,
      Some({
        input_rate: 40,
        factor: 4,
        offset: 2,
        delay: 0.125,
        correction: -0.25,
      }),
    )
  }
}

///|
test "tables and gain-only stages survive independent of stage document order" {
  let table =
    #|<ResponseListElement><Frequency>1</Frequency><Amplitude>2.5</Amplitude><Phase>-90</Phase></ResponseListElement>
    #|<ResponseListElement><Frequency>2</Frequency><Amplitude>1</Amplitude><Phase>15</Phase></ResponseListElement>
  let s1 = stage_xml(1, "<ResponseList>\{stage_units}\{table}</ResponseList>")
  let stages = read_stages(stage_xml(2, "") + s1)
  guard stages is [first, second] else { fail("expected two stages") }
  assert_eq(first.number, 1)
  assert_eq(
    first.filter,
    @model.ResponseList([
      { frequency: 1, amplitude: 2.5, phase: -90, },
      { frequency: 2, amplitude: 1, phase: 15, },
    ]),
  )
  assert_eq(
    (second.number, second.filter, second.input_unit, second.gain),
    (2, @model.GainOnly, "", 3.5),
  )
}

///|
test "nonlinear and unrecognized StationXML filters remain explicitly unsupported" {
  let poly = "<Polynomial>\{stage_units}<ApproximationType>MACLAURIN</ApproximationType></Polynomial>"
  let stages = read_stages(
    "<InstrumentPolynomial>\{stage_units}</InstrumentPolynomial>" +
    stage_xml(1, poly, gain="") +
    stage_xml(2, "<NewFilter>\{stage_units}</NewFilter>"),
  )
  guard stages is [polynomial, future] else {
    fail("expected both metadata stages")
  }
  assert_eq(
    (polynomial.filter, polynomial.input_unit),
    (@model.Unsupported("Polynomial"), "m/s"),
  )
  assert_eq(future.filter, @model.Unsupported("NewFilter"))
  let overall = parse(
    stages_xml("<InstrumentPolynomial>\{stage_units}</InstrumentPolynomial>"),
  )
  assert_true(
    overall is Err(message) && message.contains("InstrumentPolynomial"),
  )
}

///|
test "ambiguous or incomplete stages fail before producing a response" {
  let fir = "<FIR>\{stage_units}<Symmetry>ODD</Symmetry><NumeratorCoefficient i='0'>1</NumeratorCoefficient><NumeratorCoefficient i='1'>2</NumeratorCoefficient></FIR>"
  let normal = stage_xml(1, fir)
  for
    (old, new) in [
      ("i='1'", "i='0'"),
      ("i='1'", "i='4'"),
      ("i='0'", "i='-1'"),
      ("number='1'", "number='1_0'"),
      ("number='1'", "number='0'"),
      ("<Symmetry>ODD</Symmetry>", "<Symmetry>UNSPECIFIED</Symmetry>"),
      ("</FIR>", "</FIR><Coefficients/>"),
      ("<Frequency>2.5e-1</Frequency>", ""),
      (calibration, ""),
      ("</Stage>", "</Stage>" + stage_xml(1, "")),
      ("</InputUnits>", "</InputUnits><InputUnits><Name>m</Name></InputUnits>"),
    ] {
    let xml = stages_xml(normal.replace(old~, new~))
    assert_true(parse(xml) is Err(_), msg="expected an error for \{xml}")
  }
}
