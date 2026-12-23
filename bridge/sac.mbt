///|
#external
pub type JsSacFile

///|
extern "js" fn js_sac_file(
  source : String,
  channel : String,
  data : Bytes,
  sample_count : Int32,
  sample_rate_hz : Double,
  first_time : String,
  last_time : String,
  max_time_error_seconds : Double,
) -> JsSacFile =
  #| (source, channel, data, sample_count, sample_rate_hz, first_time, last_time, max_time_error_seconds) =>
  #|   ({ source, channel, data, sample_count, sample_rate_hz, first_time, last_time, max_time_error_seconds })

///|
fn sac_files(files : Array[@archive.SacFile]) -> FixedArray[JsSacFile] {
  FixedArray::from_array(
    files.map(f => {
      js_sac_file(
        f.source_id,
        f.channel_id,
        f.data,
        f.sample_count,
        f.sample_rate,
        f.first_time,
        f.last_time,
        f.max_time_error_seconds,
      )
    }),
  )
}

///|
#export_name("correctSac")
pub fn correct_sac(
  xml : String,
  data : Bytes,
  band : FixedArray[Double],
  unit : String,
  taper : Double,
  source : String,
  start : String,
  end : String,
  recorded_unit : String,
  split : Bool,
  context_seconds : Double,
  extra_inputs : FixedArray[Bytes],
) -> FixedArray[JsSacFile] {
  sac_files(
    require_ok(
      @archive.calibrate_sac(
        require_ok(@resp.parse_oriented(xml)),
        data,
        band_corners(band),
        split~,
        context_seconds=context_default(context_seconds),
        source_id?=optional_text(source),
        from?=optional_text(start),
        until?=optional_text(end),
        motion=motion(unit),
        taper_fraction=taper,
        recorded_unit~,
        extra_inputs=input_buffers(extra_inputs),
      ),
    ),
  )
}

///|
#export_name("correctZneSac")
pub fn correct_zne_sac(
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
) -> FixedArray[JsSacFile] {
  sac_files(
    require_ok(
      @archive.calibrate_zne_sac(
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
    ),
  )
}

///|
#export_name("correctZneArchiveSac")
pub fn correct_zne_archive_sac(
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
) -> FixedArray[JsSacFile] {
  sac_files(
    require_ok(
      @archive.calibrate_zne_archive_sac(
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
    ),
  )
}
