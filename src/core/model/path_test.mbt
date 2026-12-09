// Blackbox L0 tests for RepoPath (contract: core:model@v1).

///|
test "parse accepts a simple relative path" {
  match @model.RepoPath::parse("src/a.mbt") {
    Ok(p) => assert_true(p.to_string() == "src/a.mbt", msg="preserves input")
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "parse accepts a single-segment path" {
  match @model.RepoPath::parse("moon.pkg") {
    Ok(p) => assert_true(p.to_string() == "moon.pkg", msg="single segment ok")
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "to_string round-trips the original casing" {
  match @model.RepoPath::parse("src/Util.mbt") {
    Ok(p) =>
      assert_true(p.to_string() == "src/Util.mbt", msg="casing preserved")
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "rejects empty path" {
  match @model.RepoPath::parse("") {
    Ok(_) => assert_true(false, msg="empty path must be rejected")
    Err(e) =>
      assert_true(e.message().contains("must not be empty"), msg=e.message())
  }
}

///|
test "rejects absolute path with leading slash" {
  match @model.RepoPath::parse("/etc/passwd") {
    Ok(_) => assert_true(false, msg="absolute path must be rejected")
    Err(e) =>
      assert_true(e.message().contains("must be relative"), msg=e.message())
  }
}

///|
test "rejects UNC path with leading double slash" {
  match @model.RepoPath::parse("//server/share") {
    Ok(_) => assert_true(false, msg="UNC path must be rejected")
    Err(e) => assert_true(e.message().contains("UNC"), msg=e.message())
  }
}

///|
test "rejects drive letter prefix" {
  match @model.RepoPath::parse("C:/Users/x") {
    Ok(_) => assert_true(false, msg="drive letter must be rejected")
    Err(e) => assert_true(e.message().contains("drive letter"), msg=e.message())
  }
}

///|
test "rejects backslash" {
  match @model.RepoPath::parse("src\\a.mbt") {
    Ok(_) => assert_true(false, msg="backslash must be rejected")
    Err(e) => assert_true(e.message().contains("backslash"), msg=e.message())
  }
}

///|
test "rejects NUL byte" {
  match @model.RepoPath::parse("src/a\u{0}.mbt") {
    Ok(_) => assert_true(false, msg="NUL must be rejected")
    Err(e) => assert_true(e.message().contains("NUL"), msg=e.message())
  }
}

///|
test "rejects empty segment from trailing slash" {
  match @model.RepoPath::parse("src/") {
    Ok(_) => assert_true(false, msg="empty segment must be rejected")
    Err(e) =>
      assert_true(e.message().contains("empty segment"), msg=e.message())
  }
}

///|
test "rejects dot segment" {
  match @model.RepoPath::parse("src/./a.mbt") {
    Ok(_) => assert_true(false, msg="dot segment must be rejected")
    Err(e) => assert_true(e.message().contains("'.'"), msg=e.message())
  }
}

///|
test "rejects dotdot segment" {
  match @model.RepoPath::parse("src/../a.mbt") {
    Ok(_) => assert_true(false, msg="dotdot segment must be rejected")
    Err(e) => assert_true(e.message().contains("'..'"), msg=e.message())
  }
}

///|
test "compare is case-sensitive" {
  let a = @model.RepoPath::parse("src/Util.mbt")
  let b = @model.RepoPath::parse("src/util.mbt")
  match (a, b) {
    (Ok(x), Ok(y)) => {
      assert_true(x.compare(y) != 0, msg="Util != util")
      assert_true(x.to_string() != y.to_string(), msg="strings differ")
    }
    _ => assert_true(false, msg="both should parse")
  }
}

///|
test "equal paths compare to zero" {
  let a = @model.RepoPath::parse("src/a.mbt")
  let b = @model.RepoPath::parse("src/a.mbt")
  match (a, b) {
    (Ok(x), Ok(y)) =>
      assert_true(x.compare(y) == 0, msg="identical paths compare equal")
    _ => assert_true(false, msg="both should parse")
  }
}

///|
test "rejects empty segment from consecutive separators" {
  match @model.RepoPath::parse("a//b") {
    Ok(_) => assert_true(false, msg="consecutive separators rejected")
    Err(e) =>
      assert_true(e.message().contains("empty segment"), msg=e.message())
  }
}
