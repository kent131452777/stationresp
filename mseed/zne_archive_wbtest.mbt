///|
fn axis_run(axis : Int32, second : Int32, blocks : Int32) -> Bytes raise {
  let mut data = b""
  for i in 0..<blocks {
    data = data + packet(second + i, sid=zne_ids[axis])
  }
  data
}

///|
test "ZNE archive intersects independent gaps without filtering unmatched counts" {
  let a = zne_record(zne_ids[0], 0, 0, [
    1, 0, -1, 2, 32000, -32000, 32000, -32000, 1, 0, -1, 2,
  ])
  let b = axis_run(1, 2, 1) + axis_run(1, 0, 1)
  let z = axis_run(2, 0, 3)
  let raw = b + z + a
  err_has(calibrate_zne(zne_axes(), raw, zne_ids, archive_band), "gap")
  let out = successful(
    calibrate_zne_archive(zne_axes(), raw, zne_ids, archive_band),
  )
  assert_eq(out.length(), 2)
  assert_eq(out[0].times.length(), 4)
  assert_eq(out[0].times[3], "2020-01-01T00:00:00.750000000Z")
  assert_eq(out[1].times[0], "2020-01-01T00:00:02.000000000Z")
  assert_eq(out[1].times.length(), 4)
  let original = successful(
    calibrate_zne(
      zne_axes(),
      axis_run(0, 0, 1) + axis_run(1, 0, 1) + axis_run(2, 0, 1),
      zne_ids,
      archive_band,
    ),
  )
  for segment in out {
    assert_eq(segment.up, original.up)
    assert_eq(segment.north, original.north)
    assert_eq(segment.east, original.east)
  }
}

///|
test "ZNE archive sorts crossed gaps and preserves half-open sub-record cuts" {
  let raw = axis_run(2, 0, 5) +
    axis_run(0, 2, 3) +
    axis_run(1, 4, 1) +
    axis_run(0, 0, 1) +
    axis_run(1, 0, 3)
  let out = successful(
    calibrate_zne_archive(
      zne_axes(),
      raw,
      [station_id, zne_ids[1], "XX.LAB.00.BH1"],
      archive_band,
      from="2020-01-01T00:00:00.25Z",
      until="2020-01-01T00:00:04.75Z",
    ),
  )
  assert_eq(out.map(t => t.times.length()), [3, 4, 3])
  assert_eq(out.map(t => t.times[0]), [
    "2020-01-01T00:00:00.250000000Z", "2020-01-01T00:00:02.000000000Z", "2020-01-01T00:00:04.000000000Z",
  ])
  assert_eq(out[2].times[2], "2020-01-01T00:00:04.500000000Z")
  let sac = successful(
    calibrate_zne_archive_sac(zne_axes(), raw, zne_ids, archive_band),
  )
  assert_eq(sac.length(), 9)
  assert_eq(sac[3].channel_id, "XX.LAB.00.Z")
  assert_eq(sac[4].channel_id, "XX.LAB.00.N")
  assert_eq(sac[5].channel_id, "XX.LAB.00.E")
  assert_eq(sac[6].first_time, "2020-01-01T00:00:04.000000000Z")
}

///|
test "ZNE archive applies the opening orientation inside one record" {
  let axes = zne_axes()
  let when = "2020-01-01T00:00:01Z"
  let old = {
    ..axes[2],
    channel: { ..axes[2].channel, epoch: { start: None, end: Some(when), }, },
  }
  let new = {
    ..axes[2],
    dip: Some(-90),
    channel: { ..axes[2].channel, epoch: { start: Some(when), end: None, }, },
  }
  let raw = axis_run(0, 0, 2) +
    axis_run(1, 0, 2) +
    zne_record(station_id, 0, 0, [1, 0, -1, 2, 1, 0, -1, 2])
  let out = successful(
    calibrate_zne_archive(
      [axes[0], axes[1], old, new],
      raw,
      zne_ids,
      archive_band,
    ),
  )
  assert_eq(out.length(), 2)
  assert_eq(out[0].times.length(), 4)
  assert_eq(out[1].times[0], "2020-01-01T00:00:01.000000000Z")
  assert_true(out[0].up.any(x => x.abs() > 0.01))
  zne_approx(out[0].up, out[1].up.map(x => -x))
  assert_eq(out[1].north, out[0].north)
  let broken = { ..new, dip: None, }
  err_has(
    calibrate_zne_archive(
      [axes[0], axes[1], old, broken],
      raw,
      zne_ids,
      archive_band,
    ),
    "dip",
  )
}

