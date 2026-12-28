///|
test "wbtest: sanitize_diagnostic preserves non-BMP chars and neutralizes controls" {
  let cleaned = sanitize_diagnostic("bad 🎉 path 𠮷\nnext\tend")
  assert_true(cleaned.contains("🎉"), msg="emoji kept: " + cleaned)
  assert_true(
    cleaned.contains("𠮷"),
    msg="Extension-B ideograph kept: " + cleaned,
  )
  assert_true(!cleaned.contains("\n"), msg="newline replaced by space")
  assert_true(!cleaned.contains("\t"), msg="tab replaced by space")
}

///|
test "wbtest: sanitize_diagnostic bounds by scalar chars without breaking pairs" {
  let mut raw = ""
  let mut k = 0
  while k < 600 {
    raw = raw + "🎉"
    k = k + 1
  }
  let cleaned = sanitize_diagnostic(raw)
  let chars = cleaned.to_array()
  assert_eq(chars.length(), MAX_DIAGNOSTIC)
  assert_true(cleaned.contains("🎉"), msg="truncation keeps whole emoji")
}
