///|
/// Complex number in Cartesian coordinates.
#derive(Debug, Eq)
pub(all) struct Cpx {
  re : Double
  im : Double
}

///|
#derive(Debug, Eq)
pub(all) enum Domain {
  LaplaceRadians
  LaplaceHertz
  ZTransform
}

///|
#derive(Debug, Eq)
pub(all) enum Symmetry {
  Asymmetric
  Odd
  Even
}

///|
#derive(Debug, Eq)
pub(all) struct TablePoint {
  frequency : Double
  amplitude : Double
  phase : Double
}

///|
/// Filters retain the convention and normalization supplied by the station.
#derive(Debug, Eq)
pub(all) enum Filter {
  GainOnly
  PolesZeros(Domain, Double, Double, Array[Cpx], Array[Cpx])
  Coefficients(Domain, Array[Double], Array[Double])
  Fir(Symmetry, Array[Double])
  ResponseList(Array[TablePoint])
  Unsupported(String)
}

///|
#derive(Debug, Eq)
pub(all) struct Decimation {
  input_rate : Double
  factor : Int32
  offset : Int32
  delay : Double
  correction : Double
}

///|
#derive(Debug, Eq)
pub(all) struct Stage {
  number : Int32
  gain : Double
  gain_frequency : Double
  input_unit : String
  output_unit : String
  filter : Filter
  decimation : Decimation?
}

///|
#derive(Debug, Eq)
pub(all) struct Sensitivity {
  value : Double
  frequency : Double
  input_unit : String
  output_unit : String
}

///|
#derive(Debug, Eq)
pub(all) struct Epoch {
  start : String?
  end : String?
}

///|
#derive(Debug, Eq)
pub(all) struct Channel {
  source_id : String?
  network : String
  station : String
  location : String
  channel : String
  epoch : Epoch
  parents : Array[Epoch]
  sample_rate : Double?
  sensitivity : Sensitivity?
  stages : Array[Stage]
}

///|
#derive(Debug, Eq)
pub(all) enum Motion {
  Native
  Displacement
  Velocity
  Acceleration
}

///|
/// Forward instrument response in recorded output units per input unit.
#derive(Debug, Eq)
pub(all) struct Value {
  frequency : Double
  re : Double
  im : Double
}

///|
/// Magnitude of the complex value in its physical units.
pub fn Value::amplitude(self : Value) -> Double {
  @math.hypot(self.re, self.im)
}

///|
/// Principal phase angle in degrees. Phase has no physical meaning at zero magnitude.
pub fn Value::phase_deg(self : Value) -> Double {
  @math.atan2(self.im, self.re) * 180.0 / @math.PI
}