///|
test "ZNE archive preserves valid clock endpoints and rejects late component drift" {
  let raw = packet(0, sid=zne_ids[0], fraction=2000) +
    packet(0, sid=zne_ids[1], fraction=4000, rate=-0.25) +
    packet(0)
  let out = successful(
    calibrate_zne_archive(zne_axes(), raw, zne_ids, archive_band),
  )
  assert_eq(out.length(), 1)
  assert_eq(out[0].times.length(), 4)
  assert_eq(out[0].times[0], "2020-01-01T00:00:00.000002000Z")
  let late = axis_run(0, 2, 1) +
    packet(2, sid=zne_ids[1], fraction=2001) +
    packet(2)
  err_has(
    calibrate_zne_archive(zne_axes(), raw + late, zne_ids, archive_band),
    "clock",
  )
  err_has(
    calibrate_zne_archive(zne_axes(), raw + packet(0), zne_ids, archive_band),
    "overlap",
  )
}

///|
test "ZNE archive and strict mode compare all three rates after record boundaries" {
  let axes = zne_axes()
  let band = { ..archive_band, high_stop: 1.9, }
  let common = axis_run(0, 0, 2) + axis_run(1, 0, 1) + axis_run(2, 0, 1)
  let different = common +
    packet(1, sid=zne_ids[1], rate=4.0000001) +
    packet(1, rate=3.9999999)
  err_has(
    calibrate_zne_archive(
      axes,
      different,
      zne_ids,
      band,
      from="2020-01-01T00:00:01Z",
    ),
    "rate",
  )
  err_has(calibrate_zne_archive(axes, different, zne_ids, band), "rate")
  err_has(calibrate_zne(axes, different, zne_ids, band), "rate")
  let mixed = common +
    packet(1, sid=zne_ids[1], rate=4.0000001) +
    packet(1, rate=-0.25)
  let runs = successful(calibrate_zne_archive(axes, mixed, zne_ids, band))
  assert_eq(runs.length(), 1)
  assert_eq(runs[0].times.length(), 8)
  assert_eq(
    runs[0].north,
    successful(calibrate_zne(axes, mixed, zne_ids, band)).north,
  )
}

///|
test "ZNE archive keeps both low-rate endpoints after a high-rate epoch" {
  let when = "2020-01-01T00:00:01Z"
  let axes = zne_axes()
  let before = axes.map(a => {
    ..a,
    channel: {
      ..a.channel,
      sample_rate: Some(100000),
      epoch: { start: None, end: Some(when), },
    },
  })
  let after = axes.map(a => {
    ..a,
    channel: {
      ..a.channel,
      sample_rate: Some(10000),
      epoch: { start: Some(when), end: None, },
    },
  })
  let mut raw = b""
  for i, sid in zne_ids {
    raw = raw +
      zne_record(sid, 0, 0, Array::makei(16, i => i), rate=100000) +
      packet(1, sid~, rate=10000, fraction=[2000, 4000, 0][i])
  }
  let band = { ..archive_band, high_pass: 4000, high_stop: 5000, }
  let data = successful(
    calibrate_zne_archive(before + after, raw, zne_ids, band),
  )
  assert_eq(data.map(t => t.times.length()), [16, 4])
  assert_eq(data[1].times[3], "2020-01-01T00:00:01.000302000Z")
}

