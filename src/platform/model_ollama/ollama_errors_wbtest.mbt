// L0 offline tests for the Ollama adapter's failure classification, redaction,
// cancellation and single-attempt behavior. No socket is opened: the scripted
// transport in `test_support_wbtest.mbt` is the only exchange implementation.

///|
fn status_response(
  status : Int32,
  headers : Array[(String, String)],
  body : String,
) -> @local.HttpResponse {
  @local.HttpResponse::make(status, headers, body)
}

///|
test "retryable statuses are encoded with the frozen class tokens" {
  let cases : Array[(Int32, String)] = [
    (408, "retryable_timeout|408|0|"),
    (429, "retryable_rate_limit|429|0|"),
    (500, "retryable_server|500|0|"),
    (502, "retryable_server|502|0|"),
    (503, "retryable_server|503|0|"),
  ]
  for entry in cases {
    let (status, expected_prefix) = entry
    let fake = FakeTransport::responding(
      status_response(status, [], "{\"error\":\"nope\"}"),
    )
    let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
    let message = provider_failure(complete(provider, hello_request()))
    assert_true(
      message.has_prefix(expected_prefix),
      msg="status " + status.to_string() + " prefix, got: " + message,
    )
    // Exactly one attempt: the adapter never retries.
    assert_eq(fake.calls[0], 1)
  }
}

///|
test "429 honours Retry-After in the encoded failure" {
  let fake = FakeTransport::responding(
    status_response(429, [("retry-after", "2")], "{\"error\":\"slow down\"}"),
  )
  let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
  let message = provider_failure(complete(provider, hello_request()))
  assert_true(
    message.has_prefix("retryable_rate_limit|429|2000|"),
    msg="retry-after seconds are milliseconds, got: " + message,
  )
}

///|
test "auth and request statuses are fatal" {
  let cases : Array[(Int32, String)] = [
    (400, "fatal_request|400|0|"),
    (401, "fatal_auth|401|0|"),
    (403, "fatal_auth|403|0|"),
    (404, "fatal_request|404|0|"),
    (422, "fatal_request|422|0|"),
    (501, "fatal_protocol|501|0|"),
    (418, "fatal_request|418|0|"),
  ]
  for entry in cases {
    let (status, expected_prefix) = entry
    let fake = FakeTransport::responding(
      status_response(status, [], "{\"error\":\"nope\"}"),
    )
    let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
    let message = provider_failure(complete(provider, hello_request()))
    assert_true(
      message.has_prefix(expected_prefix),
      msg="status " + status.to_string() + " prefix, got: " + message,
    )
  }
}

///|
test "a 404 model-not-found failure is a fatal request failure" {
  let fake = FakeTransport::responding(
    status_response(404, [], "{\"error\":\"model 'llama3.2' not found\"}"),
  )
  let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
  let message = provider_failure(complete(provider, hello_request()))
  assert_true(
    message.has_prefix("fatal_request|404|0|"),
    msg="model not found, got: " + message,
  )
  // The server body is never echoed (it may quote the model name or prompt).
  assert_true(!message.contains("llama3.2"), msg="body text is not echoed")
}

///|
test "failure detail never echoes the response body or a secret" {
  let fake = FakeTransport::responding(
    status_response(
      500,
      [("x-request-id", "abc")],
      "{\"error\":\"sk-secret-token-123 leaked?\"}",
    ),
  )
  let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
  let message = provider_failure(complete(provider, hello_request()))
  assert_true(!message.contains("sk-secret-token-123"), msg="no body echo")
  assert_true(!message.contains("abc"), msg="no header echo")
  assert_true(!message.contains("Bearer"), msg="no auth echo")
}

///|
test "malformed JSON is a fatal protocol failure carrying the status" {
  let fake = FakeTransport::responding(ok_response("this is not json"))
  let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
  let message = provider_failure(complete(provider, hello_request()))
  assert_true(
    message.has_prefix("fatal_protocol|200|0|"),
    msg="malformed body, got: " + message,
  )
}

///|
test "structurally invalid responses are fatal protocol failures" {
  let bodies : Array[String] = [
    // not a JSON object
    "[]",
    // no message object
     "{\"done\":true}",
    // message without content
     "{\"message\":{\"role\":\"assistant\"},\"done\":true}",
    // content is not a string
     "{\"message\":{\"content\":42},\"done\":true}",
    // done_reason is not a string
     "{\"message\":{\"content\":\"x\"},\"done_reason\":7}",
    // done is not a boolean when done_reason is absent
     "{\"message\":{\"content\":\"x\"},\"done\":\"yes\"}",
    // neither done_reason nor done
     "{\"message\":{\"content\":\"x\"}}",
    // token count is not a number
     "{\"message\":{\"content\":\"x\"},\"done\":true,\"prompt_eval_count\":\"12\"}",
    // token count is not an integer
     "{\"message\":{\"content\":\"x\"},\"done\":true,\"eval_count\":1.5}",
    // token count is negative
     "{\"message\":{\"content\":\"x\"},\"done\":true,\"eval_count\":-1}",
  ]
  for body in bodies {
    let fake = FakeTransport::responding(ok_response(body))
    let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
    let message = provider_failure(complete(provider, hello_request()))
    assert_true(
      message.has_prefix("fatal_protocol|200|0|"),
      msg="body <" + body + ">, got: " + message,
    )
    assert_true(
      message.length() > "fatal_protocol|200|0|".length(),
      msg="protocol failures carry a redacted detail",
    )
  }
}

