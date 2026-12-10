// Blackbox L0 tests for platform:local path safety (no filesystem, no network).

///|
test "normalize unifies separators and drops dot/empty segments" {
  match @local.normalize("src\\a//b/./c/") {
    Ok(p) => assert_true(p == "src/a/b/c", msg="got: " + p)
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "normalize preserves segment casing" {
  match @local.normalize("src/Util.mbt") {
    Ok(p) => assert_true(p == "src/Util.mbt", msg="casing preserved")
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "normalize result is canonical and comparable" {
  let a = @local.normalize("a//b/./c")
  let b = @local.normalize("a/b/c")
  match (a, b) {
    (Ok(x), Ok(y)) =>
      assert_true(x == y, msg="canonical forms must compare equal")
    _ => assert_true(false, msg="both inputs must normalize")
  }
}

///|
test "normalize rejects empty input" {
  match @local.normalize("") {
    Ok(_) => assert_true(false, msg="empty must be rejected")
    Err(e) => assert_true(e is @local.Empty, msg=e.message())
  }
}

///|
test "normalize rejects a path that becomes empty" {
  match @local.normalize("./") {
    Ok(_) => assert_true(false, msg="'.' has no safe relative form")
    Err(e) => assert_true(e is @local.Empty, msg=e.message())
  }
}

///|
test "normalize rejects NUL byte" {
  match @local.normalize("src/a\u{0}.mbt") {
    Ok(_) => assert_true(false, msg="NUL must be rejected")
    Err(e) => assert_true(e is @local.NulByte, msg=e.message())
  }
}

///|
test "normalize rejects UNC path with forward slashes" {
  match @local.normalize("//server/share") {
    Ok(_) => assert_true(false, msg="UNC must be rejected")
    Err(e) => assert_true(e is @local.UncPath, msg=e.message())
  }
}

///|
test "normalize rejects UNC path with backslashes" {
  match @local.normalize("\\\\server\\share") {
    Ok(_) => assert_true(false, msg="UNC must be rejected")
    Err(e) => assert_true(e is @local.UncPath, msg=e.message())
  }
}

///|
test "normalize rejects absolute path" {
  match @local.normalize("/etc/passwd") {
    Ok(_) => assert_true(false, msg="absolute must be rejected")
    Err(e) => assert_true(e is @local.AbsolutePath, msg=e.message())
  }
}

///|
test "normalize rejects drive letter prefixes" {
  match @local.normalize("C:/Users/x") {
    Ok(_) => assert_true(false, msg="drive letter must be rejected")
    Err(e) => assert_true(e is @local.DriveLetter, msg=e.message())
  }
  match @local.normalize("c:relative") {
    Ok(_) => assert_true(false, msg="relative drive letter must be rejected")
    Err(e) => assert_true(e is @local.DriveLetter, msg=e.message())
  }
}

///|
test "normalize rejects parent traversal" {
  match @local.normalize("a/../b") {
    Ok(_) => assert_true(false, msg="'..' must be rejected")
    Err(e) => assert_true(e is @local.DotDotSegment, msg=e.message())
  }
}

///|
test "normalize rejects Windows reserved device names" {
  let samples : Array[String] = [
    "CON", "docs/PRN", "aux.txt", "a/NUL.bak", "COM1", "logs/lpt9.log",
  ]
  for sample in samples {
    match @local.normalize(sample) {
      Ok(p) => assert_true(false, msg="reserved name accepted: " + p)
      Err(e) =>
        assert_true(
          e is @local.ReservedName(_),
          msg=sample + ": " + e.message(),
        )
    }
  }
}

///|
test "normalize accepts COM0/COM10/LPT10 which are not reserved" {
  let samples : Array[String] = ["COM0", "COM10", "lpt10.txt", "console.txt"]
  for sample in samples {
    match @local.normalize(sample) {
      Ok(p) => assert_true(p == sample, msg="unexpected rewrite: " + p)
      Err(e) => assert_true(false, msg=sample + ": " + e.message())
    }
  }
}

///|
test "normalize rejects trailing dot and trailing space" {
  match @local.normalize("docs/readme.") {
    Ok(_) => assert_true(false, msg="trailing dot must be rejected")
    Err(e) => assert_true(e is @local.TrailingDotOrSpace(_), msg=e.message())
  }
  match @local.normalize("docs/readme ") {
    Ok(_) => assert_true(false, msg="trailing space must be rejected")
    Err(e) => assert_true(e is @local.TrailingDotOrSpace(_), msg=e.message())
  }
}

///|
test "normalize rejects alternate data stream colon" {
  match @local.normalize("src/a.mbt:stream") {
    Ok(_) => assert_true(false, msg="colon must be rejected")
    Err(e) => assert_true(e is @local.IllegalChar(_), msg=e.message())
  }
}

///|
test "normalize rejects control characters" {
  match @local.normalize("src/a\u{1}b.mbt") {
    Ok(_) => assert_true(false, msg="control char must be rejected")
    Err(e) => assert_true(e is @local.IllegalChar(_), msg=e.message())
  }
}

///|
test "is_safe_relative reflects normalize" {
  assert_true(@local.is_safe_relative("src/a.mbt"))
  assert_false(@local.is_safe_relative("../a.mbt"))
  assert_false(@local.is_safe_relative("C:/a.mbt"))
  assert_false(@local.is_safe_relative("CON"))
}

///|
test "is_reserved_name is case-insensitive and stem based" {
  assert_true(@local.is_reserved_name("con"))
  assert_true(@local.is_reserved_name("Com4.txt"))
  assert_true(@local.is_reserved_name("LPT1"))
  assert_false(@local.is_reserved_name("command"))
  assert_false(@local.is_reserved_name("COM0"))
  assert_false(@local.is_reserved_name("COM10"))
}
