///|
test "legacy FDSN components do not silently coalesce different identities" {
  let c = station(None, None)
  assert_true(select([c], "FDSN:IU_ANMO___B_HZ", "2010-01-01") is Err(_))
  assert_true(compare_time("2010-02-26T23:59:60Z", "2010-02-27") is Err(_))
  let a = { ..c, source_id: Some("FDSN:IU_ANMO__B_HZ_ORIENT"), }
  let b = { ..c, source_id: Some("FDSN:IU_ANMO__BH_Z_ORIENT"), }
  assert_true(
    select_window(
      [a, b],
      "FDSN:IU_ANMO__B_HZ_ORIENT",
      "2010-01-01",
      "2010-01-02",
    ) ==
    Ok(a),
  )
  assert_true(select([a, b], "IU.ANMO..BHZ", "2010-01-01") is Err(_))
}