///|
test "transport failures are classified by @local and never retried" {
  let cases : Array[(@local.HttpError, String)] = [
    (@local.HttpError::Timeout(1500), "retryable_timeout|0|0|"),
    (@local.HttpError::Transport("connection refused"), "fatal_transport|0|0|"),
    (@local.HttpError::Protocol("bad chunk"), "fatal_protocol|0|0|"),
    (@local.HttpError::InvalidConfig("bad proxy"), "fatal_config|0|0|"),
    (@local.HttpError::BodyRead("truncated"), "fatal_transport|0|0|"),
  ]
  for entry in cases {
    let (error, expected_prefix) = entry
    let fake = FakeTransport::failing(error)
    let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
    let message = provider_failure(complete(provider, hello_request()))
    assert_true(
      message.has_prefix(expected_prefix),
      msg="transport prefix, got: " + message,
    )
    assert_eq(fake.calls[0], 1)
  }
}

///|
test "a cancelled token returns Cancelled before any exchange" {
  let fake = FakeTransport::responding(ok_response(chat_body("never sent")))
  let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
  let token = @spi.FakeCancellationToken::make()
  token.cancel()
  assert_cancelled(provider.complete(hello_request(), token))
  assert_eq(fake.calls[0], 0)
}

///|
test "a transport-level cancellation maps to SpiError::Cancelled" {
  let fake = FakeTransport::failing(@local.HttpError::Cancelled)
  let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
  assert_cancelled(complete(provider, hello_request()))
}

///|
test "a successful exchange is attempted exactly once" {
  let fake = FakeTransport::responding(
    ok_response(chat_body("once", done_reason="stop")),
  )
  let provider = provider_with(test_config("http://127.0.0.1:11434"), fake)
  let _ = complete_or_abort(provider, hello_request())
  assert_eq(fake.calls[0], 1)
  assert_eq(fake.requests.length(), 1)
}

// ---------------------------------------------------------------------------
// Credential handling
// ---------------------------------------------------------------------------

///|
test "bearer auth is injected in memory and never leaks" {
  let config = test_config("http://127.0.0.1:11434").with_auth(
    OllamaAuth::Bearer("test-secret-token"),
  )
  let fake = FakeTransport::responding(ok_response(chat_body("ok")))
  let provider = provider_with(config, fake)
  let _ = complete_or_abort(provider, hello_request())
  let request = fake.requests[0]
  assert_true(
    !request.url().contains("test-secret-token"),
    msg="token is never in the URL",
  )
  assert_true(
    !request.describe().contains("test-secret-token"),
    msg="token is never in the log-safe request description",
  )
  let mut authorization = None
  for entry in request.headers() {
    let (name, value) = entry
    if name.equal_ignore_ascii_case("authorization") {
      authorization = Some(value)
    }
  }
  assert_eq(authorization, Some("Bearer test-secret-token"))
  assert_eq(provider.describe(), config.describe())
  assert_true(
    !provider.describe().contains("test-secret-token"),
    msg="token is never in the provider description",
  )
  assert_eq(config.auth_mode(), "bearer")
}

///|
test "the default auth mode sends no Authorization header" {
  let fake = FakeTransport::responding(ok_response(chat_body("ok")))
  let config = test_config("http://127.0.0.1:11434")
  let provider = provider_with(config, fake)
  let _ = complete_or_abort(provider, hello_request())
  let request = fake.requests[0]
  let mut has_authorization = false
  let mut has_content_type = false
  for entry in request.headers() {
    let (name, value) = entry
    if name.equal_ignore_ascii_case("authorization") {
      has_authorization = true
    }
    if name.equal_ignore_ascii_case("content-type") {
      has_content_type = value.equal_ignore_ascii_case("application/json")
    }
  }
  assert_true(!has_authorization, msg="no credentials for local Ollama")
  assert_true(has_content_type, msg="JSON content type is set")
  assert_eq(config.auth_mode(), "none")
}

///|
test "a failing exchange with bearer auth never echoes the token" {
  let config = test_config("http://127.0.0.1:11434").with_auth(
    OllamaAuth::Bearer("test-secret-token"),
  )
  let fake = FakeTransport::failing(
    @local.HttpError::Transport("connection refused"),
  )
  let provider = provider_with(config, fake)
  match complete(provider, hello_request()) {
    Ok(_) => abort("expected a transport failure")
    Err(@spi.SpiError::Provider(message)) => {
      assert_true(!message.contains("test-secret-token"), msg="no token echo")
      assert_true(!message.contains("Authorization"), msg="no header echo")
    }
    Err(other) => abort("unexpected error: " + other.message())
  }
}
