// Whitebox L0 tests for ADR-043 reasoning effort resolution, cache identity
// separation and worker IPC additive reasoning fields. No network calls.

///|
fn rt_test_settings(kind : ProviderKind, model : String) -> ProviderSettings {
  ProviderSettings::make(
    kind,
    model,
    NetworkSettings::make("https://api.example.invalid/v1"),
  )
}

///|
fn rt_test_caps() -> @spi.ModelCapabilities {
  worker_test_caps()
}

///|
fn rt_test_usage(input : Int32, output : Int32) -> @spi.Usage {
  match @spi.Usage::make(input, output, input + output) {
    Ok(value) => value
    Err(e) => abort("usage fixture: " + e.message())
  }
}

///|
fn rt_test_response(output : Int32) -> @spi.ModelResponse {
  @spi.ModelResponse::make(
    "{\"ok\":true}",
    @spi.FinishReason::Stop,
    rt_test_usage(100, output),
    false,
  )
}

///|
test "glm-5.3-flash resolves calibrated low reasoning_effort and explicit override wins" {
  let base = rt_test_settings(OpenAiCompatible, "glm-5.3-flash")
  assert_eq(resolve_reasoning_effort(base), Some("low"))
  match ModelDispatcher::make(base) {
    Ok(dispatcher) => {
      assert_eq(dispatcher.reasoning_effort, Some("low"))
      assert_eq(dispatcher.cache_identity().reasoning_effort, Some("low"))
      assert_eq(dispatcher.worker_config.reasoning_effort, Some("low"))
      assert_eq(dispatcher.take_reasoning_tokens(), None)
      dispatcher.reasoning_slot[0] = Some(1234)
      assert_eq(dispatcher.take_reasoning_tokens(), Some(1234))
      assert_eq(dispatcher.take_reasoning_tokens(), None)
      dispatcher.reasoning_slot[0] = Some(99)
      dispatcher.clear_reasoning_tokens()
      assert_eq(dispatcher.take_reasoning_tokens(), None)
    }
    Err(e) => abort("expected glm dispatcher ok: " + e.message())
  }
  let explicit = base.with_reasoning_effort("minimal")
  assert_eq(resolve_reasoning_effort(explicit), Some("minimal"))
  match ModelDispatcher::make(explicit) {
    Ok(dispatcher) => {
      assert_eq(dispatcher.reasoning_effort, Some("minimal"))
      assert_eq(dispatcher.cache_identity().reasoning_effort, Some("minimal"))
      assert_eq(dispatcher.worker_config.reasoning_effort, Some("minimal"))
    }
    Err(e) => abort("expected override dispatcher ok: " + e.message())
  }
  let other_model = rt_test_settings(OpenAiCompatible, "deepseek-chat")
  assert_eq(resolve_reasoning_effort(other_model), None)
}

///|
test "non-OpenAI providers never receive reasoning_effort and explicit value is rejected" {
  for
    kind in [
      ProviderKind::Anthropic,
      ProviderKind::Ollama,
      ProviderKind::Gemini,
      ProviderKind::Azure,
    ] {
    let settings = rt_test_settings(kind, "glm-5.3-flash").with_reasoning_effort(
      "low",
    )
    assert_eq(resolve_reasoning_effort(settings), None)
    match ModelDispatcher::make(settings) {
      Err(InvalidInput(_)) => ()
      Err(e) => abort("expected InvalidInput, got " + e.message())
      Ok(_) =>
        abort("non-OpenAI provider must reject explicit reasoning_effort")
    }
    assert_eq(
      resolve_reasoning_effort(rt_test_settings(kind, "glm-5.3-flash")),
      None,
    )
  }
  for bad in ["disabled", "LOW", "", "auto"] {
    let settings = rt_test_settings(OpenAiCompatible, "glm-5.3-flash").with_reasoning_effort(
      bad,
    )
    match ModelDispatcher::make(settings) {
      Err(InvalidInput(_)) => ()
      Err(e) =>
        abort("expected InvalidInput for " + bad + ", got " + e.message())
      Ok(_) => abort("invalid reasoning_effort must be rejected: " + bad)
    }
  }
}

///|
test "model cache identity separates reasoning_effort and uses key version 2" {
  let request = mc_test_request(
    "run:req",
    "glm-5.3-flash",
    None,
    None,
    None,
    None,
    None,
    "hello",
  )
  let default_identity = match
    ModelCacheIdentity::make(
      "openai-compatible", "https://api.example.invalid/v1", "", "",
    ) {
    Ok(value) => value
    Err(e) => abort(e.message())
  }
  assert_eq(default_identity.reasoning_effort, None)
  let low_identity = match
    ModelCacheIdentity::make(
      "openai-compatible",
      "https://api.example.invalid/v1",
      "",
      "",
      reasoning_effort="low",
    ) {
    Ok(value) => value
    Err(e) => abort(e.message())
  }
  let high_identity = match
    ModelCacheIdentity::make(
      "openai-compatible",
      "https://api.example.invalid/v1",
      "",
      "",
      reasoning_effort="high",
    ) {
    Ok(value) => value
    Err(e) => abort(e.message())
  }
  let p_default = model_cache_identity_payload(default_identity, request)
  let p_low = model_cache_identity_payload(low_identity, request)
  let p_high = model_cache_identity_payload(high_identity, request)
  assert_true(
    p_default.contains("\"key_version\":\"moonwiki-model-cache-key@2\""),
  )
  assert_true(p_default.contains("\"reasoning_effort\":null"))
  assert_true(p_low.contains("\"reasoning_effort\":\"low\""))
  assert_true(p_default != p_low)
  assert_true(p_low != p_high)
  assert_true(p_default != p_high)
  match
    ModelCacheIdentity::make(
      "openai-compatible",
      "https://api.example.invalid/v1",
      "",
      "",
      reasoning_effort="disabled",
    ) {
    Err(InvalidInput(_)) => ()
    _ => abort("invalid cache identity reasoning_effort must fail")
  }
}

