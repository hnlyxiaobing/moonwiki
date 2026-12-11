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

// ---------------------------------------------------------------------------
// Plan-level output-path gate (architecture §9.3: planning and write-out)
// ---------------------------------------------------------------------------

///|
test "structural path gate accepts ordinary planned paths" {
  let paths : Array[String] = ["wiki/index.md", "wiki/modules/auth.md"]
  for path in paths {
    match @inventory.check_structural_path_safety(path) {
      Ok(_) => ()
      Err(e) => assert_true(false, msg=path + " => " + e.message())
    }
  }
  match @inventory.check_write_path_plan(paths) {
    Ok(_) => assert_true(true, msg="safe plan accepted")
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "structural path gate rejects traversal, absolute and drive paths" {
  let cases : Array[String] = [
    "../escape.md", "wiki/../../escape.md", "/absolute.md", "C:/drive.md", "c:\\drive.md",
    "\\\\server\\\\share\\\\x.md",
  ]
  for path in cases {
    match @inventory.check_structural_path_safety(path) {
      Ok(_) => assert_true(false, msg="must reject: " + path)
      Err(_) => ()
    }
    match @inventory.check_write_path_plan([path]) {
      Ok(_) => assert_true(false, msg="plan must reject: " + path)
      Err(_) => ()
    }
  }
}

///|
test "structural path gate rejects empty, NUL, control, empty and dot segments" {
  let cases : Array[String] = [
    "", "a\u{0}b", "a\u{1}b", "a//b", "wiki/./page.md", "wiki/../page.md", "wiki/",
    "wiki/pa?ge.md", "wiki/pa*ge.md", "wiki/pa|ge.md", "wiki/pa\"ge.md", "wiki/pa<ge.md",
  ]
  for path in cases {
    match @inventory.check_structural_path_safety(path) {
      Ok(_) => assert_true(false, msg="must reject: " + path)
      Err(_) => ()
    }
  }
}

///|
test "reserved-name hardening covers CONIN and CONOUT and superscript devices" {
  assert_true(
    @inventory.is_windows_reserved_name("CONIN$"),
    msg="CONIN$ reserved",
  )
  assert_true(
    @inventory.is_windows_reserved_name("conout$.log"),
    msg="conout$.log reserved",
  )
  assert_true(
    @inventory.is_windows_reserved_name("COM\u{00B9}"),
    msg="COM superscript-1 reserved",
  )
  assert_true(
    @inventory.is_windows_reserved_name("lpt\u{00B3}.txt"),
    msg="LPT superscript-3 reserved",
  )
  // The documented non-reserved look-alikes stay accepted.
  assert_true(!@inventory.is_windows_reserved_name("COM0"), msg="COM0 ok")
  assert_true(!@inventory.is_windows_reserved_name("console"), msg="console ok")
}

///|
test "plan gate rejects Windows reserved names and trailing dot/space" {
  match @inventory.check_write_path_plan(["wiki/CON/page.md"]) {
    Ok(_) => assert_true(false, msg="reserved segment must be rejected")
    Err(e) => assert_true(e.message().contains("reserved"), msg=e.message())
  }
  match @inventory.check_write_path_plan(["wiki/notes./page.md"]) {
    Ok(_) => assert_true(false, msg="trailing dot segment must be rejected")
    Err(e) => assert_true(e.message().contains("space or dot"), msg=e.message())
  }
}

///|
test "plan gate rejects ASCII and Unicode case-insensitive collisions" {
  match @inventory.check_write_path_plan(["Docs/Readme.md", "docs/readme.md"]) {
    Ok(_) => assert_true(false, msg="ASCII case collision must be rejected")
    Err(e) =>
      assert_true(e.message().contains("differ only by case"), msg=e.message())
  }
  // Unicode case folding / NFC-NFD normalization conflicts are NOT detected:
  // the toolchain surface exposes no Unicode normalizer and `to_lower` does not
  // fold non-ASCII case. This class stays explicitly `unverified` (see
  // path_safety.mbt docs and the task-1 report); the write-out layer's portable
  // normalizer also does no case folding, so callers get no silent guarantee.
  let non_ascii = ["docs/\u{00C4}.md", "docs/\u{00E4}.md"]
  match @inventory.check_write_path_plan(non_ascii) {
    Ok(_) =>
      assert_true(
        true,
        msg="documented limitation: non-ASCII case folding unverified",
      )
    Err(e) => assert_true(false, msg="unexpected rejection: " + e.message())
  }
}

// ---------------------------------------------------------------------------
// The plan gate is wired into build_manifest (rejection before any write)
// ---------------------------------------------------------------------------

///|
test "build_manifest rejects traversal, absolute and drive-letter paths" {
  let bad : Array[String] = [
    "../escape.md", "/absolute.md", "C:/drive.md", "a\\b.md",
  ]
  for path in bad {
    match run(simple_policy(1_000_000, 100, 100_000), [raw(path, 10)]) {
      Ok(_) => assert_true(false, msg="manifest must reject: " + path)
      Err(e) =>
        assert_true(
          e.message().contains("invalid repository path"),
          msg=path + " => " + e.message(),
        )
    }
  }
}

///|
test "build_manifest rejects reserved names and case collisions" {
  match run(simple_policy(1_000_000, 100, 100_000), [raw("docs/CON", 10)]) {
    Ok(_) => assert_true(false, msg="reserved name must be rejected")
    Err(e) => assert_true(e.message().contains("reserved"), msg=e.message())
  }
  match
    run(simple_policy(1_000_000, 100, 100_000), [
      raw("Foo/bar.mbt", 10),
      raw("foo/bar.mbt", 10),
    ]) {
    Ok(_) => assert_true(false, msg="case collision must be rejected")
    Err(e) =>
      assert_true(e.message().contains("differ only by case"), msg=e.message())
  }
}

///|
test "build_manifest accepts a safe planned path set" {
  match
    run(simple_policy(1_000_000, 100, 100_000), [
      raw("src/a.mbt", 10),
      raw("docs/b.md", 20),
    ]) {
    Ok(result) =>
      assert_true(
        result.snapshot().entry_count() == 2,
        msg="safe plan accepted",
      )
    Err(e) => assert_true(false, msg=e.message())
  }
}
