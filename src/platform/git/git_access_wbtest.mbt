///|
async test "unborn local git HEAD maps to InvalidSource with actionable guidance" {
  let repo = @fs.tmpdir(prefix="moonwiki-unborn-head-")
  defer @fs.remove(repo, recursive=true, allow_missing=true)
  @fs.write_text(repo + "/.git", "gitdir: nowhere\n") catch {
    err => fail("cannot write .git marker: " + err.to_string())
  }
  let runner = GitRunner::make(fn(_command) {
    Ok(
      GitCommandOutput::from_text(128, "", "fatal: Needed a single revision\n"),
    )
  })
  let access = GitCliAccess::make(runner)
  let source = match @spi.Source::make_local(repo, "") {
    Ok(value) => value
    Err(e) => fail("source fixture: " + e.message())
  }
  let policy = match @spi.InventoryPolicy::make([], [], 100, 1000000) {
    Ok(value) => value
    Err(e) => fail("policy fixture: " + e.message())
  }
  match access.prepare(source, policy, @spi.FakeCancellationToken::make()) {
    Ok(_) => fail("unborn HEAD must not publish a snapshot")
    Err(e) => {
      assert_true(
        e is @spi.InvalidSource(_),
        msg="source error, not provider: " + e.message(),
      )
      assert_true(e.message().contains("no commits yet"), msg=e.message())
    }
  }
}

///|
async test "unique temp directories are atomic and lock handles can be reacquired" {
  let root = @fs.tmpdir(prefix="moonwiki-fs-sync-")
  defer @fs.remove(root, recursive=true, allow_missing=true)
  let first = match fs_make_unique_dir(root, "run") {
    Ok(path) => path
    Err(e) => fail("first unique dir: " + e.message())
  }
  let second = match fs_make_unique_dir(root, "run") {
    Ok(path) => path
    Err(e) => fail("second unique dir: " + e.message())
  }
  assert_true(first != second, msg="allocations must be distinct")
  assert_true(fs_exists(first) && fs_exists(second), msg="allocated dirs exist")
  assert_true(first.has_prefix(root + "/run-"), msg=first)
  fs_remove_tree(first)
  fs_remove_tree(second)
  let again = match fs_make_unique_dir(root, "run") {
    Ok(path) => path
    Err(e) => fail("reused unique dir: " + e.message())
  }
  assert_true(again == first, msg="freed slot name is reusable: " + again)
  fs_remove_tree(again)
  let lock_path = root + "/cache.lock"
  let lock = match fs_lock_acquire(lock_path) {
    Ok(value) => value
    Err(e) => fail("lock acquire: " + e.message())
  }
  assert_true(fs_exists(lock_path), msg="lock file created")
  fs_lock_release(lock)
  let second_lock = match fs_lock_acquire(lock_path) {
    Ok(value) => value
    Err(e) => fail("lock reacquire after release: " + e.message())
  }
  fs_lock_release(second_lock)
  fs_remove_tree(root)
}
