///|
test "samples cannot cross a response change or conceal an overlapping epoch" {
  let old = station(None, Some("2010-01-02"))
  let new_ = station(Some("2010-01-02"), None)
  assert_true(
    select_window(
      [old, new_],
      "FDSN:IU_ANMO__B_H_Z",
      "2010-01-01",
      "2010-01-02",
    )
    is Err(_),
  )
  let broad = station(None, None)
  let other = station(Some("2010-01-02"), Some("2010-01-03"))
  assert_true(
    select_window([broad, other], "IU.ANMO..BHZ", "2010-01-01", "2010-01-04")
    is Err(_),
  )
  assert_true(
    select_window([old, new_], "IU.ANMO..BHZ", "2010-01-02", "2010-01-03")
    is Ok(_),
  )
}

///|
test "valid fractional sampling and clock jitter, gap and duplicate samples" {
  assert_true(
    check_grid(
      [
        "2010-01-01T00:00:00Z", "2010-01-01T00:00:00.027027027Z", "2010-01-01T00:00:00.054055Z",
      ],
      37.0,
    )
    is Ok(_),
  )
  assert_true(
    check_grid(["2010-01-01T00:00:00Z", "2010-01-01T00:00:00.1Z"], 20.0)
    is Err(_),
  )
  assert_true(check_grid(["2010-01-01", "2010-01-01"], 20.0) is Err(_))
}
