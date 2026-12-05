///|
const STATION_NAMESPACE = "http://www.fdsn.org/xml/station/1"

///|
priv suberror ReadError {
  Invalid(String)
}

///|
/// The reader retains requested fields only for the active channel.
/// NamespaceReader validates the XML, including omitted subtrees.
priv struct Element {
  name : String
  attributes : Array[@xml.NamespaceAttribute]
  line : Int32
  children : Array[Element]
  text : StringBuilder
}

///|
fn Element::new(e : @xml.NamespaceElement, line : Int32) -> Element {
  {
    name: e.name.local_name,
    attributes: e.attributes,
    line,
    children: [],
    text: StringBuilder(),
  }
}

///|
fn Element::error(self : Element, detail : String) -> ReadError {
  Invalid("StationXML line \{self.line}, <\{self.name}>: \{detail}")
}

///|
fn Element::attr(self : Element, name : String) -> String? {
  for attr in self.attributes {
    if attr.name.namespace_uri is None && attr.name.local_name == name {
      return Some(attr.value)
    }
  }
  None
}

///|
fn Element::required_attr(
  self : Element,
  name : String,
) -> String raise ReadError {
  guard self.attr(name) is Some(value) else {
    raise self.error("missing attribute \{name}")
  }
  value
}

///|
fn Element::code(self : Element) -> String raise ReadError {
  let value = self.required_attr("code")
  guard !value.trim().is_empty() else { raise self.error("empty code") }
  value
}

///|
fn Element::epoch(self : Element) -> @model.Epoch {
  { start: self.attr("startDate"), end: self.attr("endDate"), }
}

///|
fn Element::one(self : Element, name : String) -> Element? raise ReadError {
  let mut found = None
  for child in self.children {
    if child.name == name {
      guard found is None else {
        raise child.error("duplicate child of <\{self.name}>")
      }
      found = Some(child)
    }
  }
  found
}

///|
fn Element::required(self : Element, name : String) -> Element raise ReadError {
  guard self.one(name) is Some(child) else {
    raise self.error("missing <\{name}>")
  }
  child
}

///|
fn Element::value(self : Element) -> String raise ReadError {
  guard self.children.is_empty() else {
    raise self.error("expected text content")
  }
  self.text.to_string().trim(chars=" \t\r\n").to_owned()
}

///|
fn Element::decimal(self : Element, empty? : Double) -> Double raise ReadError {
  let text = self.value()
  if text.is_empty() && empty is Some(value) {
    return value
  }
  guard text.all(c => c.is_ascii_digit() || c is ('+' | '-' | '.' | 'e' | 'E')) else {
    raise self.error("invalid decimal '\{text}'")
  }
  let number = @string.parse_double(text) catch {
    _ => raise self.error("invalid decimal '\{text}'")
  }
  guard number.is_finite() else {
    raise self.error("nonfinite decimal '\{text}'")
  }
  number
}

///|
fn Element::unit_name(self : Element, name : String) -> String raise ReadError {
  let unit = self.required(name)
  unit.check_fields(["Name", "Description"])
  unit.required("Name").value()
}

///|
fn Element::no_text(self : Element) -> Unit raise ReadError {
  guard self.text.to_string().trim(chars=" \t\r\n").is_empty() else {
    raise self.error("unexpected character data")
  }
}

///|
/// Foreign extension elements have already been skipped by the namespace
/// reader. Check standard child names where a typo could change a response.
fn Element::check_fields(
  self : Element,
  permitted : ReadOnlyArray[String],
  filter_base~ : Bool = false,
) -> Unit raise ReadError {
  self.no_text()
  for e in self.children {
    if filter_base && e.name is ("InputUnits" | "OutputUnits" | "Description") {
      continue
    }
    guard permitted.contains(e.name) else {
      raise e.error("unexpected child of <\{self.name}>")
    }
  }
}

///|
fn sensitivity(e : Element) -> @model.Sensitivity raise ReadError {
  e.check_fields([
    "Value", "Frequency", "InputUnits", "OutputUnits", "FrequencyStart", "FrequencyEnd",
    "FrequencyDBVariation",
  ])
  {
    value: e.required("Value").decimal(),
    frequency: e.required("Frequency").decimal(),
    input_unit: e.unit_name("InputUnits"),
    output_unit: e.unit_name("OutputUnits"),
  }
}

