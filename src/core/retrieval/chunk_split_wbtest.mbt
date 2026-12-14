// Whitebox tests for the allocation-free UTF-8 length helper.
//
// `utf8_len` decides the chunk byte budget, so it must agree with the UTF-8
// encoding on every code-point class. The expected values below are the UTF-8
// byte lengths from the standard ranges (1/2/3/4 bytes), stated explicitly so
// this test does not depend on the encoder it replaced.

///|
test "utf8_len counts UTF-8 bytes per code-point class" {
  let cases : Array[(String, Int32)] = [
    ("", 0),
    ("a", 1),
    ("abc", 3),
    // C0 control characters: one byte each.
    ("\u{0}", 1),
    // Last one-byte and first two-byte code points.
    ("\u{7F}", 1),
    ("\u{80}", 2),
    // Last two-byte and first three-byte code points.
    ("\u{7FF}", 2),
    ("\u{800}", 3),
    // Last BMP code point and CJK.
    ("\u{FFFF}", 3),
    ("中", 3),
    ("中文", 6),
    // Combining mark follows the base character: 1 + 2 bytes.
    ("e\u{301}", 3),
    // Non-BMP: a UTF-16 surrogate pair is one four-byte code point.
    ("😀", 4),
    ("😀😀😀", 12),
    // Mixed content.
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
