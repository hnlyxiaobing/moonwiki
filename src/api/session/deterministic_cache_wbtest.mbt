// Whitebox L0 tests for api/session deterministic fact/compile cache record
// decoding, hooks and Session wiring (ADR-033 Phase 4).

///|
test "deterministic cache record roundtrips and rejects corruption" {
  let record = deterministic_cache_record_for_payload("key-1", "payload-1")
  match deterministic_cache_decode_record("key-1", record) {
    Hit(payload) =>
      assert_true(payload == "payload-1", msg="payload roundtrips")
    Invalid(reason) => fail("valid record rejected: " + reason)
  }
  // Wrong expected key is an identity mismatch.
  match deterministic_cache_decode_record("key-2", record) {
    Invalid(_) => ()
    Hit(_) => fail("wrong key must not hit")
  }
  // Tampered payload fails the integrity checksum.
  let tampered = record.replace_all(old="payload-1", new="payload-2")
  match deterministic_cache_decode_record("key-1", tampered) {
    Invalid(reason) => assert_true(reason.contains("checksum"), msg=reason)
    Hit(_) => fail("tampered payload must not hit")
  }
  // Unsupported schema version is rejected.
  let newer = record.replace_all(
    old="\"schema_version\":1",
    new="\"schema_version\":2",
  )
  match deterministic_cache_decode_record("key-1", newer) {
    Invalid(_) => ()
    Hit(_) => fail("unsupported schema version must not hit")
  }
  // Empty payload and malformed JSON are invalid.
  let empty = deterministic_cache_record_for_payload("key-1", "")
  match deterministic_cache_decode_record("key-1", empty) {
    Invalid(_) => ()
    Hit(_) => fail("empty payload must not hit")
  }
  match deterministic_cache_decode_record("key-1", "not-json") {
    Invalid(_) => ()
    Hit(_) => fail("malformed JSON must not hit")
  }
  let extra = record.replace_all(
    old="\"checksum\":",
    new="\"extra\":1,\"checksum\":",
  )
  match deterministic_cache_decode_record("key-1", extra) {
    Invalid(reason) => assert_true(reason.contains("unexpected"), msg=reason)
    Hit(_) => fail("unexpected fields must not hit")
  }
}

///|
test "deterministic cache hooks store, hit, conflict and warn on corruption" {
  let dir = mc_sync_tmpdir("moonwiki-session-det-cache-hooks-")
  let root = dir + "/det-cache"
  match @local.model_cache_prepare_root(root) {
    Ok(_) => ()
    Err(e) => fail("prepare root: " + e.message())
  }
  let hooks = deterministic_cache_hooks_for(root)
  match hooks.load("key-1") {
    @usecases.DeterministicCacheLookup::Miss => ()
    _ => fail("fresh cache must miss")
  }
  match hooks.save("key-1", "{\"ir\":true}") {
    @usecases.DeterministicCacheStore::Stored => ()
    _ => fail("first store must succeed")
  }
  match hooks.load("key-1") {
    @usecases.DeterministicCacheLookup::Hit(payload) =>
      assert_true(payload == "{\"ir\":true}", msg="hit payload")
    _ => fail("stored payload must hit")
  }
  match hooks.save("key-1", "{\"ir\":false}") {
    @usecases.DeterministicCacheStore::Conflict(reason) =>
      assert_true(reason.contains("put-if-absent"), msg=reason)
    _ => fail("second store must conflict")
  }
  match hooks.load("key-1") {
    @usecases.DeterministicCacheLookup::Hit(payload) =>
      assert_true(payload == "{\"ir\":true}", msg="conflict kept entry")
    _ => fail("existing entry must remain readable")
  }
  let locator = @local.content_digest("key-1")
  let path = root +
    "/entries/" +
    locator[:2].to_owned() +
    "/" +
    locator +
    ".json"
  mc_sync_overwrite(path, "not-json")
  match hooks.load("key-1") {
    @usecases.DeterministicCacheLookup::WarningMiss(warning) =>
      assert_true(warning.contains("corrupt"), msg=warning)
    _ => fail("corrupt entry must warn and miss")
  }
  mc_sync_remove_tree(dir)
}

///|
test "Session::with_deterministic_cache prepares a root and attaches hooks" {
  let dir = mc_sync_tmpdir("moonwiki-session-det-cache-wire-")
  let root = dir + "/det-cache"
  let git = match @spi.FakeGitAccess::default() {
    Ok(g) => g
    Err(e) => abort("fake git: " + e.message())
  }
  let session = Session::open(
    SessionConfig::make("model-x", "openai-compatible", "en"),
    git,
    make_offline_model(),
    make_offline_embedding(),
  )
  match session.with_deterministic_cache(Some(root)) {
    Ok(cached) =>
      match cached.deterministic_cache[0] {
        Some(_) => ()
        None => fail("deterministic cache hooks were not attached")
      }
    Err(e) => fail("with_deterministic_cache failed: " + e.message())
  }
  mc_sync_remove_tree(dir)
}
