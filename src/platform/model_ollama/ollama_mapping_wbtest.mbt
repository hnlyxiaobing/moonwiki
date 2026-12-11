// L0 offline tests for the Ollama adapter's request/response wire mapping and
// endpoint normalisation. No socket is opened: the scripted transport in
// `test_support_wbtest.mbt` is the only exchange implementation.

// ---------------------------------------------------------------------------
// Endpoint normalisation
// ---------------------------------------------------------------------------

///|
test "chat endpoint trims trailing slashes and appends /api/chat" {
  let cases : Array[(String, String)] = [
    ("http://127.0.0.1:11434", "http://127.0.0.1:11434/api/chat"),
    ("http://127.0.0.1:11434/", "http://127.0.0.1:11434/api/chat"),
    ("http://127.0.0.1:11434///", "http://127.0.0.1:11434/api/chat"),
    ("http://127.0.0.1:11434/ollama", "http://127.0.0.1:11434/ollama/api/chat"),
    ("http://127.0.0.1:11434/ollama/", "http://127.0.0.1:11434/ollama/api/chat"),
    (
      "https://gateway.internal/prefix/ollama/", "https://gateway.internal/prefix/ollama/api/chat",
    ),
  ]
  for entry in cases {
    let (base_url, expected) = entry
    let fake = FakeTransport::responding(ok_response(chat_body("ok")))
    let provider = provider_with(test_config(base_url), fake)
    assert_eq(provider.chat_url, expected)
    match complete(provider, hello_request()) {
      Ok(_) => ()
      Err(error) => abort("unexpected failure: " + error.message())
    }
    assert_eq(fake.requests[0].url(), expected)
    // The request origin always matches the configured base URL origin.
    assert_eq(fake.configs[0].base_url(), base_url)
  }
}

///|
test "provider construction rejects an empty bearer token" {
  let config = test_config("http://127.0.0.1:11434").with_auth(
    OllamaAuth::Bearer(""),
  )
  match OllamaProvider::new(config) {
    Ok(_) => abort("expected an invalid-argument failure")
    Err(@spi.SpiError::InvalidArgument(message)) => {
      assert_true(message.contains("bearer"), msg="names the bearer token")
      assert_true(!message.contains("Authorization"), msg="no header echo")
    }
    Err(other) => abort("unexpected error: " + other.message())
  }
}

///|
test "provider construction rejects an empty default model" {
  let config = test_config("http://127.0.0.1:11434").with_default_model("")
  match OllamaProvider::new(config) {
    Ok(_) => abort("expected an invalid-argument failure")
    Err(@spi.SpiError::InvalidArgument(message)) =>
      assert_true(message.contains("default model"), msg="names the field")
    Err(other) => abort("unexpected error: " + other.message())
  }
}

///|
test "provider construction rejects a bearer token with a control character" {
  let config = test_config("http://127.0.0.1:11434").with_auth(
    OllamaAuth::Bearer("bad\ntoken"),
  )
  match OllamaProvider::new(config) {
    Ok(_) => abort("expected a fatal-config provider failure")
    Err(@spi.SpiError::Provider(message)) => {
      assert_true(
        message.has_prefix("fatal_config|0|0|"),
        msg="control-character credentials are a configuration failure",
      )
      assert_true(!message.contains("bad"), msg="token value is not echoed")
      assert_true(!message.contains("token"), msg="token value is not echoed")
    }
    Err(other) => abort("unexpected error: " + other.message())
  }
}

// ---------------------------------------------------------------------------
// Request body mapping
// ---------------------------------------------------------------------------

