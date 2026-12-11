// Blackbox L0 tests for platform:local filesystem primitives.

///|
async test "atomic write creates a new file with exact content" {
  let dir = temp_dir("moonwiki-fs-create-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/page.md"
  match @local.atomic_write_text(path, "hello\nworld") {
    Ok(_) => ()
    Err(e) => fail("unexpected error: " + e.message())
  }
  inspect(read_text_or_fail(path), content="hello\nworld")
  assert_false(@fs.exists(path + ".moonwiki-tmp"))
}

///|
async test "atomic write refuses to overwrite by default" {
  let dir = temp_dir("moonwiki-fs-refuse-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/page.md"
  @fs.write_text(path, "old", create_mode=@fs.CreateNew)
  match @local.atomic_write_text(path, "new") {
    Ok(_) => fail("overwrite must be rejected without explicit consent")
    Err(e) => assert_true(e is @local.AlreadyExists(_), msg=e.message())
  }
  inspect(read_text_or_fail(path), content="old")
  assert_false(@fs.exists(path + ".moonwiki-tmp"))
}

///|
async test "atomic write replaces when overwrite is explicit" {
  let dir = temp_dir("moonwiki-fs-replace-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/page.md"
  @fs.write_text(path, "old", create_mode=@fs.CreateNew)
  match @local.atomic_write_text(path, "new", overwrite=true) {
    Ok(_) => ()
    Err(e) => fail("unexpected error: " + e.message())
  }
  inspect(read_text_or_fail(path), content="new")
  assert_false(@fs.exists(path + ".moonwiki-tmp"))
}

///|
async test "atomic write cleans the temporary file when rename fails" {
  let dir = temp_dir("moonwiki-fs-cleanup-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  // The target is an existing directory, so the final rename must fail and
  // the sibling temporary file must be removed.
  @fs.mkdir(dir + "/blocked")
  match @local.atomic_write_text(dir + "/blocked", "content", overwrite=true) {
    Ok(_) => fail("rename onto a directory must fail")
    Err(e) => assert_true(e is @local.Io(_), msg=e.message())
  }
  assert_false(@fs.exists(dir + "/blocked.moonwiki-tmp"))
}

///|
async test "read_text_bounded accepts files within the byte budget" {
  let dir = temp_dir("moonwiki-fs-bounded-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/small.txt"
  @fs.write_text(path, "abc", create_mode=@fs.CreateNew)
  match @local.read_text_bounded(path, 3) {
    Ok(text) => inspect(text, content="abc")
    Err(e) => fail("unexpected error: " + e.message())
  }
}

///|
async test "read_text_bounded rejects oversized files with the actual size" {
  let dir = temp_dir("moonwiki-fs-too-large-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/big.txt"
  @fs.write_text(path, "0123456789", create_mode=@fs.CreateNew)
  match @local.read_text_bounded(path, 4) {
    Ok(_) => fail("oversized file must be rejected")
    Err(e) => {
      assert_true(e is @local.TooLarge(_, 4, _), msg=e.message())
      assert_true(e.message().contains("10 > 4"), msg=e.message())
    }
  }
}

///|
async test "read_text_head truncates at the byte limit and flags it" {
  let dir = temp_dir("moonwiki-fs-head-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/head.txt"
  @fs.write_text(path, "abcdefg", create_mode=@fs.CreateNew)
  match @local.read_text_head(path, 3) {
    Ok(pair) => {
      inspect(pair.0, content="abc")
      assert_true(pair.1, msg="truncation must be reported")
    }
    Err(e) => fail("unexpected error: " + e.message())
  }
  match @local.read_text_head(path, 100) {
    Ok(pair) => {
      inspect(pair.0, content="abcdefg")
      assert_false(pair.1, msg="complete file must not be flagged")
    }
    Err(e) => fail("unexpected error: " + e.message())
  }
}

///|
async test "read_text_bounded reports a missing file instead of panicking" {
  let dir = temp_dir("moonwiki-fs-missing-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  match @local.read_text_bounded(dir + "/absent.txt", 16) {
    Ok(_) => fail("missing file must fail")
    Err(e) => assert_true(e is @local.Io(_), msg=e.message())
  }
}

///|
test "resolve_under joins a safe relative path" {
  match @local.resolve_under("out/wiki", "a/b.md") {
    Ok(path) => inspect(path, content="out/wiki/a/b.md")
    Err(e) => fail("unexpected error: " + e.message())
  }
  match @local.resolve_under("out/wiki/", "./a.md") {
    Ok(path) => inspect(path, content="out/wiki/a.md")
    Err(e) => fail("unexpected error: " + e.message())
  }
}

///|
test "resolve_under rejects traversal and absolute targets" {
  match @local.resolve_under("out/wiki", "../secrets.md") {
    Ok(_) => fail("traversal must be rejected")
    Err(e) => assert_true(e is @local.DotDotSegment, msg=e.message())
  }
  match @local.resolve_under("out/wiki", "/etc/passwd") {
    Ok(_) => fail("absolute target must be rejected")
    Err(e) => assert_true(e is @local.AbsolutePath, msg=e.message())
  }
}

///|
async test "atomic write persists LF bytes verbatim on every platform" {
  let dir = temp_dir("moonwiki-fs-lf-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/page.md"
  let content = "title: 中文\n\nbody line\n"
  match @local.atomic_write_text(path, content) {
    Ok(_) => ()
    Err(e) => fail("unexpected error: " + e.message())
  }
  let raw = @fs.read_binary(path)
  inspect(raw.length(), content=@utf8.encode(content).length().to_string())
  // No newline translation: the on-disk bytes are exactly the UTF-8 bytes.
  let expected = @utf8.encode(content)
  let mut index = 0
  while index < expected.length() {
    assert_true(
      raw[index] == expected[index],
      msg="byte mismatch at " + index.to_string(),
    )
    index = index + 1
  }
  let text = @utf8.decode_lossy(raw)
  assert_true(@local.is_lf_only(text), msg="generated artifact must be LF-only")
}

///|
async test "atomic_write_bytes replaces and refuses overwrite like the text variant" {
  let dir = temp_dir("moonwiki-fs-bytes-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/state.json"
  let first = @utf8.encode("{\"v\":1}")
  let second = @utf8.encode("{\"v\":2}")
  match @local.atomic_write_bytes(path, first) {
    Ok(_) => ()
    Err(e) => fail("unexpected error: " + e.message())
  }
  inspect(@utf8.decode_lossy(@fs.read_binary(path)), content="{\"v\":1}")
  match @local.atomic_write_bytes(path, second) {
    Ok(_) => fail("overwrite must be rejected without explicit consent")
    Err(e) => assert_true(e is @local.AlreadyExists(_), msg=e.message())
  }
  match @local.atomic_write_bytes(path, second, overwrite=true) {
    Ok(_) => ()
    Err(e) => fail("unexpected error: " + e.message())
  }
  inspect(@utf8.decode_lossy(@fs.read_binary(path)), content="{\"v\":2}")
  assert_false(@fs.exists(path + ".moonwiki-tmp"))
}
