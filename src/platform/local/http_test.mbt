// Blackbox L0 tests for the synchronous HTTP client and the provider-failure
// classification hooks.
//
// No test opens a live loopback server here: the runtime owns one event loop
// per process, so a live responder and the synchronous bridge cannot coexist
// in one test. Live loopback exchanges are covered by the whitebox fixtures in
// `http_wbtest.mbt` (server + async core inside a single event loop); this file
// covers every pure classification/encoding/redaction branch plus the
// synchronous bridge against real (failing) loopback connections.

///|
fn http_config_or_fail(url : String) -> @local.NetworkConfig raise {
  match @local.NetworkConfig::new(url) {
    Ok(config) => config
    Err(error) => fail("unexpected config error: " + error.message())
  }
}

///|
fn http_request_or_fail(
  http_method : @local.HttpMethod,
  url : String,
  headers? : Array[(String, String)],
  body? : String,
) -> @local.HttpRequest raise {
  match @local.HttpRequest::make(http_method, url, headers?, body?) {
    Ok(request) => request
    Err(error) => fail("unexpected request error: " + error.message())
  }
}

///|
fn assert_http_invalid_config(
  result : Result[@local.HttpRequest, @local.HttpError],
) -> Unit raise {
  match result {
    Ok(_) => fail("expected an invalid-configuration error")
    Err(@local.InvalidConfig(detail)) =>
      assert_true(detail.length() > 0, msg="detail must be non-empty")
    Err(other) => fail("unexpected error variant: " + other.message())
  }
}

///|
fn is_http_transport_error(error : @local.HttpError) -> Bool {
  match error {
    @local.Transport(_) => true
    _ => false
  }
}

// ---------------------------------------------------------------------------
// classify_status: full branch table
// ---------------------------------------------------------------------------

///|
test "classify_status maps every status branch" {
  let cases : Array[(Int32, @local.RetryClass)] = [
    (400, @local.FatalRequest),
    (401, @local.FatalAuth),
    (403, @local.FatalAuth),
    (404, @local.FatalRequest),
    (408, @local.RetryableTimeout),
    (418, @local.FatalRequest),
    (429, @local.RetryableRateLimit),
    (499, @local.FatalRequest),
    (500, @local.RetryableServer),
    (501, @local.FatalProtocol),
    (502, @local.RetryableServer),
    (503, @local.RetryableServer),
    (504, @local.RetryableServer),
    (599, @local.RetryableServer),
    (0, @local.FatalUnknown),
    (-1, @local.FatalUnknown),
    (99, @local.FatalUnknown),
    (100, @local.FatalUnknown),
    (200, @local.FatalUnknown),
    (204, @local.FatalUnknown),
    (301, @local.FatalUnknown),
    (600, @local.FatalUnknown),
  ]
  for (status, expected) in cases {
    let actual = @local.classify_status(status)
    assert_true(
      actual == expected,
      msg="status " +
        status.to_string() +
        " -> " +
        actual.token() +
        ", expected " +
        expected.token(),
    )
  }
}

// ---------------------------------------------------------------------------
// RetryClass tokens and retryability
// ---------------------------------------------------------------------------

///|
test "retry class tokens are frozen and only retryable classes retry" {
  let cases : Array[(@local.RetryClass, String, Bool)] = [
    (@local.RetryableRateLimit, "retryable_rate_limit", true),
    (@local.RetryableServer, "retryable_server", true),
    (@local.RetryableTimeout, "retryable_timeout", true),
    (@local.FatalAuth, "fatal_auth", false),
    (@local.FatalRequest, "fatal_request", false),
    (@local.FatalConfig, "fatal_config", false),
    (@local.FatalProtocol, "fatal_protocol", false),
    (@local.FatalTransport, "fatal_transport", false),
    (@local.FatalUnknown, "fatal_unknown", false),
  ]
  for (class, token, retryable) in cases {
    inspect(class.token(), content=token)
    inspect(class.is_retryable(), content=retryable.to_string())
  }
}

// ---------------------------------------------------------------------------
// HttpError -> RetryClass
// ---------------------------------------------------------------------------

///|
test "error variants map onto retry classes" {
  let cases : Array[(@local.HttpError, @local.RetryClass)] = [
    (@local.Timeout(1500), @local.RetryableTimeout),
    (@local.ConnectTimeout(15000), @local.RetryableTimeout),
    (@local.Transport("x"), @local.FatalTransport),
    (@local.Tls("x"), @local.FatalTransport),
    (@local.Protocol("x"), @local.FatalProtocol),
    (@local.InvalidConfig("x"), @local.FatalConfig),
    (@local.Cancelled, @local.FatalUnknown),
    (@local.BodyRead("x"), @local.FatalTransport),
  ]
  for (error, expected) in cases {
    assert_true(
      error.retry_class() == expected,
      msg="unexpected class for " + error.message(),
    )
  }
}

