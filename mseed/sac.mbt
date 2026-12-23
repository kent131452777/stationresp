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
/// Each buffer in `extra_inputs` must contain complete records. All inputs share one timeline.
pub fn calibrate_sac(
  inventory : Array[@station.OrientedChannel],
  data : Bytes,
  band : @station.Band,
  split~ : Bool = false,
  source_id? : String,
  from? : String,
  until? : String,
  context_seconds~ : Double = 0.0,
  motion~ : @station.Motion = Velocity,
  taper_fraction~ : Double = 0.05,
  recorded_unit~ : String = "counts",
  extra_inputs~ : Array[Bytes] = [],
) -> Result[Array[SacFile], String] {
  try {
    guard !split || context_seconds == 0.0 else {
      raise Invalid(
        "event context is available for a single continuous selection; split must be false",
      )
    }
    let channels = inventory.map(e => e.channel)
    let window = EventWindow::new(from, until, context_seconds)
    let selection = select_segments(
        extra_inputs~,
        data,
        channels,
        [source_id],
        window.from,
        window.until,
        ownership=if split { AfterEpochCuts } else { Immediate },
      )[0]
    let groups = if split {
      continuous_groups(channels, selection)
    } else {
      [selection.segments]
    }
    Ok(
      groups.map(segments => {
        let trace = decode_trace(channels, segments, recorded_unit)
        window.check_coverage(trace, segments)
        let (first, end) = window.indexes(trace.times)
        let values = trace.calibrate(band, motion, taper_fraction)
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
          trace.times[first:end].map(t => t.to_utc()),
          values[first:end].to_owned(),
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
/// Each buffer in `extra_inputs` must contain complete records. All inputs share one timeline.
pub fn calibrate_zne_sac(
  inventory : Array[@station.OrientedChannel],
  data : Bytes,
  sources : Array[String],
  band : @station.Band,
  from? : String,
  until? : String,
  context_seconds~ : Double = 0.0,
  motion~ : @station.Motion = Velocity,
  taper_fraction~ : Double = 0.05,
  recorded_unit~ : String = "counts",
  extra_inputs~ : Array[Bytes] = [],
) -> Result[Array[SacFile], String] {
  try {
    let (trace, c, rate) = checked(
      calibrated_zne(
        extra_inputs~,
        inventory,
        data,
        sources,
        band,
        from?,
        until?,
        context_seconds~,
        motion~,
        taper_fraction~,
        recorded_unit~,
      ),
    )
    Ok(zne_sac_files(trace, c, rate, motion))
  } catch {
    Invalid(message) => Err(message)
  }
}

///|
fn zne_sac_files(
  trace : ZneTrace,
  c : @station.Channel,
  rate : Double,
  motion : @station.Motion,
) -> Array[SacFile] raise ArchiveError {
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
  out
}

///|
/// Encode each continuous common window as a Z, N, E triplet in UTC order.
/// A failure in any component or window returns an error for the whole batch.
/// Each buffer in `extra_inputs` must contain complete records. All inputs share one timeline.
pub fn calibrate_zne_archive_sac(
  inventory : Array[@station.OrientedChannel],
  data : Bytes,
  sources : Array[String],
  band : @station.Band,
  from? : String,
  until? : String,
  motion~ : @station.Motion = Velocity,
  taper_fraction~ : Double = 0.05,
  recorded_unit~ : String = "counts",
  extra_inputs~ : Array[Bytes] = [],
) -> Result[Array[SacFile], String] {
  try {
    let segments = calibrated_zne_archive(
      extra_inputs~,
      inventory,
      data,
      sources,
      band,
      from,
      until,
      motion,
      taper_fraction,
      recorded_unit,
    )
    let files : Array[SacFile] = []
    for (trace, c, rate) in segments {
      for file in zne_sac_files(trace, c, rate, motion) {
        files.push(file)
      }
    }
    Ok(files)
  } catch {
    Invalid(message) => Err(message)
  }
}