///|
priv struct Scope {
  code : String
  epoch : @model.Epoch
}

///|
fn Element::scope(self : Element) -> Scope raise ReadError {
  { code: self.code(), epoch: self.epoch(), }
}

///|
priv enum Frame {
  Root
  Network(Scope)
  Station(Scope, Scope)
  Channel(Scope, Scope, Element)
  Field(Element)
  Ignored
}

///|
fn enter(
  e : @xml.NamespaceElement,
  line : Int32,
  parent : Frame?,
  angles~ : Bool,
) -> Frame raise ReadError {
  let name = e.name.local_name
  let is_station = e.name.namespace_uri == Some(STATION_NAMESPACE)
  if parent is None {
    guard is_station && name == "FDSNStationXML" else {
      raise Invalid(
        "StationXML line \{line}: expected <FDSNStationXML> in namespace \{STATION_NAMESPACE}",
      )
    }
    return Root
  }
  guard is_station else { return Ignored }
  match (parent, name) {
    (Some(Root), "Network") => Network(Element::new(e, line).scope())
    (Some(Network(network)), "Station") =>
      Station(network, Element::new(e, line).scope())
    (Some(Station(network, station)), "Channel") =>
      Channel(network, station, Element::new(e, line))
    (Some(Channel(_, _, _)), "Azimuth" | "Dip") if !angles => Ignored
    (
      Some(Channel(_, _, p)),
      "SampleRate"
      | "SampleRateRatio"
      | "Response"
      | "Azimuth"
      | "Dip",
    )
    | (Some(Field(p)), _) => {
      let child = Element::new(e, line)
      p.children.push(child)
      Field(child)
    }
    (Some(Ignored), _) => Ignored
    (_, "Network" | "Station" | "Channel" | "Response" | "Stage") =>
      raise Invalid("StationXML line \{line}: misplaced <\{name}>")
    _ => Ignored
  }
}

///|
fn read_channel(
  network : Scope,
  station : Scope,
  node : Element,
) -> @model.Channel raise ReadError {
  let response = node.one("Response")
  let reported = response
    .bind(e => e.one("InstrumentSensitivity"))
    .map(sensitivity)
  {
    source_id: node.attr("sourceID"),
    network: network.code,
    station: station.code,
    location: node.required_attr("locationCode"),
    channel: node.code(),
    epoch: node.epoch(),
    parents: [network.epoch, station.epoch],
    sample_rate: channel_rate(node),
    sensitivity: reported,
    stages: response.map(read_staged_response).unwrap_or([]),
  }
}

///|
fn[T] read_inventory(
  text : String,
  build : (Scope, Scope, Element) -> T raise ReadError,
  angles~ : Bool = false,
) -> Result[Array[T], String] {
  let reader = @xml.NamespaceReader::from_string(text)
  let stack : Array[Frame] = []
  let channels = []
  fn finish(frame : Frame) -> Unit raise ReadError {
    if frame is Channel(network, station, node) {
      channels.push(build(network, station, node))
    }
  }
  try {
    while true {
      let event = reader.read_event() catch {
        e => raise Invalid(e.to_string())
      }
      match event.kind {
        Start(e) =>
          stack.push(enter(e, event.span.start.line, stack.last(), angles~))
        Empty(e) =>
          finish(enter(e, event.span.start.line, stack.last(), angles~))
        End(_) => if stack.pop() is Some(frame) { finish(frame) }
        Text(s) | CData(s) =>
          if stack.last() is Some(Field(node)) {
            node.text.write_string(s)
          }
        Eof => break
        _ => ()
      }
    }
    Ok(channels)
  } catch {
    Invalid(message) => Err(message)
  }
}

///|
/// Read the channel epochs and instrument responses in an FDSN StationXML
/// 1.x document. Empty location codes and both parent epochs are retained.
pub fn parse(text : String) -> Result[Array[@model.Channel], String] {
  read_inventory(text, read_channel)
}
