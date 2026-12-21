// Whitebox L0 tests for api/session model response cache identity, strict
// record decoding, hooks and Session wiring (architecture §7.3).

///|
fn mc_test_identity() -> ModelCacheIdentity {
  match
    ModelCacheIdentity::make(
      "openai-compatible", "https://api.example.com/v1", "", "",
    ) {
    Ok(identity) => identity
    Err(e) => abort("identity fixture: " + e.message())
  }
}

///|
fn mc_test_request(
  request_id : String,
  model : String,
  revision : String?,
  schema : String?,
  language : String?,
  temperature : Double?,
  max_output_tokens : Int32?,
  user_text : String,
) -> @spi.ModelRequest {
  let sys = match
    @spi.Message::make(@spi.MessageRole::System, "system prompt", None) {
    Ok(message) => message
    Err(e) => abort("system message fixture: " + e.message())
  }
  let usr = match @spi.Message::make(@spi.MessageRole::User, user_text, None) {
    Ok(message) => message
    Err(e) => abort("user message fixture: " + e.message())
  }
  match
    @spi.ModelRequest::make(
      request_id,
      model,
      revision,
      schema,
      language,
      temperature,
      max_output_tokens,
      [sys, usr],
    ) {
    Ok(request) => request
    Err(e) => abort("request fixture: " + e.message())
  }
}

///|
fn mc_test_usage(input : Int32, output : Int32, total : Int32) -> @spi.Usage {
  match @spi.Usage::make(input, output, total) {
    Ok(usage) => usage
    Err(e) => abort("usage fixture: " + e.message())
  }
}

///|
test "cache identity includes every model-visible input and provenance factor" {
  let identity = mc_test_identity()
  let base_request = mc_test_request(
    "run-1:page",
    "model-x",
    Some("rev-1"),
    Some("schema-v1"),
    Some("en"),
    Some(0.0),
    Some(1024),
    "evidence body",
  )
  let base = model_cache_identity_payload(identity, base_request)
  // request_id is transport-only (contains run id); it must not defeat reuse.
  let other_request_id = mc_test_request(
    "run-2:page",
    "model-x",
    Some("rev-1"),
    Some("schema-v1"),
    Some("en"),
    Some(0.0),
    Some(1024),
    "evidence body",
  )
  assert_true(
    base == model_cache_identity_payload(identity, other_request_id),
    msg="request_id must not change the cache identity",
  )
  let cases : Array[@spi.ModelRequest] = [
    mc_test_request(
      "run-1:page",
      "model-y",
      Some("rev-1"),
      Some("schema-v1"),
      Some("en"),
      Some(0.0),
      Some(1024),
      "evidence body",
    ),
    mc_test_request(
      "run-1:page",
      "model-x",
      Some("rev-2"),
      Some("schema-v1"),
      Some("en"),
      Some(0.0),
      Some(1024),
      "evidence body",
    ),
    mc_test_request(
      "run-1:page",
      "model-x",
      Some("rev-1"),
      Some("schema-v2"),
      Some("en"),
      Some(0.0),
      Some(1024),
      "evidence body",
    ),
    mc_test_request(
      "run-1:page",
      "model-x",
      Some("rev-1"),
      Some("schema-v1"),
      Some("zh"),
      Some(0.0),
      Some(1024),
      "evidence body",
    ),
    mc_test_request(
      "run-1:page",
      "model-x",
      Some("rev-1"),
      Some("schema-v1"),
      Some("en"),
      Some(0.7),
      Some(1024),
      "evidence body",
    ),
    mc_test_request(
      "run-1:page",
      "model-x",
      Some("rev-1"),
      Some("schema-v1"),
      Some("en"),
      Some(0.0),
      Some(2048),
      "evidence body",
    ),
    mc_test_request(
      "run-1:page",
      "model-x",
      Some("rev-1"),
      Some("schema-v1"),
      Some("en"),
      Some(0.0),
      Some(1024),
      "evidence body changed",
    ),
  ]
  for request in cases {
    assert_true(
      base != model_cache_identity_payload(identity, request),
      msg="every model-visible request parameter must change the cache identity",
    )
  }
  let identities : Array[ModelCacheIdentity] = [
    match
      ModelCacheIdentity::make(
        "anthropic", "https://api.example.com/v1", "", "",
      ) {
      Ok(v) => v
      Err(e) => abort(e.message())
    },
    match
      ModelCacheIdentity::make(
        "openai-compatible", "https://other.example.com/v1", "", "",
      ) {
      Ok(v) => v
      Err(e) => abort(e.message())
    },
    match
      ModelCacheIdentity::make(
        "openai-compatible", "https://api.example.com/v1", "2024-02-01", "",
      ) {
      Ok(v) => v
      Err(e) => abort(e.message())
    },
    match
      ModelCacheIdentity::make(
        "openai-compatible", "https://api.example.com/v1", "", "deploy-a",
      ) {
      Ok(v) => v
      Err(e) => abort(e.message())
    },
  ]
  for other_identity in identities {
    assert_true(
      base != model_cache_identity_payload(other_identity, base_request),
      msg="provider/endpoint/provider-params must change the cache identity",
    )
  }
  assert_true(
    base.contains(model_cache_redaction_policy_version),
    msg="redaction policy version is part of the identity",
  )
  assert_true(
    base.contains(@document.OutputFormat::PageJson.protocol_version()),
    msg="generation protocol version is part of the identity",
  )
}

