// Blackbox L0 tests for platform:local workspace locking.

///|
async fn acquire_or_fail(path : String) -> @local.WorkspaceLock {
  match @local.WorkspaceLock::acquire(path) {
    Ok(lock) => lock
    Err(e) => fail("cannot acquire lock: " + e.message())
  }
}

///|
async test "workspace lock is held after acquire and dropped on release" {
  let dir = temp_dir("moonwiki-lock-basic-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/workspace.lock"
  let lock = acquire_or_fail(path)
  assert_true(lock.is_held())
  lock.release()
  assert_false(lock.is_held())
}

///|
async test "workspace lock rejects a second live acquisition" {
  let dir = temp_dir("moonwiki-lock-busy-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/workspace.lock"
  let first = acquire_or_fail(path)
  defer first.release()
  match @local.WorkspaceLock::acquire(path) {
    Ok(_) => fail("second acquisition must be busy")
    Err(e) => assert_true(e is @local.Busy(_), msg=e.message())
  }
}

///|
async test "workspace lock release is idempotent" {
  let dir = temp_dir("moonwiki-lock-idempotent-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/workspace.lock"
  let lock = acquire_or_fail(path)
  lock.release()
  lock.release()
  assert_false(lock.is_held())
  let again = acquire_or_fail(path)
  assert_true(again.is_held())
  again.release()
}

///|
async test "workspace lock mutual exclusion comes from the OS handle" {
  // Two independent opens of the same lock file: with no in-process registry,
  // this only passes when the OS advisory lock itself rejects the second
  // handle. Cross-process exclusion uses the same OS primitive but is tracked
  // as unverified at L0 (report.md §5).
  let dir = temp_dir("moonwiki-lock-handles-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/workspace.lock"
  let lock = acquire_or_fail(path)
  defer lock.release()
  match @local.WorkspaceLock::acquire(path) {
    Ok(_) => fail("second OS handle must be busy")
    Err(e) => assert_true(e is @local.Busy(_), msg=e.message())
  }
}

///|
async test "workspace lock path and busy message are observable" {
  let dir = temp_dir("moonwiki-lock-path-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/workspace.lock"
  let lock = acquire_or_fail(path)
  inspect(lock.path(), content=path)
  match @local.WorkspaceLock::acquire(path) {
    Ok(_) => fail("second acquisition must be busy")
    Err(e) => {
      assert_true(e is @local.Busy(_), msg=e.message())
      assert_true(e.message().contains("already locked"), msg=e.message())
    }
  }
  lock.release()
}

///|
async test "workspace lock allows different workspaces concurrently" {
  let dir = temp_dir("moonwiki-lock-different-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let one = acquire_or_fail(dir + "/one.lock")
  let two = acquire_or_fail(dir + "/two.lock")
  assert_true(one.is_held())
  assert_true(two.is_held())
  one.release()
  two.release()
}

///|
async test "workspace lock reports a missing parent directory" {
  let dir = temp_dir("moonwiki-lock-missing-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  match @local.WorkspaceLock::acquire(dir + "/absent/workspace.lock") {
    Ok(_) => fail("missing parent directory must fail")
    Err(e) => assert_true(e is @local.Io(_), msg=e.message())
  }
}
