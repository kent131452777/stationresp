///|
#derive(@json.ToJson)
priv struct FapRow {
  frequency_hz : Double
  reference_amplitude : Double
  amplitude : Double
  amplitude_error : Double
  phase_error_deg : Double?
  passed : Bool
}

///|
#export_name("compareFap")
pub fn compare(
  xml : String,
  id : String,
  at : String,
  data : FixedArray[Double],
  unit : String,
  rtol : Double,
  atol : Double,
  phase : Double,
) -> String {
  guard data.length() % 3 == 0 else {
    return require_ok(Err("expected frequency, amplitude and phase triplets"))
  }
  let reference : Array[@model.TablePoint] = Array::makei(data.length() / 3, fn(
    i,
  ) {
    {
      frequency: data[3 * i],
      amplitude: data[3 * i + 1],
      phase: data[3 * i + 2],
    }
  })
  let h = require_ok(
    @resp.evaluate(
      channel(xml, id, at),
      reference.map(fn(p) { p.frequency }),
      motion=motion(unit),
    ),
  )
  let rows = require_ok(
    @resp.compare_fap(
      h,
      reference,
      relative_tolerance=rtol,
      absolute_tolerance=atol,
      phase_tolerance_deg=phase,
    ),
  )
  let wire : Array[FapRow] = rows.map(fn(x) {
    {
      frequency_hz: x.frequency,
      reference_amplitude: x.expected_amplitude,
      amplitude: x.actual_amplitude,
      amplitude_error: x.amplitude_error,
      phase_error_deg: x.phase_error_deg,
      passed: x.within_tolerance,
    }
  })
  @json.to_json(wire).stringify()
}