// ---------------------------------------------------------------------------
// encode_provider_failure: exact wire format
// ---------------------------------------------------------------------------

///|
test "encode_provider_failure produces the frozen single-line format" {
  inspect(
    @local.encode_provider_failure(
      @local.RetryableRateLimit,
      429,
      2000,
      "rate limited",
    ),
    content="retryable_rate_limit|429|2000|rate limited",
  )
  inspect(
    @local.encode_provider_failure(@local.FatalAuth, 401, 0, "unauthorized"),
    content="fatal_auth|401|0|unauthorized",
  )
  inspect(
    @local.encode_provider_failure(@local.RetryableServer, 503, 0, ""),
    content="retryable_server|503|0|",
  )
  // Negative numeric fields are clamped to zero.
  inspect(
    @local.encode_provider_failure(@local.FatalRequest, -10, -5, "bad request"),
    content="fatal_request|0|0|bad request",
  )
  // Control characters become spaces, `|` becomes `/`, so the first three
  // segments always parse and the value stays one line.
  inspect(
    @local.encode_provider_failure(
      @local.FatalProtocol,
      502,
      0,
      "line1\nline2\ttab|pipe",
    ),
    content="fatal_protocol|502|0|line1 line2 tab/pipe",
  )
  // Long details are truncated to 200 characters plus an ellipsis.
  let long_detail = StringBuilder()
  for _ in 0..<250 {
    long_detail.write_char('a')
  }
  let encoded = @local.encode_provider_failure(
    @local.FatalUnknown,
    0,
    0,
    long_detail.to_string(),
  )
  assert_true(encoded.has_prefix("fatal_unknown|0|0|"), msg=encoded)
  assert_true(encoded.has_suffix("..."), msg=encoded)
  assert_true(
    encoded.length() == "fatal_unknown|0|0|".length() + 200 + 3,
    msg=encoded,
  )
}

// ---------------------------------------------------------------------------
// HttpError::provider_message
// ---------------------------------------------------------------------------

///|
test "provider_message encodes each error variant with a redacted detail" {
  inspect(
    @local.Timeout(1500).provider_message(),
    content="retryable_timeout|0|0|request timed out after 1500 ms",
  )
  inspect(
    @local.ConnectTimeout(15000).provider_message(),
    content="retryable_timeout|0|0|connection timed out after 15000 ms",
  )
  inspect(
    @local.Transport("connection refused").provider_message(),
    content="fatal_transport|0|0|transport error: connection refused",
  )
  inspect(
    @local.Tls("handshake failed").provider_message(),
    content="fatal_transport|0|0|TLS error: handshake failed",
  )
  inspect(
    @local.Protocol("malformed").provider_message(),
    content="fatal_protocol|0|0|HTTP protocol error: malformed",
  )
  inspect(
    @local.InvalidConfig("bad url").provider_message(),
    content="fatal_config|0|0|invalid HTTP configuration: bad url",
  )
  inspect(
    @local.Cancelled.provider_message(),
    content="fatal_unknown|0|0|request cancelled",
  )
  inspect(
    @local.BodyRead("truncated").provider_message(),
    content="fatal_transport|0|0|response body read error: truncated",
  )
}

// ---------------------------------------------------------------------------
// HttpResponse helpers and Retry-After parsing
// ---------------------------------------------------------------------------

///|
fn response_or_fail(
  status : Int32,
  headers : Array[(String, String)],
  body : String,
) -> @local.HttpResponse {
  @local.HttpResponse::make(status, headers, body)
}

///|
test "response accessors and case-insensitive header lookup" {
  let response = response_or_fail(
    429,
    [("Retry-After", "2"), ("Content-Type", "application/json")],
    "{\"error\":\"rate\"}",
  )
  inspect(response.status(), content="429")
  inspect(response.body(), content="{\"error\":\"rate\"}")
  inspect(response.headers().length(), content="2")
  match response.header("retry-after") {
    Some(value) => inspect(value, content="2")
    None => fail("case-insensitive lookup failed")
  }
  match response.header("RETRY-AFTER") {
    Some(value) => inspect(value, content="2")
    None => fail("case-insensitive lookup failed")
  }
  match response.header("missing") {
    Some(_) => fail("unexpected header")
    None => ()
  }
  inspect(response.is_success(), content="false")
  inspect(response.describe(), content="HTTP 429 headers=2 body_len=16")
  assert_false(response.describe().contains("rate"), msg=response.describe())
}

