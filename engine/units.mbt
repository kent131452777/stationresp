///|
/// Derivative order and number of reported length units per metre.
fn ground_unit(unit : String) -> (Int32, Double)? {
  let compact = unit.trim().replace_all(old=" ", new="")
  let (length, order) = match compact.split_once("/") {
    None => (compact, 0)
    Some((length, time)) => {
      let order = match
        time
        .to_upper()
        .replace_all(old="SEC", new="S")
        .replace_all(old="**", new="^") {
        "S" => 1
        "S^2" | "(S^2)" | "S/S" | "S2" | "S²" => 2
        _ => return None
      }
      (length, order)
    }
  }
  let scale = if length == "Mm" {
    1.0e-6
  } else {
    match length.to_upper() {
      "M" | "METRE" | "METRES" | "METER" | "METERS" => 1.0
      "KM" => 1.0e-3
      "CM" => 1.0e2
      "MM" => 1.0e3
      "UM" | "ΜM" | "µM" | "μM" => 1.0e6
      "NM" => 1.0e9
      _ => return None
    }
  }
  Some((order, scale))
}

///|
/// Recognize common StationXML aliases. SI prefixes and unrecognized names
/// retain their case, so "MV"/"mV" and "Pa"/"pA" remain distinct.
fn signal_unit(unit : String) -> StringView {
  let raw = unit.trim()
  match raw {
    "mV" | "mv" => "mV"
    "MV" => "MV"
    "pA" => "pA"
    _ =>
      match raw.to_upper() {
        "V" | "VOLT" | "VOLTS" => "V"
        "MILLIVOLT" | "MILLIVOLTS" => "mV"
        "MEGAVOLT" | "MEGAVOLTS" => "MV"
        "UV" | "ΜV" | "µV" | "μV" | "MICROVOLT" | "MICROVOLTS" => "uV"
        "NV" | "NANOVOLT" | "NANOVOLTS" => "nV"
        "COUNT" | "COUNTS" | "DIGITAL COUNT" | "DIGITAL COUNTS" => "count"
        "PA" | "PASCAL" | "PASCALS" => "Pa"
        "A" | "AMPERE" | "AMPERES" | "AMP" | "AMPS" => "A"
        "T" | "TESLA" | "TESLAS" => "T"
        _ => raw
      }
  }
}

///|
fn units_agree(output : String, input : String) -> Bool {
  if output.trim() == input.trim() {
    return true
  }
  match (ground_unit(output), ground_unit(input)) {
    (Some(a), Some(b)) => a == b
    (None, None) => signal_unit(output) == signal_unit(input)
    _ => false
  }
}

///|
priv struct UnitDeclaration {
  name : String
  location : String
}

///|
fn require_unit_agreement(
  left : UnitDeclaration,
  right : UnitDeclaration,
) -> Unit raise ResponseError {
  if !left.name.trim().is_empty() &&
    !right.name.trim().is_empty() &&
    !units_agree(left.name, right.name) {
    raise Invalid(
      "unit mismatch between \{left.location} '\{left.name}' and \{right.location} '\{right.name}'",
    )
  }
}

///|
/// Preserve the stage's label for diagnostics, and use the summary when the
/// stages supply no endpoint (as in a cascade consisting only of gains).
fn reconcile_endpoint(
  stage : UnitDeclaration?,
  overall : UnitDeclaration,
) -> UnitDeclaration raise ResponseError {
  if stage is Some(value) && !value.name.trim().is_empty() {
    require_unit_agreement(value, overall)
    value
  } else {
    overall
  }
}

///|
fn response_units(
  stages : Array[@model.Stage],
  sensitivity : @model.Sensitivity?,
) -> (UnitDeclaration?, UnitDeclaration?) raise ResponseError {
  let mut first : UnitDeclaration? = None
  let mut last : UnitDeclaration? = None
  for stage in stages {
    // StationXML gain-only stages carry no unit metadata and preserve the
    // physical quantity already present at that point in the cascade.
    if stage.filter is GainOnly &&
      stage.input_unit.trim().is_empty() &&
      stage.output_unit.trim().is_empty() {
      continue
    }
    let input = UnitDeclaration::{
      name: stage.input_unit,
      location: "stage \{stage.number} input",
    }
    if first is None {
      first = Some(input)
    }
    if last is Some(previous) {
      require_unit_agreement(previous, input)
    }
    last = Some({
      name: stage.output_unit,
      location: "stage \{stage.number} output",
    })
  }
  if sensitivity is Some(s) {
    first = Some(
      reconcile_endpoint(first, {
        name: s.input_unit,
        location: "InstrumentSensitivity input",
      }),
    )
    last = Some(
      reconcile_endpoint(last, {
        name: s.output_unit,
        location: "InstrumentSensitivity output",
      }),
    )
  }
  (first, last)
}

///|
/// Check that the recorded sample unit agrees with the physical output of
/// the ordered response stages and its overall sensitivity, if present.
pub fn check_recorded_unit(
  channel : @model.Channel,
  unit : String,
) -> Result[Unit, String] {
  try {
    guard !unit.trim().is_empty() else {
      return Err("missing recorded sample unit")
    }
    let ordered = ordered_stages(channel)
    let (_, output) = response_units(ordered, channel.sensitivity)
    guard output is Some(label) && !label.name.trim().is_empty() else {
      return Err(
        "missing response output unit for recorded samples in '\{unit}'",
      )
    }
    require_unit_agreement(label, {
      name: unit,
      location: "recorded sample unit",
    })
    Ok(())
  } catch {
    Invalid(message) => Err(message)
  }
}
