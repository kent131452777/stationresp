///|
/// One SAC v6 time series. Samples are stored in nanometre motion units.
/// Original UTC bounds and the maximum SAC clock difference accompany the bytes.
pub(all) struct SacFile {
  source_id : String
  channel_id : String
  data : Bytes
  sample_count : Int32
  sample_rate : Double
  first_time : String
  last_time : String
  max_time_error_seconds : Double
}

///|
fn sac_file(
  source_id : String,
  header : @sac.Header,
  times : Array[String],
  values : Array[Double],
  motion : @station.Motion,
) -> SacFile raise ArchiveError {
  let encoded = checked(@sac.encode(header, times, values, motion))
  {
    source_id,
    channel_id: header.network +
    "." +
    header.station +
    "." +
    header.location +
    "." +
    header.channel,
    data: encoded.data,
    sample_count: values.length(),
    sample_rate: header.sample_rate,
    first_time: times[0],
    last_time: times[times.length() - 1],
    max_time_error_seconds: encoded.max_time_error_seconds,
  }
}

///|
/// Calibrate and encode SAC files using each trace's actual FFT sample rate.
/// With `split=true`, use the same gap/response/rate groups as calibrate_archive.
/// Otherwise require a single continuous source, as calibrate does.
pub fn calibrate_sac(
  inventory : Array[@station.OrientedChannel],
  data : Bytes,
  band : @station.Band,
  split~ : Bool = false,
  source_id? : String,
  from? : String,
  until? : String,
  motion~ : @station.Motion = Velocity,
  taper_fraction~ : Double = 0.05,
  recorded_unit~ : String = "counts",
) -> Result[Array[SacFile], String] {
  try {
    let channels = inventory.map(e => e.channel)
    let lo = from.map(t => checked(@epoch.UtcInstant::parse(t)))
    let hi = until.map(t => checked(@epoch.UtcInstant::parse(t)))
    let selection = select_segments(
        data,
        channels,
        [source_id],
        lo,
        hi,
        resolve_owner=!split,
      )[0]
    let groups = if split {
      continuous_groups(channels, selection)
    } else {
      [selection.segments]
    }
    Ok(
      groups.map(segments => {
        let trace = decode_trace(channels, segments, recorded_unit)
        let c = trace.channel
        let entries = inventory.filter(e => e.channel == c)
        guard entries is [entry] else {
          raise Invalid(
            "missing or ambiguous SAC metadata for " + trace.source_id,
          )
        }
        sac_file(
          trace.source_id,
          {
            network: c.network,
            station: c.station,
            location: c.location,
            channel: c.channel,
            sample_rate: trace.rate,
            azimuth: entry.azimuth,
            dip: entry.dip,
          },
          trace.times.map(t => t.to_utc()),
          trace.calibrate(band, motion, taper_fraction),
          motion,
        )
      }),
    )
  } catch {
    Invalid(message) => Err(message)
  }
}

///|
/// Encode calibrated geographic up/north/east as three SAC files, with channel
/// names Z/N/E and geographic CMPAZ/CMPINC, retaining station and location.
pub fn calibrate_zne_sac(
  inventory : Array[@station.OrientedChannel],
  data : Bytes,
  sources : Array[String],
  band : @station.Band,
  from? : String,
  until? : String,
  motion~ : @station.Motion = Velocity,
  taper_fraction~ : Double = 0.05,
  recorded_unit~ : String = "counts",
) -> Result[Array[SacFile], String] {
  try {
    let (trace, c, rate) = checked(
      calibrated_zne(
        inventory,
        data,
        sources,
        band,
        from?,
        until?,
        motion~,
        taper_fraction~,
        recorded_unit~,
      ),
    )
    let out : Array[SacFile] = []
    for i, values in [trace.up, trace.north, trace.east] {
      let code = ["Z", "N", "E"][i]
      let id = c.network + "." + c.station + "." + c.location + "." + code
      out.push(
        sac_file(
          id,
          {
            network: c.network,
            station: c.station,
            location: c.location,
            channel: code,
            sample_rate: rate,
            azimuth: Some(if i == 2 { 90.0 } else { 0.0 }),
            dip: Some(if i == 0 { -90.0 } else { 0.0 }),
          },
          trace.times,
          values,
          motion,
        ),
      )
    }
    Ok(out)
  } catch {
    Invalid(message) => Err(message)
  }
}
