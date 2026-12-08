///|
test "SAC export keeps independently calibrated segments and actual timing" {
  let data = packet(3) + packet(0)
  let c = test_channel()
  let inventory : Array[@station.OrientedChannel] = [
    { channel: c, azimuth: Some(0), dip: Some(-90), },
  ]
  let csv = calibrate_archive([c], data, archive_band).unwrap()
  let files = calibrate_sac(inventory, data, archive_band, split=true).unwrap()
  assert_eq(files.length(), 2)
  for i, f in files {
    assert_eq(f.source_id, csv[i].source_id)
    assert_eq(f.first_time, csv[i].times[0])
    assert_eq(f.sample_count, csv[i].values.length())
    for j, value in csv[i].values {
      assert_eq(
        Float::reinterpret_from_uint(f.data.unsafe_read_uint32_le(632 + 4 * j)),
        Float::from_double(value * 1.0e9),
      )
    }
  }
  err_has(calibrate_sac(inventory, data, archive_band), "gap")
}

///|
test "SAC geographic components retain calibrated values and geographic axes" {
  let data = zne_record(zne_ids[0], 0, 123456, [1, 0, -1, 0]) +
    zne_record(zne_ids[1], 0, 123456, [0, 1, 0, -1]) +
    zne_record(zne_ids[2], 0, 123456, [1, 2, 3, 4])
  let csv = calibrate_zne(zne_axes(), data, zne_ids, archive_band).unwrap()
  let files = calibrate_zne_sac(zne_axes(), data, zne_ids, archive_band).unwrap()
  assert_eq(files.length(), 3)
  for i, values in [csv.up, csv.north, csv.east] {
    assert_eq(files[i].first_time, csv.times[0])
    for j, value in values {
      assert_eq(
        Float::reinterpret_from_uint(
          files[i].data.unsafe_read_uint32_le(632 + 4 * j),
        ),
        Float::from_double(value * 1.0e9),
      )
    }
    assert_eq(
      Float::reinterpret_from_uint(files[i].data.unsafe_read_uint32_le(58 * 4)),
      if i == 0 {
        0.0F
      } else {
        90.0F
      },
    )
  }
}
