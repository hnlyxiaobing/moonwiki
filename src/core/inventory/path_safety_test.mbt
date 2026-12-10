// Blackbox L0 tests for write-out path safety.

///|
test "path safety accepts an ordinary path" {
  match @inventory.check_path_safety("src/core/model/path.mbt") {
    Ok(_) => assert_true(true, msg="ordinary path")
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "path safety rejects the CON reserved name" {
  match @inventory.check_path_safety("docs/CON") {
    Ok(_) => assert_true(false, msg="CON must be rejected")
    Err(e) => assert_true(e.message().contains("reserved"), msg=e.message())
  }
}

///|
test "path safety rejects a reserved name with an extension, case-insensitively" {
  match @inventory.check_path_safety("docs/con.txt") {
    Ok(_) => assert_true(false, msg="con.txt must be rejected")
    Err(e) => assert_true(e.message().contains("reserved"), msg=e.message())
  }
}

///|
test "reserved-name predicate covers COM1-9 and LPT1-9 forms" {
  assert_true(@inventory.is_windows_reserved_name("COM1"), msg="COM1")
  assert_true(@inventory.is_windows_reserved_name("com9.log"), msg="com9.log")
  assert_true(@inventory.is_windows_reserved_name("LPT9"), msg="LPT9")
  assert_true(
    @inventory.is_windows_reserved_name("lpt1.tar.gz"),
    msg="lpt1.tar.gz",
  )
}

///|
test "reserved-name predicate accepts look-alike names" {
  assert_true(
    @inventory.is_windows_reserved_name("console") == false,
    msg="console",
  )
  assert_true(
    @inventory.is_windows_reserved_name("COM0") == false,
    msg="COM0 is not reserved",
  )
  assert_true(
    @inventory.is_windows_reserved_name("COM10") == false,
    msg="COM10 is not reserved",
  )
}

///|
test "path safety rejects a segment ending in a space" {
  match @inventory.check_path_safety("docs/notes ") {
    Ok(_) => assert_true(false, msg="trailing space must be rejected")
    Err(e) => assert_true(e.message().contains("space or dot"), msg=e.message())
  }
}

///|
test "path safety rejects a segment ending in a dot" {
  match @inventory.check_path_safety("docs/notes.") {
    Ok(_) => assert_true(false, msg="trailing dot must be rejected")
    Err(e) => assert_true(e.message().contains("space or dot"), msg=e.message())
  }
}

///|
test "path safety rejects a nested reserved directory segment" {
  match @inventory.check_path_safety("dir/NUL/file.txt") {
    Ok(_) => assert_true(false, msg="nested NUL must be rejected")
    Err(e) => assert_true(e.message().contains("reserved"), msg=e.message())
  }
}

///|
test "case-insensitive collisions are detected for case-only differences" {
  match
    @inventory.check_case_insensitive_collisions(["Foo/bar.mbt", "foo/bar.mbt"]) {
    Ok(_) => assert_true(false, msg="case-only difference must collide")
    Err(e) =>
      assert_true(e.message().contains("differ only by case"), msg=e.message())
  }
}

///|
test "exact duplicate paths are not case-insensitive collisions" {
  match
    @inventory.check_case_insensitive_collisions(["src/a.mbt", "src/a.mbt"]) {
    Ok(_) => assert_true(true, msg="exact duplicates are not collisions")
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "distinct paths pass the case-insensitive collision check" {
  match
    @inventory.check_case_insensitive_collisions([
      "src/a.mbt", "src/b.mbt", "docs/readme.md",
    ]) {
    Ok(_) => assert_true(true, msg="distinct paths")
    Err(e) => assert_true(false, msg=e.message())
  }
}
