///|
extern "js" fn host_error(message : String) -> Unit =
  #| (message) => { throw new Error(message); }

///|
fn[T] require_ok(r : Result[T, String]) -> T {
  match r {
    Ok(v) => v
    Err(e) => {
      host_error(e)
      abort("unreachable")
    }
  }
}

///|
fn motion(s : String) -> @model.Motion {
  match s {
    "native" => @model.Native
    "velocity" => @model.Velocity
    "acceleration" => @model.Acceleration
    "displacement" => @model.Displacement
    _ => require_ok(Err("unknown motion unit: " + s))
  }
}

///|
#derive(@json.ToJson)
priv struct WireDecimation {
  input_rate_hz : Double
  factor : Int32
  offset : Int32
  delay_s : Double
  correction_s : Double
}

///|
#derive(@json.ToJson)
priv struct WireStage {
  number : Int32
  filter : String
  gain : Double
  gain_frequency_hz : Double
  input_unit : String
  output_unit : String
  decimation : WireDecimation?
}

///|
#derive(@json.ToJson)
priv struct WireChannel {
  id : String
  source_id : String?
  start : String?
  end : String?
  sample_rate_hz : Double?
  input_unit : String?
  output_unit : String?
  stages : Array[WireStage]
}

///|
fn summary(c : @model.Channel) -> WireChannel {
  let stages : Array[WireStage] = c.stages.map(fn(s) {
    let filter = match s.filter {
      GainOnly => "gain"
      PolesZeros(_, _, _, _, _) => "poles-zeros"
      Coefficients(_, _, _) => "coefficients"
      Fir(_, _) => "FIR"
      ResponseList(_) => "response-list"
      Unsupported(kind) => kind
    }
    {
      number: s.number,
      filter,
      gain: s.gain,
      gain_frequency_hz: s.gain_frequency,
      input_unit: s.input_unit,
      output_unit: s.output_unit,
      decimation: s.decimation.map(d => {
        input_rate_hz: d.input_rate,
        factor: d.factor,
        offset: d.offset,
        delay_s: d.delay,
        correction_s: d.correction,
      }),
    }
  })
  let (input_unit, output_unit) = match c.sensitivity {
    Some(s) => (Some(s.input_unit), Some(s.output_unit))
    None => {
      let mut first = None
      let mut last = None
      for stage in c.stages {
        if first is None && !stage.input_unit.is_empty() {
          first = Some(stage.input_unit)
        }
        if !stage.output_unit.is_empty() {
          last = Some(stage.output_unit)
        }
      }
      (first, last)
    }
  }
  {
    id: @resp.channel_id(c),
    source_id: c.source_id,
    start: c.epoch.start,
    end: c.epoch.end,
    sample_rate_hz: c.sample_rate,
    input_unit,
    output_unit,
    stages,
  }
}

///|
#export_name("inventory")
pub fn inventory(xml : String) -> String {
  @json.to_json(require_ok(@resp.parse(xml)).map(summary)).stringify()
}

///|
fn channel(xml : String, id : String, at : String) -> @model.Channel {
  require_ok(@resp.select(require_ok(@resp.parse(xml)), id, at))
}

///|
#export_name("describe")
pub fn describe(xml : String, id : String, at : String) -> String {
  @json.to_json(summary(channel(xml, id, at))).stringify()
}

///|
fn output(values : Array[@model.Value]) -> FixedArray[Double] {
  FixedArray::makei(values.length() * 2, fn(i) {
    if i % 2 == 0 {
      values[i / 2].re
    } else {
      values[i / 2].im
    }
  })
}

///|
#export_name("evaluate")
pub fn evaluate(
  xml : String,
  id : String,
  at : String,
  fs : FixedArray[Double],
  unit : String,
) -> FixedArray[Double] {
  output(
    require_ok(
      @resp.evaluate(
        channel(xml, id, at),
        Array::makei(fs.length(), fn(i) { fs[i] }),
        motion=motion(unit),
      ),
    ),
  )
}

///|
#export_name("correctSpectrum")
pub fn correct_spectrum(
  xml : String,
  id : String,
  at : String,
  fs : FixedArray[Double],
  xs : FixedArray[Double],
  unit : String,
) -> FixedArray[Double] {
  guard xs.length() == 2 * fs.length() else {
    return require_ok(Err("frequency and spectrum sizes differ"))
  }
  let measured : Array[@model.Value] = Array::makei(fs.length(), fn(i) {
    { frequency: fs[i], re: xs[2 * i], im: xs[2 * i + 1], }
  })
  let response = require_ok(
    @resp.evaluate(
      channel(xml, id, at),
      Array::makei(fs.length(), fn(i) { fs[i] }),
      motion=motion(unit),
    ),
  )
  output(require_ok(@resp.correct_spectrum(measured, response)))
}

///|
#export_name("correctWave")
pub fn correct_wave(
  xml : String,
  id : String,
  timestamps : String,
  counts : FixedArray[Double],
  band : FixedArray[Double],
  unit : String,
  taper : Double,
) -> FixedArray[Double] {
  guard band.length() == 4 else {
    return require_ok(Err("expected four frequency corners"))
  }
  let times : Array[String] = @json.from_json(@json.parse(timestamps)) catch {
    _ => return require_ok(Err("invalid timestamp list"))
  }
  let corners : @resp.Band = {
    low_stop: band[0],
    low_pass: band[1],
    high_pass: band[2],
    high_stop: band[3],
  }
  FixedArray::from_array(
    require_ok(
      @resp.calibrate_trace(
        require_ok(@resp.parse(xml)),
        id,
        times,
        Array::makei(counts.length(), fn(i) { counts[i] }),
        corners,
        motion=motion(unit),
        taper_fraction=taper,
      ),
    ),
  )
}
