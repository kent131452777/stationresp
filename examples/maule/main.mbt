///|
fn main {
  let inventory = @station.parse_oriented(station_xml).unwrap()
  let trace = @archive.calibrate_zne(
    inventory,
    waveform,
    ["IU.ANMO.00.BH1", "IU.ANMO.00.BH2", "IU.ANMO.00.BHZ"],
    { low_stop: 0.02, low_pass: 0.04, high_pass: 4.0, high_stop: 8.0, },
    motion=Velocity,
  ).unwrap()
  let peak = @rotation.horizontal_peak(trace.north[:], trace.east[:]).unwrap()
  println("samples = \{trace.times.length()}")
  println("peak_utc = \{trace.times[peak.index]}")
  println("horizontal_m_s = \{peak.magnitude}")
  println("azimuth_deg = \{peak.azimuth_deg.unwrap()}")
}
