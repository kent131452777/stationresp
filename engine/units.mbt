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
/// A StationXML gain-only stage has no unit elements and preserves the
/// physical quantity at that point in the cascade.
fn check_stage_units(
  stages : Array[@model.Stage],
) -> String raise ResponseError {
  let mut previous : (Int32, String)? = None
  let mut source : String? = None
  for stage in stages {
    if stage.filter is GainOnly &&
      stage.input_unit.trim().is_empty() &&
      stage.output_unit.trim().is_empty() {
      continue
    }
    if source is None {
      source = Some(stage.input_unit)
    }
    if previous is Some((number, output)) &&
      !stage.input_unit.trim().is_empty() &&
      !units_agree(output, stage.input_unit) {
      raise Invalid(
        "unit mismatch between stage \{number} output '\{output}' and stage \{stage.number} input '\{stage.input_unit}'",
      )
    }
    previous = if stage.output_unit.trim().is_empty() {
      None
    } else {
      Some((stage.number, stage.output_unit))
    }
  }
  source.unwrap_or("")
}
