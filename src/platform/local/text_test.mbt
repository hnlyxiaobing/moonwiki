// Blackbox L0 tests for platform:local newline normalization (cross-platform).

///|
/// The pre-optimization implementation, kept verbatim as the behavioural
/// oracle: every input must normalize to exactly what it produced.
fn reference_normalize_newlines(text : String) -> String {
  let mut out = ""
  let mut pending_cr = false
  for c in text {
    if pending_cr {
      pending_cr = false
      out = out + "\n"
      if c == '\n' {
        continue
      }
    }
    if c == '\r' {
      pending_cr = true
    } else {
      out = out + c.to_string()
    }
  }
  if pending_cr {
    out = out + "\n"
  }
  out
}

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
/// Boundary shapes the batch state machine has to get right: trailing CR,
/// consecutive CR, CR at the very start/end, CRLF split across the scan end.
test "normalize_newlines handles CR edge shapes" {
  let cases : Array[(String, String)] = [
    ("\r", "\n"),
    ("\r\n", "\n"),
    ("\n\r", "\n\n"),
    ("\r\r", "\n\n"),
    ("\r\r\n", "\n\n"),
    ("a\r", "a\n"),
    ("a\r\r\nb", "a\n\nb"),
    ("\r\na", "\na"),
    ("a\n\rb", "a\n\nb"),
    ("a\r\n\r", "a\n\n"),
    ("\r\ra\r\r", "\n\na\n\n"),
  ]
  for pair in cases {
    let (input, expected) = pair
    let actual = @local.normalize_newlines(input)
    assert_true(
      actual == expected,
      msg="input " + input.escape() + " -> " + actual.escape(),
    )
  }
}

///|
/// Unicode must pass through untouched: BMP (CJK), non-BMP (surrogate pair),
/// combining marks and C0 control characters around the rewritten CRs.
test "normalize_newlines preserves Unicode and control code units" {
  let cases : Array[(String, String)] = [
    ("中文\r\n结束", "中文\n结束"),
    ("emoji😀\r\nend", "emoji😀\nend"),
    ("e\u{301}\r\nx", "e\u{301}\nx"),
    ("\u{0}\r\u{1}", "\u{0}\n\u{1}"),
    ("😀😀\r😀", "😀😀\n😀"),
    ("tab\there\r\n", "tab\there\n"),
  ]
  for pair in cases {
    let (input, expected) = pair
    let actual = @local.normalize_newlines(input)
    assert_true(
      actual == expected,
      msg="input " + input.escape() + " -> " + actual.escape(),
    )
  }
}

///|
/// Differential check against the old implementation over a generated matrix
/// (ASCII, CJK, emoji, control characters, every CR/LF juxtaposition).
test "normalize_newlines matches the reference implementation" {
  let alphabet : Array[String] = [
    "a", "b", " ", "\n", "\r", "\r\n", "中", "😀", "\u{0}", "\t",
  ]
  let inputs : Array[String] = ["", "\n", "\r"]
  // Deterministic exhaustive matrix over all three-part combinations.
  for x in alphabet {
    for y in alphabet {
      inputs.push(x + y)
      for z in alphabet {
        inputs.push(x + y + z)
      }
    }
  }
  for input in inputs {
    let expected = reference_normalize_newlines(input)
    let actual = @local.normalize_newlines(input)
    if actual != expected {
      fail(
        "mismatch for input " +
        input.escape() +
        ": expected " +
        expected.escape() +
        " got " +
        actual.escape(),
      )
    }
  }
}

///|
/// A large CRLF document (the shape that used to be quadratic) still matches
/// the reference byte for byte.
test "normalize_newlines matches the reference on a large CRLF document" {
  let buf = StringBuilder()
  for i in 0..<2000 {
    buf.write_string("line ")
    buf.write_string(i.to_string())
    buf.write_string(" of the document\r\n")
  }
  let input = buf.to_string()
  let expected = reference_normalize_newlines(input)
  let actual = @local.normalize_newlines(input)
  assert_true(actual == expected, msg="large CRLF document matches reference")
  assert_true(
    @local.is_lf_only(actual),
    msg="large CRLF input normalizes to LF only",
  )
}

///|
/// LF-only input is returned without a copy (the publish fast path).
test "normalize_newlines returns LF-only input unchanged" {
  let input = "already\nlf\nonly"
  let normalized = @local.normalize_newlines(input)
  assert_true(normalized == input, msg="content preserved")
  assert_true(
    physical_equal(normalized, input),
    msg="LF-only input must not be copied",
  )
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
