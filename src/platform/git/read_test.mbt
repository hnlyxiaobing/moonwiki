///|
fn read_handle(
  steps : Array[ScriptStep],
) -> (@git.GitCliAccess, @spi.SnapshotHandle) {
  let (access, _) = scripted_access(steps)
  let handle = prepare_ok(access, local_source("repo", ""), allow_all())
  (access, handle)
}

///|
test "read returns the full blob within the byte limit" {
  let steps = prepare_steps("commit-1")
  steps.push(step("cat-file blob h-a", "0123456789"))
  let (access, handle) = read_handle(steps)
  let out = match access.read(handle, "src/a.mbt", 100) {
    Ok(o) => o
    Err(e) => abort("read: " + e.message())
  }
  assert_true(out.byte_length() == 10, msg="ten bytes")
  assert_true(!out.truncated(), msg="not truncated")
  assert_true(out.content()[0] == b'0', msg="first byte")
  assert_true(out.content()[9] == b'9', msg="last byte")
}

///|
test "read truncates at the byte limit and marks it" {
  let steps = prepare_steps("commit-1")
  steps.push(step("cat-file blob h-a", "0123456789"))
  let (access, handle) = read_handle(steps)
  let out = match access.read(handle, "src/a.mbt", 4) {
    Ok(o) => o
    Err(e) => abort("read: " + e.message())
  }
  assert_true(out.byte_length() == 4, msg="four bytes")
  assert_true(out.truncated(), msg="truncated")
  assert_true(out.content()[3] == b'3', msg="fourth byte")
}

///|
test "read with a zero limit returns empty content and truncation" {
  let steps = prepare_steps("commit-1")
  steps.push(step("cat-file blob h-a", "0123456789"))
  let (access, handle) = read_handle(steps)
  let out = match access.read(handle, "src/a.mbt", 0) {
    Ok(o) => o
    Err(e) => abort("read: " + e.message())
  }
  assert_true(out.byte_length() == 0, msg="empty")
  assert_true(out.truncated(), msg="non-empty blob is truncated")
}

///|
test "read rejects a negative byte limit before running git" {
  let (access, calls) = scripted_access(prepare_steps("commit-1"))
  let handle = prepare_ok(access, local_source("repo", ""), allow_all())
  match access.read(handle, "src/a.mbt", -1) {
    Ok(_) => assert_true(false, msg="negative limit must fail")
    Err(e) => assert_true(e.message().contains("byte_limit"), msg=e.message())
  }
  assert_true(calls.length() == 2, msg="no cat-file invocation")
}

///|
test "read rejects absolute paths" {
  let (access, handle) = read_handle(prepare_steps("commit-1"))
  match access.read(handle, "/etc/passwd", 10) {
    Ok(_) => assert_true(false, msg="absolute path must be rejected")
    Err(e) => assert_true(e.message().contains("relative"), msg=e.message())
  }
}

///|
test "read rejects dot-dot segments" {
  let (access, handle) = read_handle(prepare_steps("commit-1"))
  match access.read(handle, "src/../../etc/passwd", 10) {
    Ok(_) => assert_true(false, msg="dot-dot must be rejected")
    Err(e) => assert_true(e.message().contains("'..'"), msg=e.message())
  }
}

///|
test "read rejects backslash separators" {
  let (access, handle) = read_handle(prepare_steps("commit-1"))
  match access.read(handle, "src\\a.mbt", 10) {
    Ok(_) => assert_true(false, msg="backslash must be rejected")
    Err(e) => assert_true(e.message().contains("backslash"), msg=e.message())
  }
}

///|
test "read reports unknown paths as not found" {
  let (access, handle) = read_handle(prepare_steps("commit-1"))
  match access.read(handle, "nope.txt", 10) {
    Ok(_) => assert_true(false, msg="unknown path must fail")
    Err(e) =>
      assert_true(e.message().contains("path not found"), msg=e.message())
  }
}

///|
test "read refuses ineligible paths such as symlinks" {
  let steps = prepare_steps("commit-1")
  let (access, handle) = read_handle(steps)
  match access.read(handle, "link.txt", 10) {
    Ok(_) => assert_true(false, msg="symlink must not be readable")
    Err(e) =>
      assert_true(e.message().contains("path not found"), msg=e.message())
  }
}

///|
test "cat-file failure maps to a redacted source error" {
  let steps = prepare_steps("commit-1")
  steps.push(
    fail_step(
      "cat-file blob h-a", "fatal: https://user:pw@example.com/x missing\n", 128,
    ),
  )
  let (access, handle) = read_handle(steps)
  match access.read(handle, "src/a.mbt", 10) {
    Ok(_) => assert_true(false, msg="cat-file failure must fail")
    Err(e) => {
      assert_true(
        e is @spi.InvalidSource(_),
        msg="source error variant: " + e.message(),
      )
      assert_true(e.message().contains("cat-file failed"), msg=e.message())
      assert_true(!e.message().contains("pw@"), msg=e.message())
      assert_true(
        e.message().contains("https://***@example.com/x"),
        msg=e.message(),
      )
    }
  }
}

///|
test "read rejects a capture-truncated blob instead of returning partial data" {
  let steps = prepare_steps("commit-1")
  steps.push(truncated_step("cat-file blob h-a", "0123456789"))
  let (access, handle) = read_handle(steps)
  match access.read(handle, "src/a.mbt", @git.CAPTURE_LIMIT) {
    Ok(_) => assert_true(false, msg="capture truncation must be explicit")
    Err(e) =>
      assert_true(e.message().contains("capture limit"), msg=e.message())
  }
}
