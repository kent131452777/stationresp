///|
test "uniform sampling crosses an inserted UTC second, including slow clocks" {
  assert_true(
    check_grid(
      [
        "2016-12-31T23:59:59.500Z", "2016-12-31T23:59:60.000Z", "2016-12-31T23:59:60.500Z",
        "2017-01-01T00:00:00Z",
      ],
      2.0,
    )
    is Ok(_),
  )
  assert_true(
    check_grid(["2016-12-31T23:59:58Z", "2017-01-01T00:00:01Z"], 0.25) is Ok(_),
  )
  assert_true(
    check_grid(["2016-12-31T23:59:59Z", "2017-01-01T00:00:00Z"], 1.0) is Err(_),
  )
}