///|
test "cache record round-trips under the full key and rejects tampering/version/key mismatch" {
  let identity = mc_test_identity()
  let request = mc_test_request(
    "run-1:page",
    "model-x",
    None,
    Some("schema-v1"),
    Some("en"),
    Some(0.0),
    Some(1024),
    "evidence body",
  )
  let key = model_cache_identity_payload(identity, request)
  let response = @spi.ModelResponse::make(
    "{\"text\":\"中文\\nline\"}",
    @spi.FinishReason::Stop,
    mc_test_usage(120, 80, 200),
    true,
  )
  let record = model_cache_record_for_response(key, response)
  match model_cache_decode_record(key, record) {
    Hit(decoded) => {
      assert_true(decoded.text() == response.text(), msg="text preserved")
      assert_true(
        decoded.finish_reason() == response.finish_reason(),
        msg="finish reason preserved",
      )
      assert_true(decoded.usage().input_tokens() == 0, msg="input usage zeroed")
      assert_true(
        decoded.usage().output_tokens() == 0,
        msg="output usage zeroed",
      )
      assert_true(decoded.usage().total_tokens() == 0, msg="total usage zeroed")
      assert_true(!decoded.usage_estimated(), msg="cached hit is not estimated")
    }
    Invalid(reason) => fail("valid record rejected: " + reason)
  }
  // Another finish-reason variant round-trips too.
  let other_response = @spi.ModelResponse::make(
    "body",
    @spi.FinishReason::Other("custom"),
    mc_test_usage(1, 1, 2),
    false,
  )
  let other_record = model_cache_record_for_response(key, other_response)
  match model_cache_decode_record(key, other_record) {
    Hit(decoded) =>
      assert_true(
        decoded.finish_reason() == @spi.FinishReason::Other("custom"),
        msg="other finish reason preserved",
      )
    Invalid(reason) => fail("other finish reason rejected: " + reason)
  }
  // Wrong identity key.
  match model_cache_decode_record(key + "x", record) {
    Invalid(_) => ()
    _ => fail("record with another identity key must be invalid")
  }
  // Unsupported schema version.
  let version_tampered = record.replace_all(
    old="\"schema_version\":1",
    new="\"schema_version\":2",
  )
  assert_true(
    version_tampered != record,
    msg="version tamper changed the record",
  )
  match model_cache_decode_record(key, version_tampered) {
    Invalid(_) => ()
    _ => fail("unsupported schema version must be invalid")
  }
  // Content tamper breaks the integrity checksum.
  let content_tampered = record.replace_all(old="中文", new="英文")
  assert_true(
    content_tampered != record,
    msg="content tamper changed the record",
  )
  match model_cache_decode_record(key, content_tampered) {
    Invalid(_) => ()
    _ => fail("tampered content must be invalid")
  }
  // Trailing garbage is not valid JSON.
  match model_cache_decode_record(key, record + "x") {
    Invalid(_) => ()
    _ => fail("trailing garbage must be invalid")
  }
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
fn mc_sync_overwrite(path : String, text : String) -> Unit {
  @async.run_async_main(async fn() {
    let _ = @fs.write_text(
      path,
      text,
      create_mode=@fs.CreateOrTruncate,
      permission=0o600,
    ) catch {
      e => fail("overwrite cache entry: " + e.to_string())
    }
  })
}

///|
test "cache hooks miss/store/hit zero-cost/conflict/corrupt-fallback end to end" {
  let dir = mc_sync_tmpdir("moonwiki-session-cache-hooks-")
  let root = dir + "/cache"
  match @local.model_cache_prepare_root(root) {
    Ok(_) => ()
    Err(e) => fail("prepare root: " + e.message())
  }
  let identity = mc_test_identity()
  let request = mc_test_request(
    "run-1:page",
    "model-x",
    None,
    Some("schema-v1"),
    Some("en"),
    Some(0.0),
    Some(1024),
    "evidence body",
  )
  let hooks = model_cache_hooks_for(identity, root)
  match hooks.load(request) {
    @usecases.ModelCacheLookup::Miss => ()
    _ => fail("fresh cache must miss")
  }
  let response = @spi.ModelResponse::make(
    "first response",
    @spi.FinishReason::Stop,
    mc_test_usage(10, 5, 15),
    false,
  )
  match hooks.save(request, response) {
    @usecases.ModelCacheStore::Stored => ()
    _ => fail("first store must succeed")
  }
  match hooks.load(request) {
    @usecases.ModelCacheLookup::Hit(decoded) => {
      assert_true(decoded.text() == "first response", msg="hit text")
      assert_true(decoded.usage().total_tokens() == 0, msg="hit is zero usage")
    }
    _ => fail("stored response must hit")
  }
  // A second store must conflict and keep the first entry.
  let second = @spi.ModelResponse::make(
    "second response",
    @spi.FinishReason::Stop,
    mc_test_usage(20, 10, 30),
    false,
  )
  match hooks.save(request, second) {
    @usecases.ModelCacheStore::Conflict(reason) =>
      assert_true(reason.contains("put-if-absent"), msg=reason)
    _ => fail("second store must report a conflict")
  }
  match hooks.load(request) {
    @usecases.ModelCacheLookup::Hit(decoded) =>
      assert_true(
        decoded.text() == "first response",
        msg="conflict kept existing entry",
      )
    _ => fail("existing entry must remain readable after conflict")
  }
  // Corrupt the entry; a load must warn and fall back to a miss, not fail.
  let key = model_cache_identity_payload(identity, request)
  let locator = @local.content_digest(key)
  let path = root +
    "/entries/" +
    locator[:2].to_owned() +
    "/" +
    locator +
    ".json"
  mc_sync_overwrite(path, "not-json")
  match hooks.load(request) {
    @usecases.ModelCacheLookup::WarningMiss(warning) =>
      assert_true(warning.contains("corrupt"), msg=warning)
    _ => fail("corrupt entry must warn and miss")
  }
  mc_sync_remove_tree(dir)
}

///|
test "Session::with_model_cache prepares a root and attaches hooks" {
  let dir = mc_sync_tmpdir("moonwiki-session-cache-wire-")
  let root = dir + "/cache"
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
  match session.with_model_cache(mc_test_identity(), Some(root)) {
    Ok(cached) =>
      match cached.model_cache[0] {
        Some(_) => ()
        None => fail("cache hooks were not attached")
      }
    Err(e) => fail("with_model_cache failed: " + e.message())
  }
  mc_sync_remove_tree(dir)
}