///|
test "Retry-After delta-seconds parsing is capped and non-numeric is zero" {
  let cases : Array[(String, Int32)] = [
    ("0", 0),
    ("1", 1000),
    ("2", 2000),
    ("59", 59000),
    ("60", 60000),
    ("61", 60000),
    ("3600", 60000),
    (" 3 ", 3000),
    ("", 0),
    ("soon", 0),
    ("Wed, 21 Oct 2015 07:28:00 GMT", 0),
    ("-5", 0),
  ]
  for (value, expected) in cases {
    let response = response_or_fail(429, [("Retry-After", value)], "")
    assert_true(
      response.retry_after_ms() == expected,
      msg="Retry-After " +
        value +
        " -> " +
        response.retry_after_ms().to_string(),
    )
  }
  let no_header = response_or_fail(429, [], "")
  inspect(no_header.retry_after_ms(), content="0")
}

// ---------------------------------------------------------------------------
// HttpRequest validation and redaction
// ---------------------------------------------------------------------------

///|
test "request construction keeps credentials out of the URL and describe" {
  let request = http_request_or_fail(
    @local.Get,
    "https://api.example.com/v1/chat?api_key=topsecret",
    headers=[
      ("authorization", "Bearer sk-live-secret"),
      ("content-type", "application/json"),
    ],
  )
  assert_true(request.http_method() == @local.Get, msg="expected GET")
  inspect(
    request.url(),
    content="https://api.example.com/v1/chat?api_key=topsecret",
  )
  inspect(request.headers().length(), content="2")
  match request.body() {
    Some(_) => fail("GET request must not have a body")
    None => ()
  }
  let description = request.describe()
  assert_true(
    description.contains("GET https://api.example.com/v1/chat"),
    msg=description,
  )
  assert_true(description.contains("authorization"), msg=description)
  // Neither the header value nor the query string may leak into logs.
  assert_false(description.contains("sk-live-secret"), msg=description)
  assert_false(description.contains("topsecret"), msg=description)
  assert_false(description.contains("api_key"), msg=description)
  assert_true(description.contains("body_len=0"), msg=description)
}

///|
test "request with a POST body carries it through the accessors" {
  let request = http_request_or_fail(
    @local.Post,
    "http://127.0.0.1:8080/v1/completions",
    headers=[("content-type", "application/json")],
    body="{\"prompt\":\"hi\"}",
  )
  match request.body() {
    Some(body) => inspect(body, content="{\"prompt\":\"hi\"}")
    None => fail("expected a request body")
  }
  let description = request.describe()
  assert_true(
    description.contains("POST http://127.0.0.1:8080/v1/completions"),
    msg=description,
  )
  assert_true(description.contains("body_len=15"), msg=description)
}

///|
test "credential-bearing and malformed request URLs are rejected without echo" {
  assert_http_invalid_config(
    @local.HttpRequest::make(
      @local.Get,
      "https://user:password@api.example.com/v1",
    ),
  )
  assert_http_invalid_config(
    @local.HttpRequest::make(@local.Get, "ftp://api.example.com/v1"),
  )
  assert_http_invalid_config(
    @local.HttpRequest::make(@local.Get, "https://api.example.com/v1#frag"),
  )
  assert_http_invalid_config(
    @local.HttpRequest::make(@local.Get, "https://api.example.com/a b"),
  )
  // The error must never echo the credential that was rejected.
  match
    @local.HttpRequest::make(
      @local.Get,
      "https://user:password@api.example.com/v1",
    ) {
    Ok(_) => fail("expected rejection")
    Err(error) => {
      assert_false(error.message().contains("password"), msg=error.message())
      assert_false(
        error.provider_message().contains("password"),
        msg=error.provider_message(),
      )
    }
  }
}

///|
test "GET with a body and unsafe headers are rejected" {
  assert_http_invalid_config(
    @local.HttpRequest::make(@local.Get, "https://api.example.com/v1", body="x"),
  )
  assert_http_invalid_config(
    @local.HttpRequest::make(@local.Get, "https://api.example.com/v1", headers=[
      ("Host", "evil.example.com"),
    ]),
  )
  assert_http_invalid_config(
    @local.HttpRequest::make(@local.Get, "https://api.example.com/v1", headers=[
      ("Content-Length", "10"),
    ]),
  )
  assert_http_invalid_config(
    @local.HttpRequest::make(@local.Get, "https://api.example.com/v1", headers=[
      ("Accept-Encoding", "identity"),
    ]),
  )
  assert_http_invalid_config(
    @local.HttpRequest::make(@local.Get, "https://api.example.com/v1", headers=[
      ("bad header", "x"),
    ]),
  )
  assert_http_invalid_config(
    @local.HttpRequest::make(@local.Get, "https://api.example.com/v1", headers=[
      ("x-test", "line1\r\nInjected: evil"),
    ]),
  )
  assert_http_invalid_config(
    @local.HttpRequest::make(@local.Get, "https://api.example.com/v1", headers=[
      ("", "x"),
    ]),
  )
}

