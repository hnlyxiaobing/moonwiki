// Blackbox L0 tests for the platform:local content digest.

///|
test "content_digest is deterministic and 16 lowercase hex digits" {
  let first = @local.content_digest("hello world")
  let second = @local.content_digest("hello world")
  inspect(first, content=second)
  inspect(first.length(), content="16")
  for c in first {
    let code = c.to_int()
    let is_digit = code >= 48 && code <= 57
    let is_lower_hex = code >= 97 && code <= 102
    assert_true(
      is_digit || is_lower_hex,
      msg="non-lowercase-hex digit: " + first,
    )
  }
}

///|
test "content_digest distinguishes content" {
  assert_true(
    @local.content_digest("a") != @local.content_digest("b"),
    msg="different content must have different digests",
  )
  assert_true(
    @local.content_digest("a") != @local.content_digest("a "),
    msg="trailing whitespace is content",
  )
  assert_true(
    @local.content_digest("a\r\nb") != @local.content_digest("a\nb"),
    msg="CRLF and LF are different bytes",
  )
}

///|
test "content_digest_bytes matches content_digest over UTF-8" {
  let text = "中文 page\n"
  inspect(
    @local.content_digest_bytes(@utf8.encode(text)),
    content=@local.content_digest(text),
  )
}