///|
test "request body maps model, messages, stream, options and format" {
  let fake = FakeTransport::responding(ok_response(chat_body("ok")))
  let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
  let request = test_request(
    "llama3.2",
    [
      message(@spi.MessageRole::System, "be terse"),
      message(@spi.MessageRole::User, "why is the sky blue?"),
    ],
    schema="{\"type\":\"object\"}",
    temperature=0.2,
    max_output_tokens=256,
    revision="2026-01",
    language="zh",
  )
  match complete(provider, request) {
    Ok(_) => ()
    Err(error) => abort("unexpected failure: " + error.message())
  }
  let body = parsed_request_body(fake.requests[0])
  assert_eq(json_string_field(body, "model"), "llama3.2")
  assert_true(json_bool_field(body, "stream") == false, msg="stream=false")
  assert_eq(json_string_field(body, "format"), "json")
  let options = json_object_field(body, "options")
  assert_true(
    json_number_field(options, "temperature") == 0.2,
    msg="temperature maps to options.temperature",
  )
  assert_eq(
    json_number_field(options, "num_predict"),
    256.0,
    msg="max_output_tokens maps to options.num_predict",
  )
  let messages = json_array_field(body, "messages")
  assert_true(messages.length() == 2, msg="two messages on the wire")
  let first = match messages[0] {
    @json.Json::Object(object) => object
    _ => abort("message entry must be an object")
  }
  assert_eq(json_string_field(first, "role"), "system")
  assert_eq(json_string_field(first, "content"), "be terse")
}

///|
test "request message entries carry exactly role and content" {
  let fake = FakeTransport::responding(ok_response(chat_body("ok")))
  let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
  let request = test_request("llama3.2", [
    message(@spi.MessageRole::System, "be terse"),
    message(@spi.MessageRole::User, "why is the sky blue?"),
  ])
  let _ = complete_or_abort(provider, request)
  let body = parsed_request_body(fake.requests[0])
  let messages = json_array_field(body, "messages")
  let first = match messages[0] {
    @json.Json::Object(object) => object
    _ => abort("message entry must be an object")
  }
  let second = match messages[1] {
    @json.Json::Object(object) => object
    _ => abort("message entry must be an object")
  }
  assert_eq(json_string_field(first, "role"), "system")
  assert_eq(json_string_field(first, "content"), "be terse")
  assert_eq(json_string_field(second, "role"), "user")
  assert_eq(json_string_field(second, "content"), "why is the sky blue?")
  assert_true(!json_field_present(first, "name"), msg="no name field")
}

///|
test "request body omits optional fields when the request does not set them" {
  let fake = FakeTransport::responding(ok_response(chat_body("ok")))
  let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
  let _ = complete_or_abort(provider, hello_request())
  let body = parsed_request_body(fake.requests[0])
  let options = json_object_field(body, "options")
  assert_true(options.length() == 0, msg="empty options object is still valid")
  assert_true(
    !json_field_present(body, "format"),
    msg="no format without schema",
  )
  // revision/language/request_id must never appear on the wire.
  assert_true(
    !json_field_present(body, "revision"),
    msg="revision stays off wire",
  )
  assert_true(
    !json_field_present(body, "language"),
    msg="language stays off wire",
  )
  assert_true(
    !json_field_present(body, "request_id"),
    msg="request_id stays off wire",
  )
}

///|
test "request body keeps multi-byte and escaped message content intact" {
  let content = "line1\nline2 \"quoted\" \\ backslash and 中文"
  let fake = FakeTransport::responding(ok_response(chat_body("ok")))
  let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
  let _ = complete_or_abort(
    provider,
    test_request("llama3.2", [message(@spi.MessageRole::User, content)]),
  )
  let body = parsed_request_body(fake.requests[0])
  let messages = json_array_field(body, "messages")
  let entry = match messages[0] {
    @json.Json::Object(object) => object
    _ => abort("message entry must be an object")
  }
  assert_eq(json_string_field(entry, "content"), content)
}

///|
test "the request model wins over the configured default model" {
  let config = test_config("http://127.0.0.1:11434").with_default_model(
    "llama3.2",
  )
  let fake = FakeTransport::responding(ok_response(chat_body("ok")))
  let provider = provider_with(config, fake)
  assert_eq(provider.config.default_model(), Some("llama3.2"))
  let _ = complete_or_abort(
    provider,
    test_request("qwen2.5", [message(@spi.MessageRole::User, "hello")]),
  )
  let body = parsed_request_body(fake.requests[0])
  assert_eq(json_string_field(body, "model"), "qwen2.5")
}

// ---------------------------------------------------------------------------
// Response parsing
// ---------------------------------------------------------------------------

