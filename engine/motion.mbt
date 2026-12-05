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
  guard ground_unit(unit) is Some((order, scale)) else {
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
