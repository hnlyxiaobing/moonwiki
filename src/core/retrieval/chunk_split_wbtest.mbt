///|
test "utf8_len counts UTF-8 bytes per code-point class" {
  let cases : Array[(String, Int32)] = [
    ("", 0),
    ("a", 1),
    ("abc", 3),
    ("\u{0}", 1),
    ("\u{7F}", 1),
    ("\u{80}", 2),
    ("\u{7FF}", 2),
    ("\u{800}", 3),
    ("\u{FFFF}", 3),
    ("中", 3),
    ("中文", 6),
    ("e\u{301}", 3),
    ("😀", 4),
    ("😀😀😀", 12),
    ("a😀中\u{0}", 1 + 4 + 3 + 1),
    ("line1\nline2\r\n", 13),
  ]
  for pair in cases {
    let (sample, expected) = pair
    let actual = utf8_len(sample)
    if actual != expected {
      fail(
        "utf8_len(" +
        sample.escape() +
        ") = " +
        actual.to_string() +
        ", expected " +
        expected.to_string(),
      )
    }
  }
}