///|
test "response maps content, done_reason and exact token usage" {
  let fake = FakeTransport::responding(
    ok_response(
      chat_body(
        "hello world",
        done_reason="stop",
        prompt_eval_count=12,
        eval_count=5,
      ),
    ),
  )
  let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
  let response = complete_or_abort(provider, hello_request())
  assert_eq(response.text(), "hello world")
  assert_eq(response.finish_reason(), @spi.FinishReason::Stop)
  assert_eq(response.usage().input_tokens(), 12)
  assert_eq(response.usage().output_tokens(), 5)
  assert_eq(response.usage().total_tokens(), 17)
  assert_true(response.usage_estimated() == false, msg="both counts present")
}

///|
test "done_reason length maps to FinishReason::Length" {
  let fake = FakeTransport::responding(
    ok_response(chat_body("truncated", done_reason="length")),
  )
  let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
  let response = complete_or_abort(provider, hello_request())
  assert_eq(response.finish_reason(), @spi.FinishReason::Length)
}

///|
test "an unknown done_reason maps to FinishReason::Other with the raw value" {
  let fake = FakeTransport::responding(
    ok_response(chat_body("bye", done_reason="unload")),
  )
  let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
  let response = complete_or_abort(provider, hello_request())
  assert_eq(response.finish_reason(), @spi.FinishReason::Other("unload"))
}

///|
test "a missing done_reason falls back to done=true as Stop" {
  let fake = FakeTransport::responding(ok_response(chat_body("finished")))
  let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
  let response = complete_or_abort(provider, hello_request())
  assert_eq(response.finish_reason(), @spi.FinishReason::Stop)
}

///|
test "missing token counts mark usage as estimated" {
  let fake = FakeTransport::responding(
    ok_response(chat_body("no usage", done_reason="stop")),
  )
  let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
  let response = complete_or_abort(provider, hello_request())
  assert_eq(response.usage().input_tokens(), 0)
  assert_eq(response.usage().output_tokens(), 0)
  assert_eq(response.usage().total_tokens(), 0)
  assert_true(response.usage_estimated(), msg="missing counts are estimated")
}

///|
test "a single missing token count is estimated, the present one is kept" {
  let fake = FakeTransport::responding(
    ok_response(chat_body("partial usage", done_reason="stop", eval_count=7)),
  )
  let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
  let response = complete_or_abort(provider, hello_request())
  assert_eq(response.usage().input_tokens(), 0)
  assert_eq(response.usage().output_tokens(), 7)
  assert_eq(response.usage().total_tokens(), 7)
  assert_true(response.usage_estimated(), msg="partial counts are estimated")
}

///|
test "content with JSON escapes and multi-byte text decodes unchanged" {
  let content = "a \"b\" c\\d\ne 中文"
  let fake = FakeTransport::responding(
    ok_response(chat_body(content, done_reason="stop")),
  )
  let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
  let response = complete_or_abort(provider, hello_request())
  assert_eq(response.text(), content)
}

///|
test "capabilities come from the configuration, not a model table" {
  let fake = FakeTransport::responding(ok_response(chat_body("ok")))
  let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
  let capabilities = provider.capabilities()
  assert_eq(capabilities.max_input_tokens, 4096)
  assert_eq(capabilities.max_output_tokens, 1024)
  assert_eq(capabilities.context_window, 8192)
  assert_true(capabilities.supports_tools == false, msg="tools off")
  assert_true(
    capabilities.supports_structured_output,
    msg="structured output on",
  )
}

// ---------------------------------------------------------------------------
// Frozen SPI implementation
// ---------------------------------------------------------------------------

///|
fn[A : @spi.ModelProvider] spi_capabilities(
  provider : A,
) -> @spi.ModelCapabilities {
  provider.capabilities()
}

///|
fn[A : @spi.ModelProvider] spi_complete(
  provider : A,
  request : @spi.ModelRequest,
  token : @spi.FakeCancellationToken,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  provider.complete(request, token)
}

///|
test "OllamaProvider satisfies the frozen ModelProvider SPI" {
  let fake = FakeTransport::responding(
    ok_response(chat_body("via trait", done_reason="stop")),
  )
  let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
  let capabilities = spi_capabilities(provider)
  assert_eq(capabilities.context_window, 8192)
  let token = @spi.FakeCancellationToken::make()
  let response = match spi_complete(provider, hello_request(), token) {
    Ok(response) => response
    Err(error) => abort("spi complete: " + error.message())
  }
  assert_eq(response.text(), "via trait")
}
