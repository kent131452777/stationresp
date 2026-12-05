///|
fn digitizer(number : Int32, input : Double, factor : Int32) -> @model.Stage {
  stage(
    @model.GainOnly,
    number~,
    unit="counts",
    decimation=Some({
      input_rate: input,
      factor,
      offset: 0,
      delay: 0.0,
      correction: 0.0,
    }),
  )
}

///|
test "decimation outputs must match the next declared stage input and the final channel rate" {
  let first = digitizer(1, 160.0, 4)
  let middle = stage(@model.GainOnly, number=2, unit="", output="")
  let last = digitizer(3, 40.0, 2)
  let good = channel([last, middle, first], sample_rate=20.0)
  check_value(run_response(good, [2.0])[0], 2.0, 1.0, 0.0)
  let broken = digitizer(3, 80.0, 4)
  expect_error(
    channel([first, middle, broken], sample_rate=20.0),
    [1.0],
    "stage 3",
  )
  expect_error(
    channel([first, middle, last], sample_rate=10.0),
    [1.0],
    "channel sample rate",
  )
}

///|
test "a rounded rate in an otherwise consistent decimation chain is usable" {
  let station = channel([digitizer(1, 40.0, 3)], sample_rate=13.333333)
  check_value(run_response(station, [1.0])[0], 1.0, 1.0, 0.0)
  check_value(
    run_response(channel([digitizer(1, 40.0, 3)]), [1.0])[0],
    1.0,
    1.0,
    0.0,
  )
}
