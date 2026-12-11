// Blackbox L0 tests for platform:local newline normalization (cross-platform).

///|
test "normalize_newlines folds CRLF and lone CR to LF" {
  inspect(@local.normalize_newlines("a\nb\n"), content="a\nb\n")
  inspect(@local.normalize_newlines("a\r\nb\r\n"), content="a\nb\n")
  inspect(@local.normalize_newlines("a\rb"), content="a\nb")
  inspect(@local.normalize_newlines("a\r\n\r\nb"), content="a\n\nb")
  inspect(@local.normalize_newlines(""), content="")
  inspect(@local.normalize_newlines("no newline"), content="no newline")
}

///|
test "normalize_newlines never leaves a CR behind" {
  let inputs : Array[String] = [
    "a\r\nb", "a\rb", "a\r", "\r\n\r\n", "mix\red\r\nlines\n",
  ]
  for input in inputs {
    let normalized = @local.normalize_newlines(input)
    assert_true(@local.is_lf_only(normalized), msg="CR survived: " + normalized)
  }
}

///|
test "is_lf_only reports CR content" {
  assert_true(@local.is_lf_only("plain\nlf"), msg="LF text")
  assert_true(@local.is_lf_only(""), msg="empty text")
  assert_false(@local.is_lf_only("crlf\r\n"), msg="CRLF text")
  assert_false(@local.is_lf_only("lone\rcr"), msg="lone CR text")
}

///|
async test "read_text_normalized normalizes a CRLF file on read" {
  let dir = temp_dir("moonwiki-text-crlf-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/crlf.md"
  // A checkout/editor on Windows may have produced CRLF on disk.
  @fs.write_text(path, "line1\r\nline2\r\n", create_mode=@fs.CreateNew)
  match @local.read_text_normalized(path, 1024) {
    Ok(text) => {
      inspect(text, content="line1\nline2\n")
      assert_true(@local.is_lf_only(text), msg="normalized text is LF-only")
    }
    Err(e) => fail("unexpected error: " + e.message())
  }
}

///|
async test "read_text_normalized keeps the byte budget and reports missing files" {
  let dir = temp_dir("moonwiki-text-budget-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/big.txt"
  @fs.write_text(path, "0123456789", create_mode=@fs.CreateNew)
  match @local.read_text_normalized(path, 4) {
    Ok(_) => fail("oversized file must be rejected")
    Err(e) => assert_true(e is @local.TooLarge(_, 4, _), msg=e.message())
  }
  match @local.read_text_normalized(dir + "/absent.txt", 16) {
    Ok(_) => fail("missing file must fail")
    Err(e) => assert_true(e is @local.Io(_), msg=e.message())
  }
}
