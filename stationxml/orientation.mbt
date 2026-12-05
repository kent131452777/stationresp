///|
fn axis_angle(e : Element) -> Double raise ReadError {
  if e.attr("unit") is Some(unit) && unit != "DEGREES" {
    raise e.error("expected unit DEGREES, got '\{unit}'")
  }
  let value = e.decimal()
  match e.name {
    "Azimuth" if value < 0.0 || value >= 360.0 =>
      raise e.error("azimuth must be in [0, 360) degrees")
    "Dip" if value < -90.0 || value > 90.0 =>
      raise e.error("dip must be in [-90, 90] degrees")
    _ => value
  }
}

///|
/// Read instrument responses with the independently optional Azimuth and Dip
/// of each channel epoch. Both angles are in degrees. Invalid or duplicate
/// orientation elements return a StationXML diagnostic.
pub fn parse_oriented(
  text : String,
) -> Result[Array[@model.OrientedChannel], String] {
  read_inventory(
    text,
    (network, station, node) => {
      channel: read_channel(network, station, node),
      azimuth: node.one("Azimuth").map(axis_angle),
      dip: node.one("Dip").map(axis_angle),
    },
    angles=true,
  )
}
