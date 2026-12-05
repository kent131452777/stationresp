///|
fn Element::integer(self : Element, text : String) -> Int32 raise ReadError {
  let literal = text.trim(chars=" \t\r\n")
  guard literal.iter().all(c => c.is_ascii_digit() || c is ('-' | '+')) else {
    raise self.error("invalid integer '\{text}'")
  }
  @string.parse_int(literal, radix=10) catch {
    _ => raise self.error("invalid integer '\{text}'")
  }
}

///|
/// Both zero-based and one-based coefficient numbering occur in published
/// StationXML. Unnumbered terms retain document order. Mixing the two forms is
/// unambiguous when every supplied index agrees with that order.
fn Element::indexed(
  self : Element,
  tag : String,
  attribute : String,
  coefficients~ : Bool,
) -> Array[Element] raise ReadError {
  let items = self.children.filter(e => e.name == tag)
  let numbered : Array[(Int32, Element)] = []
  let mut first_base = None
  let mut aligned = true
  for pos, item in items {
    if item.attr(attribute) is Some(raw) {
      let index = item.integer(raw)
      guard index >= 0 else { raise item.error("negative \{attribute} index") }
      numbered.push((index, item))
      let base = index - pos
      if first_base is Some(previous) {
        aligned = aligned && previous == base
      } else {
        first_base = Some(base)
      }
    }
  }
  guard !numbered.is_empty() else { return items }
  if numbered.length() != items.length() {
    guard aligned && (!coefficients || first_base is (Some(0) | Some(1))) else {
      raise self.error("inconsistent partial numbering of <\{tag}>")
    }
    return items
  }
  numbered.sort_by_key(t => t.0)
  let base = numbered[0].0
  if coefficients && base > 1 {
    raise self.error("<\{tag}> indexes must begin at zero or one")
  }
  for pos, item in numbered {
    if pos > 0 && numbered[pos - 1].0 == item.0 {
      raise item.1.error("duplicate \{attribute} index \{item.0}")
    }
    if coefficients && item.0 - base != pos {
      raise item.1.error("gap in coefficient indexes")
    }
  }
  numbered.map(t => t.1)
}

///|
fn root_value(e : Element) -> @model.Cpx raise ReadError {
  { re: e.required("Real").decimal(), im: e.required("Imaginary").decimal(), }
}

///|
fn table_point(e : Element) -> @model.TablePoint raise ReadError {
  {
    frequency: e.required("Frequency").decimal(),
    amplitude: e.required("Amplitude").decimal(),
    phase: e.required("Phase").decimal(),
  }
}

///|
fn filter_of(e : Element) -> @model.Filter raise ReadError {
  match e.name {
    "PolesZeros" => {
      let kind = e.required("PzTransferFunctionType").value()
      let domain : @model.Domain = match kind {
        "LAPLACE (RADIANS/SECOND)" => LaplaceRadians
        "LAPLACE (HERTZ)" => LaplaceHertz
        "DIGITAL (Z-TRANSFORM)" => ZTransform
        _ =>
          raise e.error("unknown poles and zeros transfer function '\{kind}'")
      }
      PolesZeros(
        domain,
        e.required("NormalizationFactor").decimal(),
        e.required("NormalizationFrequency").decimal(),
        e.indexed("Zero", "number", coefficients=false).map(root_value),
        e.indexed("Pole", "number", coefficients=false).map(root_value),
      )
    }
    "Coefficients" => {
      let kind = e.required("CfTransferFunctionType").value()
      let domain : @model.Domain = match kind {
        "ANALOG (RADIANS/SECOND)" => LaplaceRadians
        "ANALOG (HERTZ)" => LaplaceHertz
        "DIGITAL" => ZTransform
        _ => raise e.error("unknown coefficients transfer function '\{kind}'")
      }
      Coefficients(
        domain,
        e
        .indexed("Numerator", "number", coefficients=true)
        .map(n => n.decimal()),
        e
        .indexed("Denominator", "number", coefficients=true)
        .map(n => n.decimal()),
      )
    }
    "FIR" => {
      let code = e.required("Symmetry").value()
      let symmetry : @model.Symmetry = match code {
        "NONE" => Asymmetric
        "ODD" => Odd
        "EVEN" => Even
        _ => raise e.error("unknown FIR symmetry '\{code}'")
      }
      Fir(
        symmetry,
        e
        .indexed("NumeratorCoefficient", "i", coefficients=true)
        .map(n => n.decimal()),
      )
    }
    "ResponseList" =>
      ResponseList(
        e.children.filter(p => p.name == "ResponseListElement").map(table_point),
      )
    name => Unsupported(name)
  }
}

///|
fn decimation(e : Element) -> @model.Decimation raise ReadError {
  let factor_node = e.required("Factor")
  let factor = factor_node.integer(factor_node.value())
  let offset_node = e.required("Offset")
  let offset = offset_node.integer(offset_node.value())
  guard factor > 0 && offset >= 0 && offset < factor else {
    raise e.error(
      "decimation requires a positive factor and an offset within the factor",
    )
  }
  {
    input_rate: e.required("InputSampleRate").decimal(),
    factor,
    offset,
    delay: e.required("Delay").decimal(),
    correction: e.required("Correction").decimal(),
  }
}

///|
fn read_stage(e : Element) -> @model.Stage raise ReadError {
  let number = e.integer(e.required_attr("number"))
  guard number > 0 else { raise e.error("stage number must be positive") }
  let mut filter = @model.GainOnly
  let mut input_unit = ""
  let mut output_unit = ""
  for child in e.children {
    if child.name is ("Decimation" | "StageGain") {
      continue
    }
    guard filter is GainOnly else {
      raise child.error("multiple filters in stage \{number}")
    }
    filter = filter_of(child)
    if filter is Unsupported(_) {
      input_unit = child
        .one("InputUnits")
        .map(u => u.required("Name").value())
        .unwrap_or("")
      output_unit = child
        .one("OutputUnits")
        .map(u => u.required("Name").value())
        .unwrap_or("")
    } else {
      input_unit = child.unit_name("InputUnits")
      output_unit = child.unit_name("OutputUnits")
    }
  }
  let (gain, gain_frequency) = match e.one("StageGain") {
    Some(g) =>
      (g.required("Value").decimal(), g.required("Frequency").decimal())
    // A Polynomial stage has no StageGain in the StationXML schema.
    None if filter is Unsupported(_) => (1.0, 0.0)
    None => raise e.error("missing <StageGain> in stage \{number}")
  }
  {
    number,
    gain,
    gain_frequency,
    input_unit,
    output_unit,
    filter,
    decimation: e.one("Decimation").map(decimation),
  }
}

///|
fn read_staged_response(e : Element) -> Array[@model.Stage] raise ReadError {
  let stages = e.children.filter(s => s.name == "Stage").map(read_stage)
  stages.sort_by_key(s => s.number)
  for i in 1..<stages.length() {
    if stages[i].number == stages[i - 1].number {
      raise e.error("duplicate stage number \{stages[i].number}")
    }
  }
  if e.one("InstrumentPolynomial") is Some(poly) {
    if e.one("InstrumentSensitivity") is Some(_) {
      raise poly.error(
        "InstrumentPolynomial conflicts with InstrumentSensitivity",
      )
    }
    guard stages.any(s => s.filter is Unsupported("Polynomial")) else {
      raise poly.error(
        "unsupported InstrumentPolynomial without a Polynomial stage",
      )
    }
  }
  stages
}
