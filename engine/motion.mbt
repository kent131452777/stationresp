///|
/// A stage calibrated in counts/(cm/s) reports 100 times as many counts for
/// one m/s. The derivative order converts the input side of the transfer.
fn conversion(
  unit : String,
  motion : @model.Motion,
) -> (Int32, Double) raise ResponseError {
  let requested = match motion {
    Native => return (0, 1.0)
    Displacement => 0
    Velocity => 1
    Acceleration => 2
  }
  let normalized = unit
    .trim()
    .to_upper()
    .replace_all(old=" ", new="")
    .replace_all(old="SEC", new="S")
    .replace_all(old="**", new="^")
  let (length, order) = match normalized.split_once("/") {
    None => (normalized, 0)
    Some((length, "S")) => (length, 1)
    Some((length, "S^2" | "(S^2)" | "S/S" | "S2" | "S²")) => (length, 2)
    _ =>
      raise Invalid("input unit '\{unit}' cannot be converted to ground motion")
  }
  let scale = match length {
    "M" => 1.0
    "CM" => 1.0e2
    "MM" => 1.0e3
    "UM" | "ΜM" => 1.0e6
    "NM" => 1.0e9
    _ =>
      raise Invalid("input unit '\{unit}' cannot be converted to ground motion")
  }
  (order - requested, scale)
}

///|
fn convert_motion(
  value : @model.Cpx,
  omega : Double,
  power : Int32,
  scale : Double,
) -> @model.Cpx {
  if power != 0 && omega == 0.0 {
    // evalresp assigns zero to the DC bin for both integration and differentiation.
    return { re: 0, im: 0, }
  }
  let mut z = value
  for _ in 0..<power.abs() {
    z = if power > 0 {
      { re: -omega * z.im, im: omega * z.re, }
    } else {
      { re: z.im / omega, im: -z.re / omega, }
    }
  }
  { re: scale * z.re, im: scale * z.im, }
}
