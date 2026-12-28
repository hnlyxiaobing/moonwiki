///|
fn worker_test_caps() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 4096,
    max_output_tokens: 900,
    context_window: 8192,
    supports_tools: false,
    supports_structured_output: true,
  }
}

///|
fn worker_test_request() -> @spi.ModelRequest {
  let system = match
    @spi.Message::make(
      @spi.MessageRole::System,
      "system \"quoted\"\nline",
      None,
    ) {
    Ok(value) => value
    Err(_) => abort("system message")
  }
  let user = match
    @spi.Message::make(@spi.MessageRole::User, "user text", Some("user")) {
    Ok(value) => value
    Err(_) => abort("user message")
  }
  match
    @spi.ModelRequest::make(
      "run:page:1",
      "model-a",
      Some("rev-1"),
      Some("schema@1"),
      Some("en"),
      Some(0.0),
      Some(900),
      [system, user],
    ) {
    Ok(request) => request
    Err(_) => abort("model request")
  }
}

///|
fn worker_test_config(
  username : String?,
  password : String?,
) -> WorkerProviderConfig {
  WorkerProviderConfig::{
    kind: "openai-compatible",
    model: "model-a",
    base_url: "https://api.example.invalid/v1",
    proxy: Some("http://proxy.example.invalid:8080"),
    ca_bundle: Some("/trust/ca.pem"),
    timeout_ms: 45000,
    token_env: Some("MOONWIKI_TEST_TOKEN_ENV"),
    capabilities: worker_test_caps(),
    api_version: "2024-01-01",
    deployment: Some("deploy-a"),
    proxy_username: username,
    proxy_password: password,
    no_proxy: None,
    allow_insecure_http: false,
    reasoning_effort: None,
  }
}

///|
test "worker job roundtrip stays credential-free" {
  let config = worker_test_config(
    Some("proxy-user-secret"),
    Some("proxy-password-secret"),
  )
  let request = worker_test_request()
  let encoded = encode_worker_job(WORKER_AUTH, config, request)
  assert_true(
    !encoded.contains("proxy-user-secret"),
    msg="proxy username never enters the job payload",
  )
  assert_true(
    !encoded.contains("proxy-password-secret"),
    msg="proxy password never enters the job payload",
  )
  assert_true(
    !encoded.contains("proxy-user-secret:proxy-password-secret"),
    msg="embedded proxy userinfo never enters the job payload",
  )
  match decode_worker_job(encoded) {
    Ok(job) => {
      assert_eq(job.auth, WORKER_AUTH)
      assert_eq(job.config.kind, "openai-compatible")
      assert_eq(job.config.model, "model-a")
      assert_eq(job.config.base_url, "https://api.example.invalid/v1")
      assert_eq(job.config.proxy, Some("http://proxy.example.invalid:8080"))
      assert_eq(job.config.ca_bundle, Some("/trust/ca.pem"))
      assert_eq(job.config.timeout_ms, 45000)
      assert_eq(job.config.token_env, Some("MOONWIKI_TEST_TOKEN_ENV"))
      assert_eq(job.config.api_version, "2024-01-01")
      assert_eq(job.config.deployment, Some("deploy-a"))
      assert_eq(job.config.proxy_username, None)
      assert_eq(job.config.proxy_password, None)
      assert_eq(
        job.config.capabilities.max_output_tokens,
        worker_test_caps().max_output_tokens,
      )
      assert_true(
        job.config.capabilities.supports_structured_output,
        msg="capabilities roundtrip",
      )
      assert_eq(job.request.request_id(), "run:page:1")
      assert_eq(job.request.model(), "model-a")
      assert_eq(job.request.revision(), Some("rev-1"))
      assert_eq(job.request.schema(), Some("schema@1"))
      assert_eq(job.request.language(), Some("en"))
      assert_eq(job.request.temperature(), Some(0.0))
      assert_eq(job.request.max_output_tokens(), Some(900))
      assert_eq(job.request.messages().length(), 2)
      assert_eq(job.request.messages()[0].content(), "system \"quoted\"\nline")
      assert_eq(job.request.messages()[1].name(), Some("user"))
    }
    Err(e) => abort("decode worker job failed: " + e)
  }
}

///|
test "worker job decoder rejects malformed or wrong-protocol payloads" {
  match decode_worker_job("not json") {
    Err(_) => ()
    Ok(_) => abort("malformed json must be rejected")
  }
  match decode_worker_job("{\"protocol\":\"wrong\",\"auth\":\"x\"}") {
    Err(_) => ()
    Ok(_) => abort("wrong protocol must be rejected")
  }
  match decode_worker_job("{\"protocol\":\"moonwiki-worker@1\"}") {
    Err(_) => ()
    Ok(_) => abort("missing fields must be rejected")
  }
  match
    decode_worker_job(
      "{\"protocol\":\"moonwiki-worker@1\",\"auth\":\"x\",\"config\":{\"kind\":\"bogus\",\"model\":\"m\",\"base_url\":\"https://x.invalid\",\"timeout_ms\":1000,\"capabilities\":{\"max_input_tokens\":1,\"max_output_tokens\":1,\"context_window\":1,\"supports_tools\":false,\"supports_structured_output\":false}},\"request\":{}}",
    ) {
    Err(_) => ()
    Ok(_) => abort("invalid request shape must be rejected")
  }
}

