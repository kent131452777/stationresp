///|
test "archives use the joint clock, even when separate inputs arrive backwards" {
  let c = [test_channel()]
  let early = packet(0)
  let middle = packet(1, rate=-0.25)
  let late = packet(2)
  let rest = [early, middle]
  let baseline = calibrate(c, early + middle + late, archive_band).unwrap()
  let out = calibrate(c, late, archive_band, extra_inputs=rest).unwrap()
  assert_eq(out.values, baseline.values)
  assert_eq(out.times, baseline.times)
  let parts = calibrate_archive(c, late, archive_band, extra_inputs=rest).unwrap()
  assert_eq(parts.length(), 1)
  assert_eq(parts[0].values, baseline.values)
  let padded = calibrate(
    c,
    middle,
    archive_band,
    extra_inputs=[late, early],
    from="2020-01-01T00:00:01Z",
    until="2020-01-01T00:00:02Z",
    context_seconds=1.0,
  ).unwrap()
  assert_eq(padded.values, baseline.values[4:8].to_owned())
}

///|
test "inspection distinguishes record offsets and gaps across input files" {
  let c = [test_channel()]
  let a = packet(0)
  let b = packet(1)
  let d = packet(3)
  let report = inspect_archive(c, b, extra_inputs=[a, d]).unwrap()
  assert_eq(report.record_count, 3)
  assert_eq(report.sample_count, 12L)
  assert_eq(report.issues.length(), 1)
  assert_eq(report.issues[0].byte_offset, b.length() + a.length())
  assert_eq(report.issues[0].kind, "gap")
  assert_true(inspect_archive(c, b, extra_inputs=[b]).unwrap().has_errors)
  err_has(calibrate_archive(c, b, archive_band, extra_inputs=[b]), "overlap")
}

///|
test "no record may straddle inputs, even outside the UTC window" {
  let c = [test_channel()]
  let a = packet(0)
  let b = packet(1)
  let cut = b.length() - 1
  let parts = [b[:cut].to_owned(), b[cut:].to_owned()]
  err_has(
    inspect_archive(c, a, extra_inputs=parts, until="2020-01-01T00:00:01Z"),
    "miniSEED byte \{a.length()}",
  )
  err_has(calibrate(c, a, archive_band, extra_inputs=parts), "truncated")
  err_has(inspect_archive(c, a, extra_inputs=[b""]), "empty miniSEED input 2")
  err_has(inspect_archive(c, b"", extra_inputs=[a]), "empty miniSEED input 1")
}

///|
test "all ZNE APIs and SAC use the same joint record selection" {
  let axes = zne_axes()
  let first = axis_run(2, 0, 3)
  let rest = [axis_run(0, 2, 1), axis_run(1, 0, 3), axis_run(0, 0, 2)]
  let raw = first + rest[0] + rest[1] + rest[2]
  let expected = calibrate_zne(axes, raw, zne_ids, archive_band).unwrap()
  let out = calibrate_zne(axes, first, zne_ids, archive_band, extra_inputs=rest).unwrap()
  assert_eq(out.times, expected.times)
  assert_eq(out.north, expected.north)
  let parts = calibrate_zne_archive(
    axes,
    first,
    zne_ids,
    archive_band,
    extra_inputs=rest,
  ).unwrap()
  assert_eq(parts.length(), 1)
  assert_eq(parts[0].east, expected.east)
  let sac = calibrate_zne_sac(
    axes,
    first,
    zne_ids,
    archive_band,
    extra_inputs=rest,
  ).unwrap()
  let split = calibrate_zne_archive_sac(
    axes,
    first,
    zne_ids,
    archive_band,
    extra_inputs=rest,
  ).unwrap()
  assert_eq(split.length(), 3)
  for i in 0..<3 {
    assert_eq(split[i].data, sac[i].data)
  }
  let scalar = calibrate_sac(
    axes,
    first,
    archive_band,
    source_id=zne_ids[0],
    extra_inputs=rest,
  ).unwrap()
  assert_eq(scalar[0].sample_count, 12)
}