///|
test "ZNE archive never hides missing metadata when a dotted selector uses an explicit source" {
  let axes = zne_axes()
  let id = zne_ids[0]
  let names = ["XX.LAB.00.BH1", zne_ids[1], station_id]
  let first = "2020-01-01T00:00:00.75Z"
  let second = "2020-01-01T00:00:02Z"
  let old = {
    ..axes[0],
    channel: {
      ..axes[0].channel,
      source_id: Some(id),
      epoch: { start: None, end: Some(first), },
    },
  }
  let new = {
    ..axes[0],
    channel: {
      ..axes[0].channel,
      source_id: Some(id),
      epoch: { start: Some(second), end: None, },
    },
  }
  let incomplete = [old, new, axes[1], axes[2]]
  let others = axis_run(1, 0, 3) + axis_run(2, 0, 3)
  let alternate = {
    ..old,
    channel: {
      ..old.channel,
      station: "AWAY",
      epoch: { start: Some("2020-01-01T00:00:01Z"), end: Some(second), },
    },
  }
  for
    a in [
      axis_run(0, 0, 3),
      zne_record(id, 0, 0, [1, 0, -1, 2, 1, 0, -1, 2, 1, 0, -1, 2]),
    ] {
    let raw = a + others
    let valid = successful(
      calibrate_zne_archive(incomplete + [alternate], raw, names, archive_band),
    )
    assert_eq(valid.map(r => r.times.length()), [4, 4])
    err_has(
      calibrate_zne_archive(incomplete, raw, zne_ids, archive_band),
      "epoch",
    )
    err_has(
      calibrate_zne_archive(incomplete, raw, names, archive_band),
      "epoch",
    )
    let channels = incomplete.map(o => o.channel)
    err_has(
      calibrate_archive(channels, raw, archive_band, source_id=names[0]),
      "epoch",
    )
    err_has(
      calibrate_sac(
        incomplete,
        raw,
        archive_band,
        source_id=names[0],
        split=true,
      ),
      "epoch",
    )
    let report = successful(inspect_archive(channels, raw, source_id=names[0]))
    assert_true(report.has_errors)
    assert_eq(report.sample_count, 12L)
  }
}

///|
test "ZNE archive rejects ambiguous selectors, incompatible grids and isolated common samples" {
  let raw = axis_run(0, 0, 1) + axis_run(1, 0, 1)
  let axes = zne_axes()
  err_has(
    calibrate_zne_archive(axes, raw + packet(2), zne_ids, archive_band),
    "overlap",
  )
  err_has(
    calibrate_zne_archive(
      axes,
      raw + packet(0, fraction=750000000),
      zne_ids,
      archive_band,
    ),
    "two samples",
  )
  err_has(
    calibrate_zne_archive(
      axes,
      raw + packet(0),
      [zne_ids[0], "XX.LAB.00.BH1", station_id],
      archive_band,
    ),
    "distinct",
  )
  let fast = {
    ..axes[2],
    channel: { ..axes[2].channel, sample_rate: Some(8), },
  }
  err_has(
    calibrate_zne_archive(
      [axes[0], axes[1], fast],
      raw + packet(0, rate=8),
      zne_ids,
      archive_band,
    ),
    "rate",
  )
  err_has(
    calibrate_zne_archive(
      axes,
      raw + packet(0),
      zne_ids,
      archive_band,
      motion=Native,
    ),
    "motion",
  )
  err_has(
    calibrate_zne_archive(axes, raw + packet(0), [station_id], archive_band),
    "three",
  )
}

///|
test "ZNE archive permits an ordered source handover and refuses simultaneous recorder aliases" {
  let axes = zne_axes()
  let names = ["XX.LAB.00.BH1", zne_ids[1], station_id]
  let old = {
    ..axes[0],
    channel: { ..axes[0].channel, source_id: Some("sensor:z-old"), },
  }
  let new = {
    ..axes[0],
    channel: { ..axes[0].channel, source_id: Some("sensor:a-new"), },
  }
  let inventory = [old, new, axes[1], axes[2]]
  let rest = axis_run(1, 0, 2) + axis_run(2, 0, 2)
  let raw = packet(1, sid="sensor:a-new") + rest + packet(0, sid="sensor:z-old")
  let out = successful(
    calibrate_zne_archive(inventory, raw, names, archive_band),
  )
  assert_eq(out.length(), 2)
  assert_eq(out[0].times[0], "2020-01-01T00:00:00.000000000Z")
  assert_eq(out[1].times[0], "2020-01-01T00:00:01.000000000Z")
  err_has(
    calibrate_zne_archive(
      inventory,
      raw + packet(0, sid="sensor:a-new"),
      names,
      archive_band,
    ),
    "overlap",
  )
}