///|
test "worker response roundtrip preserves usage and provider failure encoding" {
  let usage = match @spi.Usage::make(12, 34, 46) {
    Ok(value) => value
    Err(_) => abort("usage")
  }
  let response = @spi.ModelResponse::make(
    "hello \"json\"\nworld",
    @spi.FinishReason::Other("custom"),
    usage,
    true,
  )
  match decode_worker_response(encode_worker_response(Ok(response))) {
    Ok((Ok(decoded), None, None)) => {
      assert_eq(decoded.text(), response.text())
      assert_eq(
        decoded.finish_reason().to_string(),
        response.finish_reason().to_string(),
      )
      assert_eq(decoded.usage().input_tokens(), 12)
      assert_eq(decoded.usage().output_tokens(), 34)
      assert_eq(decoded.usage().total_tokens(), 46)
      assert_true(decoded.usage_estimated(), msg="usage_estimated roundtrip")
    }
    _ => abort("ok response must roundtrip")
  }
  match
    decode_worker_response(
      encode_worker_response(Ok(response), elapsed_ms=1234L),
    ) {
    Ok((Ok(_), None, Some(1234L))) => ()
    _ => abort("ok response must roundtrip elapsed_ms")
  }
  match
    decode_worker_response(
      encode_worker_response(Err(@spi.SpiError::Cancelled)),
    ) {
    Ok((Err(@spi.SpiError::Cancelled), None, None)) => ()
    _ => abort("cancelled error must roundtrip")
  }
  let encoded_failure = "retryable_rate_limit|429|7|slow down"
  match
    decode_worker_response(
      encode_worker_response(Err(@spi.SpiError::Provider(encoded_failure))),
    ) {
    Ok((Err(@spi.SpiError::Provider(message)), None, None)) =>
      assert_eq(message, encoded_failure)
    _ => abort("provider failure encoding must roundtrip unchanged")
  }
  match
    decode_worker_response(
      encode_worker_response(
        Err(@spi.SpiError::Provider(encoded_failure)),
        elapsed_ms=88L,
      ),
    ) {
    Ok((Err(@spi.SpiError::Provider(message)), None, Some(88L))) =>
      assert_eq(message, encoded_failure)
    _ => abort("error response must roundtrip measured elapsed_ms")
  }
  let neg_elapsed = encode_worker_response(Ok(response), elapsed_ms=-1L)
  assert_true(!neg_elapsed.contains("elapsed_ms"))
  match
    decode_worker_response(
      "{\"status\":\"error\",\"kind\":\"cancelled\",\"message\":\"cancelled\",\"elapsed_ms\":-3}",
    ) {
    Err(_) => ()
    Ok(_) => abort("negative inbound elapsed_ms must be rejected")
  }
  match decode_worker_response("{}") {
    Err(_) => ()
    Ok(_) => abort("missing status must be rejected")
  }
}

///|
test "worker settings split proxy userinfo away from the serialized config" {
  let network = NetworkSettings::make("https://api.example.invalid/v1")
    .with_proxy("http://alice:proxy-password-secret@proxy.example.invalid:8080")
    .with_timeout_ms(45000)
  let settings = ProviderSettings::make(
      ProviderKind::OpenAiCompatible,
      "model-a",
      network,
    )
    .with_token_env("MOONWIKI_TEST_TOKEN_ENV")
    .with_capabilities(worker_test_caps())
  let config = worker_config_of_settings(settings, worker_test_caps())
  assert_eq(config.proxy, Some("http://proxy.example.invalid:8080"))
  assert_eq(config.proxy_username, Some("alice"))
  assert_eq(config.proxy_password, Some("proxy-password-secret"))
  assert_eq(config.timeout_ms, 45000)
  let serialized = encode_worker_config(config).stringify()
  assert_true(
    !serialized.contains("proxy-password-secret"),
    msg="password must not be serialized",
  )
  assert_true(
    !serialized.contains("alice"),
    msg="proxy username must not be serialized",
  )
  assert_true(
    serialized.contains("https://api.example.invalid/v1"),
    msg="base url is carried without credentials",
  )
}

///|
test "worker config round-trips no_proxy and insecure HTTP opt-in and refuses plaintext tokens off-loopback" {
  let network = NetworkSettings::make("http://gateway.example.invalid/v1")
    .with_no_proxy("localhost, .corp.example")
    .with_timeout_ms(45000)
  let settings = ProviderSettings::make(
      ProviderKind::OpenAiCompatible,
      "model-a",
      network,
    )
    .with_token_env("MOONWIKI_TEST_WORKER_INSECURE_TOKEN")
    .with_capabilities(worker_test_caps())
  let config = worker_config_of_settings(settings, worker_test_caps())
  assert_eq(config.no_proxy, Some("localhost, .corp.example"))
  assert_true(!config.allow_insecure_http, msg="opt-in defaults off")
  let encoded = encode_worker_job(WORKER_AUTH, config, worker_test_request())
  match decode_worker_job(encoded) {
    Ok(job) => {
      assert_eq(job.config.no_proxy, Some("localhost, .corp.example"))
      assert_true(
        !job.config.allow_insecure_http,
        msg="default opt-in preserved",
      )
    }
    Err(e) => abort("decode worker job: " + e)
  }
  let token_env = "MOONWIKI_TEST_WORKER_INSECURE_TOKEN"
  @env.set_env_var(token_env, "worker-test-token")
  match build_worker_dispatcher(config) {
    Ok(_) => abort("plaintext non-loopback token must be refused")
    Err(message) => assert_true(message.contains("plaintext HTTP"), msg=message)
  }
  let opted = { ..config, allow_insecure_http: true, }
  match build_worker_dispatcher(opted) {
    Ok(_) => ()
    Err(message) => abort("explicit opt-in must be accepted: " + message)
  }
  @env.unset_env_var(token_env)
}
