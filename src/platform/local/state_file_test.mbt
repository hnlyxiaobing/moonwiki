// Blackbox L0 tests for the workspace state-file persistence reader
// (architecture sections 5.6 and 7.1/7.2).
//
// Every fixture uses its own system temporary directory; no network, no clock,
// no real model. The reader never parses the schema -- that is covered by the
// api/session state tests -- so these cases pin the byte-level contract only.

///|
/// A state fixture path under `dir`.
fn state_path_of(dir : String) -> String {
  dir + "/" + @local.workspace_state_relative
}

///|
async fn write_state_bytes(dir : String, bytes : Bytes) -> Unit {
  @fs.mkdir(dir + "/.moonwiki", recursive=true, allow_existing=true) catch {
    err => fail("cannot create .moonwiki: " + err.to_string())
  }
  @fs.write_binary(state_path_of(dir), bytes, create_mode=@fs.CreateOrTruncate) catch {
    err => fail("cannot write state fixture: " + err.to_string())
  }
}

///|
async fn write_state_text(dir : String, text : String) -> Unit {
  write_state_bytes(dir, @utf8.encode(text))
}

///|
test "workspace state relative path and byte cap are stable" {
  inspect(@local.workspace_state_relative, content=".moonwiki/state.json")
  assert_true(
    @local.workspace_state_max_bytes == 4_194_304,
    msg="the default state byte cap is four mebibytes",
  )
}

///|
async test "an absent state file reads as None" {
  let dir = temp_dir("moonwiki-state-absent-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  match @local.read_state_file(dir) {
    Ok(None) => ()
    Ok(Some(_)) => fail("a missing state file must read as None")
    Err(e) => fail("absent state must not be an error: " + e.message())
  }
}

///|
async test "an existing state file is returned byte-identically" {
  let dir = temp_dir("moonwiki-state-read-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let text = "{\"schema_version\":1,\"snapshot_id\":\"snap-1\"}\n"
  write_state_text(dir, text)
  match @local.read_state_file(dir) {
    Ok(Some(actual)) =>
      assert_true(actual == text, msg="state text must round-trip exactly")
    Ok(None) => fail("the written state file was reported missing")
    Err(e) => fail("reading a valid state file failed: " + e.message())
  }
  // A trailing separator on the root does not change the target.
  match @local.read_state_file(dir + "/") {
    Ok(Some(actual)) =>
      assert_true(actual == text, msg="root with a separator resolves the same")
    Ok(None) => fail("root with a separator read nothing")
    Err(e) => fail("root with a separator failed: " + e.message())
  }
}

///|
async test "the state digest is deterministic and matches content_digest" {
  let text = "{\"schema_version\":1}\n"
  inspect(@local.state_file_digest(text), content=@local.content_digest(text))
  assert_true(
    @local.state_file_digest("a") != @local.state_file_digest("b"),
    msg="different state text yields a different digest",
  )
}

///|
async test "a CRLF state file is rejected instead of normalized" {
  let dir = temp_dir("moonwiki-state-crlf-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  write_state_text(dir, "{\"schema_version\":1}\r\n")
  match @local.read_state_file(dir) {
    Ok(_) => fail("a CRLF state file must be rejected")
    Err(@local.InvalidContent(detail)) =>
      assert_true(
        detail.contains("LF"),
        msg="CR diagnostic mentions LF: " + detail,
      )
    Err(e) => fail("unexpected error: " + e.message())
  }
}

///|
async test "a NUL byte in the state file is rejected" {
  let dir = temp_dir("moonwiki-state-nul-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  write_state_bytes(dir, b"{\"schema_version\":1}\x00")
  match @local.read_state_file(dir) {
    Ok(_) => fail("a NUL byte must be rejected")
    Err(@local.InvalidContent(detail)) =>
      assert_true(detail.contains("NUL"), msg="NUL diagnostic: " + detail)
    Err(e) => fail("unexpected error: " + e.message())
  }
}

///|
async test "an empty state file is rejected" {
  let dir = temp_dir("moonwiki-state-empty-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  write_state_bytes(dir, b"")
  match @local.read_state_file(dir) {
    Ok(_) => fail("an empty state file must be rejected")
    Err(@local.InvalidContent(detail)) =>
      assert_true(detail.contains("empty"), msg="empty diagnostic: " + detail)
    Err(e) => fail("unexpected error: " + e.message())
  }
}

///|
async test "invalid UTF-8 in the state file is rejected" {
  let dir = temp_dir("moonwiki-state-utf8-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  write_state_bytes(dir, b"\xff\xfe")
  match @local.read_state_file(dir) {
    Ok(_) => fail("invalid UTF-8 must be rejected")
    Err(@local.NotUtf8(_)) => ()
    Err(e) => fail("unexpected error: " + e.message())
  }
}

///|
async test "the state byte budget is enforced before decoding" {
  let dir = temp_dir("moonwiki-state-large-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let text = "{\"schema_version\":1}\n"
  write_state_text(dir, text)
  match @local.read_state_file(dir, max_bytes=8) {
    Ok(_) => fail("an oversized state file must be rejected")
    Err(@local.TooLarge(_, max_bytes, actual)) => {
      assert_true(max_bytes == 8, msg="reported byte cap")
      assert_true(actual > 8L, msg="reported actual size")
    }
    Err(e) => fail("unexpected error: " + e.message())
  }
  // A negative cap is a caller bug, reported explicitly.
  match @local.read_state_file(dir, max_bytes=-1) {
    Ok(_) => fail("a negative byte budget must be rejected")
    Err(@local.InvalidContent(detail)) =>
      assert_true(detail.contains("budget"), msg="budget diagnostic: " + detail)
    Err(e) => fail("unexpected error: " + e.message())
  }
}

///|
async test "the state reader never fabricates a state file" {
  let dir = temp_dir("moonwiki-state-fabricate-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  @fs.mkdir(dir, recursive=true, allow_existing=true) catch {
    err => fail("cannot create workspace: " + err.to_string())
  }
  match @local.read_state_file(dir) {
    Ok(None) => ()
    Ok(Some(_)) => fail("the reader must never invent a state file")
    Err(e) => fail("unexpected error: " + e.message())
  }
  assert_false(
    @fs.exists(state_path_of(dir)),
    msg="the reader never creates .moonwiki/state.json",
  )
}
