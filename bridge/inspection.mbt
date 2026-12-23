///|
#derive(@json.ToJson)
priv struct WireInspectionSpan {
  source_id : String
  channel_id : @json.Json
  first_time : String
  last_time : String
  sample_rate_hz : Double
  sample_count : Double
  record_count : Int32
  response_start : @json.Json
  response_end : @json.Json
}

///|
#derive(@json.ToJson)
priv struct WireInspectionIssue {
  kind : String
  severity : String
  source_id : String
  first_time : String
  last_time : String
  byte_offset : Int32
  message : String
  duration_seconds : @json.Json
}

///|
#derive(@json.ToJson)
priv struct WireInspection {
  schema_version : Int32
  has_errors : Bool
  record_count : Int32
  sample_count : Double
  spans : Array[WireInspectionSpan]
  issues : Array[WireInspectionIssue]
}

///|
fn inspection_count(count : Int64) -> Double {
  guard count >= 0L && count <= 9007199254740991L else {
    return require_ok(
      Err("inspection sample count exceeds exact JSON integer range"),
    )
  }
  count.to_double()
}

///|
fn[T : @json.ToJson] inspection_optional(value : T?) -> @json.Json {
  match value {
    Some(value) => @json.to_json(value)
    None => @json.Json::null()
  }
}

///|
#export_name("inspectMseed")
pub fn inspect_mseed(
  xml : String,
  data : Bytes,
  source : String,
  start : String,
  end : String,
  recorded_unit : String,
  extra_inputs : FixedArray[Bytes],
) -> String {
  let report = require_ok(
    @archive.inspect_archive(
      require_ok(@resp.parse(xml)),
      data,
      source_id?=optional_text(source),
      from?=optional_text(start),
      until?=optional_text(end),
      recorded_unit~,
      extra_inputs=input_buffers(extra_inputs),
    ),
  )
  let wire : WireInspection = {
    schema_version: report.schema_version,
    has_errors: report.has_errors,
    record_count: report.record_count,
    sample_count: inspection_count(report.sample_count),
    spans: report.spans.map(s => {
      source_id: s.source_id,
      channel_id: inspection_optional(s.channel_id),
      first_time: s.first_time,
      last_time: s.last_time,
      sample_rate_hz: s.sample_rate_hz,
      sample_count: inspection_count(s.sample_count),
      record_count: s.record_count,
      response_start: inspection_optional(s.response_start),
      response_end: inspection_optional(s.response_end),
    }),
    issues: report.issues.map(i => {
      kind: i.kind,
      severity: i.severity,
      source_id: i.source_id,
      first_time: i.first_time,
      last_time: i.last_time,
      byte_offset: i.byte_offset,
      message: i.message,
      duration_seconds: inspection_optional(i.duration_seconds),
    }),
  }
  @json.to_json(wire).stringify()
}
