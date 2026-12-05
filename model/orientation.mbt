///|
/// One StationXML channel epoch and its optional sensor-axis angles in degrees.
/// Azimuth runs clockwise from true north, including 0 and excluding 360.
/// Dip ranges from -90 (up) through 0 (horizontal) to +90 (down).
#derive(Debug, Eq)
pub(all) struct OrientedChannel {
  channel : Channel
  azimuth : Double?
  dip : Double?
}