///|
test "worker config roundtrips reasoning_effort and validates closed set" {
  let caps = rt_test_caps()
  let explicit = rt_test_settings(OpenAiCompatible, "glm-5.3-flash").with_reasoning_effort(
    "medium",
  )
  let cfg = worker_config_of_settings(explicit, caps)
  assert_eq(cfg.reasoning_effort, Some("medium"))
  let encoded = encode_worker_config(cfg)
  let map = match encoded {
    Json::Object(m) => m
    _ => abort("worker config must encode to object")
  }
  assert_eq(map.get("reasoning_effort"), Some(Json::string("medium")))
  match decode_worker_config(map) {
    Ok(decoded) => assert_eq(decoded.reasoning_effort, Some("medium"))
    Err(e) => abort("expected config decode ok: " + e)
  }
  // Legacy payload without reasoning_effort decodes to None.
  let fresh_map = fn() {
    match encode_worker_config(cfg) {
      Json::Object(m) => m
      _ => abort("worker config must encode to object")
    }
  }
  let legacy_map = fresh_map()
  legacy_map.remove("reasoning_effort")
  match decode_worker_config(legacy_map) {
    Ok(decoded) => assert_eq(decoded.reasoning_effort, None)
    Err(e) => abort("legacy config without reasoning_effort must decode: " + e)
  }
  for bad in ["disabled", "LOW", ""] {
    let bad_map = fresh_map()
    bad_map["reasoning_effort"] = Json::string(bad)
    match decode_worker_config(bad_map) {
      Err(_) => ()
      Ok(_) => abort("worker config must reject reasoning_effort=" + bad)
    }
  }
  let no_effort_cfg = worker_config_of_settings(
    rt_test_settings(OpenAiCompatible, "deepseek-chat"),
    caps,
  )
  let no_effort_json = encode_worker_config(no_effort_cfg)
  match no_effort_json {
    Json::Object(m) => assert_true(!m.contains("reasoning_effort"))
    _ => abort("expected object")
  }
}

///|
test "worker response roundtrips reasoning_tokens and guards bounds and types" {
  let response = rt_test_response(4096)
  // Omitted by default: byte-identical legacy payload shape.
  let plain = encode_worker_response(Ok(response))
  assert_true(!plain.contains("reasoning_tokens"))
  match decode_worker_response(plain) {
    Ok((Ok(_), None, None)) => ()
    _ => abort("plain worker response must decode with None reasoning")
  }
  // Present and valid (direct labeled arg and optional forwarding).
  let with_rt = encode_worker_response(Ok(response), reasoning_tokens=3773)
  assert_true(with_rt.contains("\"reasoning_tokens\":3773"))
  match decode_worker_response(with_rt) {
    Ok((Ok(_), Some(3773), None)) => ()
    _ => abort("reasoning_tokens=3773 must roundtrip")
  }
  let reasoning_tokens : Int32? = Some(12)
  let forwarded_json = encode_worker_response(Ok(response), reasoning_tokens?)
  match decode_worker_response(forwarded_json) {
    Ok((Ok(_), Some(12), None)) => ()
    _ => abort("forwarded optional reasoning_tokens must roundtrip")
  }
  // Out-of-range values (> output_tokens or negative) never cross the wire on encode.
  let too_large = encode_worker_response(Ok(response), reasoning_tokens=4097)
  assert_true(!too_large.contains("reasoning_tokens"))
  let negative = encode_worker_response(Ok(response), reasoning_tokens=-1)
  assert_true(!negative.contains("reasoning_tokens"))
  // Forged inbound payloads: > output_tokens becomes None; negative and wrong type are rejected.
  let forged_bound = "{\"status\":\"ok\",\"text\":\"x\",\"finish_reason\":\"stop\",\"usage\":{\"input_tokens\":10,\"output_tokens\":20,\"total_tokens\":30},\"reasoning_tokens\":21}"
  match decode_worker_response(forged_bound) {
    Ok((Ok(_), None, None)) => ()
    _ => abort("forged out-of-bounds reasoning_tokens must decode to None")
  }
  let forged_neg = "{\"status\":\"ok\",\"text\":\"x\",\"finish_reason\":\"stop\",\"usage\":{\"input_tokens\":10,\"output_tokens\":20,\"total_tokens\":30},\"reasoning_tokens\":-5}"
  match decode_worker_response(forged_neg) {
    Err(_) => ()
    _ => abort("forged negative reasoning_tokens must be rejected")
  }
  let forged_type = "{\"status\":\"ok\",\"text\":\"x\",\"finish_reason\":\"stop\",\"usage\":{\"input_tokens\":10,\"output_tokens\":20,\"total_tokens\":30},\"reasoning_tokens\":\"high\"}"
  match decode_worker_response(forged_type) {
    Err(_) => ()
    Ok(_) => abort("non-integer reasoning_tokens must be rejected")
  }
  // Error responses never carry reasoning_tokens even if supplied.
  let err_json = encode_worker_response(
    Err(@spi.SpiError::Provider("retryable_rate_limit|429|0|rl")),
    reasoning_tokens=10,
  )
  assert_true(!err_json.contains("reasoning_tokens"))
  match decode_worker_response(err_json) {
    Ok((Err(@spi.SpiError::Provider(_)), None, None)) => ()
    _ => abort("error response must decode with None reasoning")
  }
}
