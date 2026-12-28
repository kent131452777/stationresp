///|
/// Geographic components share one UTC array and carry the requested SI unit.
#external
pub type JsZneTrace

///|
extern "js" fn js_zne_trace(
  times : FixedArray[String],
  up : FixedArray[Double],
  north : FixedArray[Double],
  east : FixedArray[Double],
) -> JsZneTrace =
  #| (times, up, north, east) => ({ times, up, north, east })

///|
#export_name("correctZne")
pub fn correct_zne(
  xml : String,
  data : Bytes,
  sources : FixedArray[String],
  band : FixedArray[Double],
  unit : String,
  taper : Double,
  start : String,
  end : String,
  recorded_unit : String,
  context_seconds : Double,
  extra_inputs : FixedArray[Bytes],
) -> JsZneTrace {
  let trace = require_ok(
    @archive.calibrate_zne(
      require_ok(@resp.parse_oriented(xml)),
      data,
      Array::makei(sources.length(), i => sources[i]),
      band_corners(band),
      from?=optional_text(start),
      until?=optional_text(end),
      context_seconds=context_default(context_seconds),
      motion=motion(unit),
      taper_fraction=taper,
      recorded_unit~,
      extra_inputs=input_buffers(extra_inputs),
    ),
  )
  to_js_zne(trace)
}

///|
fn to_js_zne(trace : @archive.ZneTrace) -> JsZneTrace {
  js_zne_trace(
    FixedArray::from_array(trace.times),
    FixedArray::from_array(trace.up),
    FixedArray::from_array(trace.north),
    FixedArray::from_array(trace.east),
  )
}

///|
#export_name("correctZneArchive")
pub fn correct_zne_archive(
  xml : String,
  data : Bytes,
  sources : FixedArray[String],
  band : FixedArray[Double],
  unit : String,
  taper : Double,
  start : String,
  end : String,
  recorded_unit : String,
  extra_inputs : FixedArray[Bytes],
) -> FixedArray[JsZneTrace] {
  let traces = require_ok(
    @archive.calibrate_zne_archive(
      require_ok(@resp.parse_oriented(xml)),
      data,
      Array::makei(sources.length(), i => sources[i]),
      band_corners(band),
      from?=optional_text(start),
      until?=optional_text(end),
      motion=motion(unit),
      taper_fraction=taper,
      recorded_unit~,
      extra_inputs=input_buffers(extra_inputs),
    ),
  )
  FixedArray::from_array(traces.map(to_js_zne))
}

///|
#export_name("horizontalPeak")
pub fn horizontal_peak(
  north : FixedArray[Double],
  east : FixedArray[Double],
) -> String {
  let peak = require_ok(@rotation.horizontal_peak(north[:], east[:]))
  @json.to_json((peak.index, peak.magnitude, peak.azimuth_deg)).stringify()
}