// ---------------------------------------------------------------------------
// Synchronous bridge against real (closed) loopback endpoints
// ---------------------------------------------------------------------------

///|
test "sync bridge reports a transport failure for an unreachable endpoint" {
  let config = http_config_or_fail("http://127.0.0.1:0")
  let request = http_request_or_fail(@local.Get, "http://127.0.0.1:0/v1/chat")
  match @local.send_http(config, request, None) {
    Ok(response) =>
      fail("expected a transport failure, got " + response.describe())
    Err(error) => {
      assert_true(is_http_transport_error(error), msg=error.message())
      assert_true(
        error.retry_class() == @local.FatalTransport,
        msg=error.message(),
      )
      assert_true(
        error.provider_message().has_prefix("fatal_transport|0|0|"),
        msg=error.provider_message(),
      )
    }
  }
}

///|
test "sync bridge is repeatable within one process" {
  let config = http_config_or_fail("http://127.0.0.1:0")
  let request = http_request_or_fail(@local.Get, "http://127.0.0.1:0/v1/chat")
  for _ in 0..<2 {
    match @local.send_http(config, request, None) {
      Ok(_) => fail("expected a transport failure")
      Err(error) =>
        assert_true(is_http_transport_error(error), msg=error.message())
    }
  }
}

///|
test "sync bridge returns Cancelled for a pre-cancelled token" {
  let config = http_config_or_fail("http://127.0.0.1:0")
  let request = http_request_or_fail(@local.Get, "http://127.0.0.1:0/v1/chat")
  match @local.send_http(config, request, Some(fn() { true })) {
    Ok(_) => fail("expected cancellation")
    Err(@local.Cancelled) =>
      inspect(
        @local.Cancelled.provider_message(),
        content="fatal_unknown|0|0|request cancelled",
      )
    Err(other) => fail("unexpected error: " + other.message())
  }
}

///|
test "sync bridge rejects a request for a different origin before any I/O" {
  let config = http_config_or_fail("http://127.0.0.1:0")
  let request = http_request_or_fail(@local.Get, "http://127.0.0.1:1/v1/chat")
  match @local.send_http(config, request, None) {
    Ok(_) => fail("expected an invalid-configuration error")
    Err(@local.InvalidConfig(detail)) =>
      assert_true(
        detail.contains("origin"),
        msg="expected an origin mismatch, got: " + detail,
      )
    Err(other) => fail("unexpected error: " + other.message())
  }
}

///|
test "credentials never leak through bridge errors or config describe" {
  let config = match
    http_config_or_fail("http://127.0.0.1:0").with_proxy("http://127.0.0.1:0") {
    Ok(config) =>
      config
      .with_proxy_username("proxy-user")
      .with_proxy_password("s3cret-proxy-password")
    Err(error) => fail("unexpected proxy error: " + error.message())
  }
  let request = http_request_or_fail(@local.Get, "http://127.0.0.1:0/v1/chat", headers=[
    ("authorization", "Bearer sk-super-secret-token"),
  ])
  assert_true(config.has_proxy_username())
  assert_true(config.has_proxy_password())
  let description = config.describe()
  assert_false(description.contains("proxy-user"), msg=description)
  assert_false(description.contains("s3cret-proxy-password"), msg=description)
  match @local.send_http(config, request, None) {
    Ok(response) => fail("expected a failure, got " + response.describe())
    Err(error) => {
      let message = error.message()
      let provider_message = error.provider_message()
      assert_false(message.contains("sk-super-secret-token"), msg=message)
      assert_false(message.contains("s3cret-proxy-password"), msg=message)
      assert_false(
        provider_message.contains("sk-super-secret-token"),
        msg=provider_message,
      )
      assert_false(
        provider_message.contains("s3cret-proxy-password"),
        msg=provider_message,
      )
    }
  }
}

///|
test "sleep_blocking accepts non-negative and negative delays" {
  @local.sleep_blocking(0)
  @local.sleep_blocking(-5)
  inspect(true, content="true")
}
