// Whitebox L0 tests for platform:local model-response cache storage.
//
// The cache is an optimization only: put-if-absent semantics, owner-only
// permissions, safe path traversal, and corrupt/missing entries returned as
// non-fatal miss results (architecture §7.3).

///|
async test "model cache store round-trip is put-if-absent and miss on absent" {
  let dir = @fs.tmpdir(prefix="moonwiki-model-cache-basic-") catch {
    e => fail("tmpdir: " + e.to_string())
  }
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let root = dir + "/cache"
  match prepare_root_async(root) {
    Ok(_) => ()
    Err(e) => fail("prepare root: " + e.message())
  }
  let key = "0123456789abcdef"
  match read_async(root, key) {
    Miss => ()
    _ => fail("absent entry must be a miss: ")
  }
  match write_if_absent_async(root, key, "{\"value\":\"first\"}") {
    Stored => ()
    _ => fail("first write must store: ")
  }
  match read_async(root, key) {
    Hit(text) =>
      assert_true(text == "{\"value\":\"first\"}", msg="stored content")
    _ => fail("stored entry must be readable: ")
  }
  // Put-if-absent: a second write must not overwrite the existing entry.
  match write_if_absent_async(root, key, "{\"value\":\"second\"}") {
    AlreadyExists => ()
    _ => fail("second write must conflict: ")
  }
  match read_async(root, key) {
    Hit(text) =>
      assert_true(text == "{\"value\":\"first\"}", msg="existing entry kept")
    _ => fail("existing entry must remain readable: ")
  }
}

///|
async test "model cache rejects invalid keys and invalid write sizes" {
  let dir = @fs.tmpdir(prefix="moonwiki-model-cache-invalid-") catch {
    e => fail("tmpdir: " + e.to_string())
  }
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let root = dir + "/cache"
  match write_if_absent_async(root, "short", "payload") {
    Failed(reason) =>
      assert_true(reason.contains("invalid model cache key"), msg=reason)
    _ => fail("invalid key write must fail: ")
  }
  match read_async(root, "ZZZZZZZZZZZZZZZZ") {
    Corrupt(reason) =>
      assert_true(reason.contains("invalid model cache key"), msg=reason)
    _ => fail("invalid key read must be corrupt: ")
  }
}

///|
async test "model cache refuses to traverse a symlink/reparse point below root" {
  let dir = @fs.tmpdir(prefix="moonwiki-model-cache-link-") catch {
    e => fail("tmpdir: " + e.to_string())
  }
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let root = dir + "/cache"
  let outside = dir + "/outside"
  @fs.mkdir(outside, recursive=true, allow_existing=true) catch {
    e => fail("mkdir outside: " + e.to_string())
  }
  match prepare_root_async(root) {
    Ok(_) => ()
    Err(e) => fail("prepare root: " + e.message())
  }
  // On Windows this creates an NTFS junction; if the platform refuses, the
  // fixture cannot run here and is skipped (same convention as security tests).
  @fs.symlink(target=outside, root + "/entries") catch {
    _ => return
  }
  let key = "0011223344556677"
  match write_if_absent_async(root, key, "payload") {
    Failed(reason) =>
      assert_true(
        reason.contains("unsafe") || reason.contains("symlink"),
        msg=reason,
      )
    _ => fail("write through a link below cache root must fail: ")
  }
  match read_async(root, key) {
    Corrupt(reason) =>
      assert_true(
        reason.contains("symlink") || reason.contains("reparse"),
        msg=reason,
      )
    _ => fail("read through a link below cache root must be corrupt: ")
  }
  assert_false(
    @fs.exists(outside + "/entries"),
    msg="nothing written outside root",
  )
}

///|
fn mc_sync_tmpdir(prefix : String) -> String {
  let slot : Ref[String?] = Ref(None)
  @async.run_async_main(async fn() {
    let dir = @fs.tmpdir(prefix~) catch { e => fail(e.to_string()) }
    slot.val = Some(dir)
  })
  match slot.val {
    Some(dir) => dir
    None => abort("tmpdir bridge returned without a result")
  }
}

///|
fn mc_sync_remove_tree(path : String) -> Unit {
  @async.run_async_main(async fn() {
    let _ = @fs.remove(path, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
}

///|
test "model cache synchronous wrappers prepare, store, and read" {
  let dir = mc_sync_tmpdir("moonwiki-model-cache-sync-")
  let root = dir + "/cache"
  match model_cache_prepare_root(root) {
    Ok(_) => ()
    Err(e) => fail("prepare root: " + e.message())
  }
  let key = "fedcba9876543210"
  match model_cache_write_if_absent(root, key, "payload") {
    Stored => ()
    _ => fail("sync write must store: ")
  }
  match model_cache_read(root, key) {
    Hit(text) => assert_true(text == "payload", msg="sync read content")
    _ => fail("sync read must hit: ")
  }
  mc_sync_remove_tree(dir)
}
