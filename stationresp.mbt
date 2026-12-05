///|
pub using @model {
  type Channel,
  type OrientedChannel,
  type Stage,
  type Filter,
  type Domain,
  type Symmetry,
  type Cpx,
  type Value,
  type Motion,
  type Epoch,
  type Sensitivity,
  type Decimation,
  type TablePoint,
}

///|
pub using @stationxml {parse, parse_oriented}

///|
pub using @epoch {channel_id, select, select_window, check_grid}

///|
pub using @engine {evaluate, check_recorded_unit}

///|
pub using @spectrum {correct_spectrum}

///|
pub using @spectrum {compare_fap, type Difference}

///|
pub using @trace {type Band}

///|
/// Return physical samples for a single uninterrupted channel and response
/// epoch. The recorded values must be in the stated output unit of the chain.
/// Timestamps and original sample count are preserved by the caller.
pub fn calibrate_trace(
  channels : Array[@model.Channel],
  id : String,
  times : Array[String],
  counts : Array[Double],
  band : @trace.Band,
  motion~ : @model.Motion = @model.Velocity,
  taper_fraction~ : Double = 0.05,
  recorded_unit~ : String = "counts",
) -> Result[Array[Double], String] {
  guard times.length() == counts.length() && times.length() >= 2 else {
    return Err(
      "waveform requires at least two timestamped samples of one channel",
    )
  }
  let channel = match
    @epoch.select_window(channels, id, times[0], times[times.length() - 1]) {
    Ok(c) => c
    Err(e) => return Err(e)
  }
  guard channel.sample_rate is Some(rate) else {
    return Err("missing channel sample rate for waveform calibration")
  }
  if @engine.check_recorded_unit(channel, recorded_unit) is Err(e) {
    return Err(e)
  }
  if @epoch.check_grid(times, rate) is Err(e) {
    return Err(e)
  }
  @trace.calibrate(
    counts,
    rate,
    band,
    fn(f) { @engine.evaluate(channel, f, motion~) },
    taper_fraction~,
  )
}
