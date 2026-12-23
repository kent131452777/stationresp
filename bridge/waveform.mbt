///|
fn band_corners(values : FixedArray[Double]) -> @resp.Band {
  guard values.length() == 4 else {
    return require_ok(Err("expected four frequency corners"))
  }
  {
    low_stop: values[0],
    low_pass: values[1],
    high_pass: values[2],
    high_stop: values[3],
  }
}

///|
/// A JavaScript object with the source ID, UTC strings and a typed sample array.
#external
pub type JsTrace

///|
extern "js" fn js_trace(
  source : String,
  times : FixedArray[String],
  values : FixedArray[Double],
) -> JsTrace =
  #| (source, times, values) => ({ source, times, values })

///|
fn optional_text(value : String) -> String? {
  if value.is_empty() {
    None
  } else {
    Some(value)
  }
}

///|
// JavaScript callers of the previous positional signature omit this argument.
// Preserve only undefined as the default; explicit invalid numbers still fail.
extern "js" fn context_default(value : Double) -> Double =
  #| value => value === undefined ? 0 : value

///|
// Keep the original positional exports callable without additional buffers.
extern "js" fn extras_default(value : FixedArray[Bytes]) -> FixedArray[Bytes] =
  #| value => value === undefined ? [] : value

///|
fn input_buffers(value : FixedArray[Bytes]) -> Array[Bytes] {
  let inputs = extras_default(value)
  Array::makei(inputs.length(), i => inputs[i])
}

///|
#export_name("correctMseed")
pub fn correct_mseed(
  xml : String,
  data : Bytes,
  band : FixedArray[Double],
  unit : String,
  taper : Double,
  source : String,
  start : String,
  end : String,
  recorded_unit : String,
  context_seconds : Double,
  extra_inputs : FixedArray[Bytes],
) -> JsTrace {
  let trace = require_ok(
    @archive.calibrate(
      require_ok(@resp.parse(xml)),
      data,
      band_corners(band),
      source_id?=optional_text(source),
      from?=optional_text(start),
      until?=optional_text(end),
      context_seconds=context_default(context_seconds),
      motion=motion(unit),
      taper_fraction=taper,
      recorded_unit~,
      extra_inputs=input_buffers(extra_inputs),
    ),
  )
  js_trace(
    trace.source_id,
    FixedArray::from_array(trace.times),
    FixedArray::from_array(trace.values),
  )
}

///|
#export_name("correctArchive")
pub fn correct_archive(
  xml : String,
  data : Bytes,
  band : FixedArray[Double],
  unit : String,
  taper : Double,
  source : String,
  start : String,
  end : String,
  recorded_unit : String,
  extra_inputs : FixedArray[Bytes],
) -> FixedArray[JsTrace] {
  let traces = require_ok(
    @archive.calibrate_archive(
      require_ok(@resp.parse(xml)),
      data,
      band_corners(band),
      source_id?=optional_text(source),
      from?=optional_text(start),
      until?=optional_text(end),
      motion=motion(unit),
      taper_fraction=taper,
      recorded_unit~,
      extra_inputs=input_buffers(extra_inputs),
    ),
  )
  FixedArray::from_array(
    traces.map(trace => {
      js_trace(
        trace.source_id,
        FixedArray::from_array(trace.times),
        FixedArray::from_array(trace.values),
      )
    }),
  )
}
