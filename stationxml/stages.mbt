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
/// StationXML. Explicit coefficient slots are filled first. The remaining
/// terms retain their relative document order.
fn Element::indexed(
  self : Element,
  tag : String,
  attribute : String,
  coefficients~ : Bool,
) -> Array[Element] raise ReadError {
  let items = self.children.filter(e => e.name == tag)
  let numbered : Array[(Int32, Element)] = []
  let unnumbered = []
  let mut matches_zero = true
  let mut matches_one = true
  for pos, item in items {
    if item.attr(attribute) is Some(raw) {
      let index = item.integer(raw)
      guard index >= 0 else { raise item.error("negative \{attribute} index") }
      numbered.push((index, item))
      matches_zero = matches_zero && index == pos
      matches_one = matches_one && index - pos == 1
    } else {
      unnumbered.push(item)
    }
  }
  guard !numbered.is_empty() else { return items }
  numbered.sort_by_key(t => t.0)
  for i in 1..<numbered.length() {
    if numbered[i].0 == numbered[i - 1].0 {
      raise numbered[i].1.error("duplicate \{attribute} index \{numbered[i].0}")
    }
  }
  if !coefficients {
    // Root order does not change the transfer function. Partially labelled
    // roots have no unique sorted order, and poles can continue zero indexes.
    return if unnumbered.is_empty() { numbered.map(t => t.1) } else { items }
  }
  let first = numbered[0].0
  let last = numbered[numbered.length() - 1].0
  let n = items.length()
  let base = match (last < n, first > 0 && last <= n) {
    (true, false) => 0
    (false, true) => 1
    (true, true) if matches_zero => 0
    (true, true) if matches_one => 1
    _ => raise self.error("ambiguous or incomplete <\{tag}> indexes")
  }
  let mut explicit = 0
  Array::makei(n, pos => {
    if explicit < numbered.length() && numbered[explicit].0 - base == pos {
      let item = numbered[explicit].1
      explicit += 1
      item
    } else {
      unnumbered[pos - explicit]
    }
  })
}

///|
fn root_value(e : Element) -> @model.Cpx raise ReadError {
  e.check_fields(["Real", "Imaginary"])
  { re: e.required("Real").decimal(), im: e.required("Imaginary").decimal(), }
}

///|
fn table_point(e : Element) -> @model.TablePoint raise ReadError {
  e.check_fields(["Frequency", "Amplitude", "Phase"])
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
      e.check_fields(
        [
          "PzTransferFunctionType", "NormalizationFactor", "NormalizationFrequency",
          "Zero", "Pole",
        ],
        filter_base=true,
      )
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
        e.required("NormalizationFactor").decimal(empty=1.0),
        e.required("NormalizationFrequency").decimal(),
        e.indexed("Zero", "number", coefficients=false).map(root_value),
        e.indexed("Pole", "number", coefficients=false).map(root_value),
      )
    }
    "Coefficients" => {
      e.check_fields(
        ["CfTransferFunctionType", "Numerator", "Denominator"],
        filter_base=true,
      )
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
      e.check_fields(["Symmetry", "NumeratorCoefficient"], filter_base=true)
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
    "ResponseList" => {
      e.check_fields(["ResponseListElement"], filter_base=true)
      ResponseList(
        e.children.filter(p => p.name == "ResponseListElement").map(table_point),
      )
    }
    name => Unsupported(name)
  }
}

///|
fn decimation(e : Element) -> @model.Decimation raise ReadError {
  e.check_fields(["InputSampleRate", "Factor", "Offset", "Delay", "Correction"])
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
    delay: e.required("Delay").seconds(),
    correction: e.required("Correction").seconds(),
  }
}

///|
/// Delay and Correction are seconds in the response model. StationXML's
/// FloatType can also declare a unit on the numeric value.
fn Element::seconds(self : Element) -> Double raise ReadError {
  let value = self.decimal()
  guard self.attr("unit") is Some(unit) else { return value }
  let scale = match unit.trim().to_owned() {
    "" | "s" => 1.0
    "ms" => 1.0e-3
    "us" | "µs" | "μs" => 1.0e-6
    "ns" => 1.0e-9
    name =>
      match name.to_lower() {
        "second" | "seconds" | "sec" => 1.0
        "millisecond" | "milliseconds" | "msec" => 1.0e-3
        "microsecond" | "microseconds" | "usec" => 1.0e-6
        "nanosecond" | "nanoseconds" | "nsec" => 1.0e-9
        _ => raise self.error("unsupported time unit '\{unit}'")
      }
  }
  value * scale
}

///|
fn read_stage(e : Element) -> @model.Stage raise ReadError {
  e.no_text()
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
    Some(g) => {
      g.check_fields(["Value", "Frequency"])
      (g.required("Value").decimal(), g.required("Frequency").decimal())
    }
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
  e.check_fields(["InstrumentSensitivity", "InstrumentPolynomial", "Stage"])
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
