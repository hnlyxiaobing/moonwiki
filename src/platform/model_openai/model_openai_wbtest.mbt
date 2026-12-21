// Whitebox L0 tests for the OpenAI-compatible adapter.
//
// Why whitebox: the adapter owns a private, in-memory transport seam. The
// MoonBit runtime owns exactly one event loop per process, so a synchronous
// adapter must never drive an in-process loopback server (that would abort the
// runtime). Every test here injects a fake transport that returns a canned
// `@local.HttpResponse` or `@local.HttpError`; no socket, DNS lookup or external
// network is touched. Real TCP/200/429/503/timeout evidence is owned by the
// `platform/local` whitebox fixtures (task-1) and is intentionally not
// duplicated here.
//
// The adapter's public surface is not widened for testing: the seam, the wire
// encoders/decoders and the JSON helpers stay private.

// ---------------------------------------------------------------------------
// Fixtures
// ---------------------------------------------------------------------------

///|
fn test_base_url() -> String {
  "https://api.example.test/v1"
}

///|
fn test_network(base_url : String) -> @local.NetworkConfig {
  match @local.NetworkConfig::new(base_url) {
    Ok(network) => network
    Err(error) => abort("test fixture network: " + error.message())
  }
}

///|
fn test_capabilities() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 4096,
    max_output_tokens: 1024,
    context_window: 4096,
    supports_tools: true,
    supports_structured_output: true,
  }
}

///|
fn test_config(base_url : String) -> OpenAiConfig {
  OpenAiConfig::new(
    test_network(base_url),
    api_key="sk-test-secret",
    capabilities=test_capabilities(),
  )
}

///|
fn provider_with_response(
  config : OpenAiConfig,
  seen : Array[@local.HttpRequest],
  response : @local.HttpResponse,
) -> OpenAiProvider {
  OpenAiProvider::make_with_transport(config, fn(
    _network : @local.NetworkConfig,
    request : @local.HttpRequest,
    _is_cancelled : (() -> Bool)?,
  ) -> Result[@local.HttpResponse, @local.HttpError] {
    seen.push(request)
    Ok(response)
  })
}

///|
fn provider_with_error(
  config : OpenAiConfig,
  seen : Array[@local.HttpRequest],
  error : @local.HttpError,
) -> OpenAiProvider {
  OpenAiProvider::make_with_transport(config, fn(
    _network : @local.NetworkConfig,
    request : @local.HttpRequest,
    _is_cancelled : (() -> Bool)?,
  ) -> Result[@local.HttpResponse, @local.HttpError] {
    seen.push(request)
    Err(error)
  })
}

///|
fn json_response(status : Int32, body : String) -> @local.HttpResponse {
  @local.HttpResponse::make(status, [], body)
}

///|
fn success_body(content : String, finish_reason : String) -> String {
  "{\"choices\":[{\"index\":0,\"message\":{\"role\":\"assistant\",\"content\":\"" +
  content +
  "\"},\"finish_reason\":\"" +
  finish_reason +
  "\"}],\"usage\":{\"prompt_tokens\":11,\"completion_tokens\":7,\"total_tokens\":18}}"
}

///|
fn body_without_usage() -> String {
  "{\"choices\":[{\"index\":0,\"message\":{\"role\":\"assistant\",\"content\":\"ok\"},\"finish_reason\":\"stop\"}]}"
}

///|
fn body_with_partial_usage() -> String {
  "{\"choices\":[{\"index\":0,\"message\":{\"role\":\"assistant\",\"content\":\"ok\"},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":3}}"
}

///|
fn body_with_tool_calls() -> String {
  "{\"choices\":[{\"index\":0,\"message\":{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"call_1\",\"type\":\"function\",\"function\":{\"name\":\"wiki\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"
}

///|
fn body_with_null_content() -> String {
  "{\"choices\":[{\"index\":0,\"message\":{\"role\":\"assistant\",\"content\":null},\"finish_reason\":\"stop\"}]}"
}

///|
fn body_with_empty_choices() -> String {
  "{\"choices\":[]}"
}

///|
fn body_without_message() -> String {
  "{\"choices\":[{\"index\":0,\"finish_reason\":\"stop\"}]}"
}

///|
fn body_with_secret() -> String {
  "{\"error\":{\"message\":\"invalid api key sk-test-secret\"}}"
}

///|
fn must_message(role : @spi.MessageRole, content : String) -> @spi.Message {
  match @spi.Message::make(role, content, None) {
    Ok(message) => message
    Err(error) => abort("test fixture message: " + error.message())
  }
}

///|
fn named_message(
  role : @spi.MessageRole,
  content : String,
  name : String,
) -> @spi.Message {
  match @spi.Message::make(role, content, Some(name)) {
    Ok(message) => message
    Err(error) => abort("test fixture named message: " + error.message())
  }
}

///|
fn test_request(
  schema? : String,
  temperature? : Double,
  max_output_tokens? : Int32,
) -> @spi.ModelRequest {
  let messages : Array[@spi.Message] = [
    must_message(@spi.MessageRole::System, "system prompt"),
    must_message(@spi.MessageRole::User, "user question"),
  ]
  match
    @spi.ModelRequest::make(
      "req-test",
      "gpt-test",
      None,
      schema,
      None,
      temperature,
      max_output_tokens,
      messages,
    ) {
    Ok(request) => request
    Err(error) => abort("test fixture request: " + error.message())
  }
}

///|
fn run_complete(
  provider : OpenAiProvider,
  request : @spi.ModelRequest,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  let token = @spi.FakeCancellationToken::make()
  provider.complete(request, token)
}

///|
fn expect_success(
  provider : OpenAiProvider,
  request : @spi.ModelRequest,
) -> @spi.ModelResponse {
  match run_complete(provider, request) {
    Ok(response) => response
    Err(error) => abort("expected a response, got: " + error.message())
  }
}

///|
fn expect_provider_error(
  provider : OpenAiProvider,
  request : @spi.ModelRequest,
) -> String {
  match run_complete(provider, request) {
    Err(@spi.SpiError::Provider(message)) => message
    Ok(_) => abort("expected a provider error, got a success response")
    Err(other) => abort("expected SpiError::Provider, got: " + other.message())
  }
}

///|
fn assert_starts_with(actual : String, prefix : String) -> Unit {
  if !actual.has_prefix(prefix) {
    abort("expected prefix <" + prefix + "> in <" + actual + ">")
  }
}

///|
fn assert_redacted(message : String) -> Unit {
  if message.contains("sk-test-secret") {
    abort("API key leaked into: " + message)
  }
  if message.contains("Bearer") {
    abort("authorization value leaked into: " + message)
  }
  if message.contains("Authorization") {
    abort("header name leaked into: " + message)
  }
  if message.contains("api.example.test") {
    abort("request URL leaked into: " + message)
  }
}

///|
fn sent_request(seen : Array[@local.HttpRequest]) -> @local.HttpRequest {
  if seen.length() != 1 {
    abort("expected exactly one HTTP attempt, got " + seen.length().to_string())
  }
  seen[0]
}

///|
fn sent_body_text(request : @local.HttpRequest) -> String {
  match request.body() {
    Some(body) => body
    None => abort("adapter request has no body")
  }
}

///|
fn sent_body(request : @local.HttpRequest) -> @json.Json {
  @json.parse(sent_body_text(request)) catch {
    _ => abort("adapter emitted a request body that is not valid JSON")
  }
}

///|
fn header_value(request : @local.HttpRequest, name : String) -> String? {
  for entry in request.headers() {
    let (header_name, value) = entry
    if header_name.equal_ignore_ascii_case(name) {
      return Some(value)
    }
  }
  None
}

///|
fn has_field(value : @json.Json, name : String) -> Bool {
  match json_field(value, name) {
    Some(_) => true
    None => false
  }
}

///|
fn json_number_field(value : @json.Json, name : String) -> Double? {
  match json_field(value, name) {
    Some(field) =>
      match field {
        @json.Json::Number(number, ..) => Some(number)
        _ => None
      }
    None => None
  }
}

// ---------------------------------------------------------------------------
// Configuration
// ---------------------------------------------------------------------------

///|
test "new rejects empty or header-injecting credentials" {
  let network = test_network(test_base_url())
  match OpenAiProvider::new(OpenAiConfig::new(network, api_key="")) {
    Err(@spi.SpiError::InvalidArgument(_)) => ()
    _ => abort("empty api key must be rejected")
  }
  match
    OpenAiProvider::new(
      OpenAiConfig::new(network, api_key="sk-test\nInjected: 1"),
    ) {
    Err(@spi.SpiError::InvalidArgument(_)) => ()
    _ => abort("an api key with a line break must be rejected")
  }
  match OpenAiProvider::new(OpenAiConfig::new(network, default_model="")) {
    Err(@spi.SpiError::InvalidArgument(_)) => ()
    _ => abort("an empty default model must be rejected")
  }
  let negative : @spi.ModelCapabilities = @spi.ModelCapabilities::{
    max_input_tokens: -1,
    max_output_tokens: 1024,
    context_window: 4096,
    supports_tools: false,
    supports_structured_output: false,
  }
  match OpenAiProvider::new(OpenAiConfig::new(network, capabilities=negative)) {
    Err(@spi.SpiError::InvalidArgument(_)) => ()
    _ => abort("negative capabilities must be rejected")
  }
}

///|
test "new accepts a trusted config and reports its capabilities" {
  let capabilities = test_capabilities()
  match
    OpenAiProvider::new(
      OpenAiConfig::new(test_network(test_base_url()), capabilities~),
    ) {
    Ok(provider) =>
      assert_true(
        provider.capabilities() == capabilities,
        msg="capabilities must be taken verbatim from the config",
      )
    Err(error) => abort("valid configuration rejected: " + error.message())
  }
}

///|
test "capabilities default to conservative model-name-independent values" {
  let network = test_network(test_base_url())
  match OpenAiProvider::new(OpenAiConfig::new(network)) {
    Ok(provider) => {
      let capabilities = provider.capabilities()
      assert_true(
        capabilities.max_input_tokens == 8192,
        msg="default max_input",
      )
      assert_true(
        // ADR-022: 0 means "unknown output capability", not a 2048-token limit.
        capabilities.max_output_tokens == 0,
        msg="default max_output is unknown (0)",
      )
      assert_true(
        capabilities.context_window == 8192,
        msg="default context_window",
      )
      assert_true(!capabilities.supports_tools, msg="default supports_tools")
      assert_true(
        !capabilities.supports_structured_output,
        msg="default supports_structured_output",
      )
    }
    Err(error) => abort("default config rejected: " + error.message())
  }
}

// ---------------------------------------------------------------------------
// Request mapping
// ---------------------------------------------------------------------------

///|
test "request body maps model, roles, temperature and max_tokens" {
  let seen : Array[@local.HttpRequest] = []
  let provider = provider_with_response(
    test_config(test_base_url()),
    seen,
    json_response(200, success_body("hello", "stop")),
  )
  let messages : Array[@spi.Message] = [
    must_message(@spi.MessageRole::System, "system prompt"),
    must_message(@spi.MessageRole::User, "user question"),
    must_message(@spi.MessageRole::Assistant, "assistant answer"),
    must_message(@spi.MessageRole::Tool, "tool result"),
  ]
  match
    @spi.ModelRequest::make(
      "req-body",
      "gpt-test",
      None,
      None,
      None,
      Some(0.2),
      Some(512),
      messages,
    ) {
    Ok(request) => {
      let _ = expect_success(provider, request)
      let body = sent_body(sent_request(seen))
      assert_true(
        json_string_field(body, "model") == Some("gpt-test"),
        msg="model field",
      )
      let sent_messages = match json_array_field(body, "messages") {
        Some(sent_messages) => sent_messages
        None => abort("messages array missing from the request body")
      }
      assert_true(sent_messages.length() == 4, msg="message count")
      assert_true(
        json_string_field(sent_messages[0], "role") == Some("system"),
        msg="system role",
      )
      assert_true(
        json_string_field(sent_messages[0], "content") == Some("system prompt"),
        msg="system content",
      )
      assert_true(
        json_string_field(sent_messages[1], "role") == Some("user"),
        msg="user role",
      )
      assert_true(
        json_string_field(sent_messages[2], "role") == Some("assistant"),
        msg="assistant role",
      )
      assert_true(
        json_string_field(sent_messages[3], "role") == Some("tool"),
        msg="tool role",
      )
      assert_true(
        json_number_field(body, "temperature") == Some(0.2),
        msg="temperature field",
      )
      assert_true(
        json_number_field(body, "max_tokens") == Some(512.0),
        msg="max_tokens field",
      )
      // revision / language are cache/prompt concerns, never wire fields.
      assert_true(!has_field(body, "revision"), msg="revision must not be sent")
      assert_true(!has_field(body, "language"), msg="language must not be sent")
    }
    Err(error) => abort("test fixture request: " + error.message())
  }
}

///|
test "message names are forwarded only for chat roles that accept them" {
  let seen : Array[@local.HttpRequest] = []
  let provider = provider_with_response(
    test_config(test_base_url()),
    seen,
    json_response(200, success_body("ok", "stop")),
  )
  let messages : Array[@spi.Message] = [
    named_message(@spi.MessageRole::System, "system prompt", "sys"),
    named_message(@spi.MessageRole::User, "user question", "usr"),
    named_message(@spi.MessageRole::Assistant, "assistant answer", "ast"),
    named_message(@spi.MessageRole::Tool, "tool result", "tool"),
  ]
  match
    @spi.ModelRequest::make(
      "req-names",
      "gpt-test",
      None,
      None,
      None,
      None,
      None,
      messages,
    ) {
    Ok(request) => {
      let _ = expect_success(provider, request)
      let body = sent_body(sent_request(seen))
      let sent_messages = match json_array_field(body, "messages") {
        Some(sent_messages) => sent_messages
        None => abort("messages array missing from the request body")
      }
      assert_true(
        json_string_field(sent_messages[0], "name") == Some("sys"),
        msg="system name",
      )
      assert_true(
        json_string_field(sent_messages[1], "name") == Some("usr"),
        msg="user name",
      )
      assert_true(
        json_string_field(sent_messages[2], "name") == Some("ast"),
        msg="assistant name",
      )
      // The OpenAI tool-message shape has no `name` member.
      assert_true(
        !has_field(sent_messages[3], "name"),
        msg="tool message must not carry name",
      )
    }
    Err(error) => abort("test fixture request: " + error.message())
  }
}

///|
test "response_format json_object is sent only when a schema is present" {
  let with_seen : Array[@local.HttpRequest] = []
  let with_schema = provider_with_response(
    test_config(test_base_url()),
    with_seen,
    json_response(200, success_body("ok", "stop")),
  )
  match
    @spi.ModelRequest::make(
      "req-schema",
      "gpt-test",
      None,
      Some("{\"title\":\"WikiPage\"}"),
      None,
      None,
      None,
      [must_message(@spi.MessageRole::User, "user question")],
    ) {
    Ok(request) => {
      let _ = expect_success(with_schema, request)
      let sent = sent_request(with_seen)
      let body = sent_body(sent)
      let response_format = match json_object_field(body, "response_format") {
        Some(response_format) => response_format
        None => abort("response_format missing while a schema is present")
      }
      assert_true(
        json_string_field(response_format, "type") == Some("json_object"),
        msg="response_format must be the conservative json_object form",
      )
      // The schema text itself is never forwarded.
      assert_true(
        !sent_body_text(sent).contains("WikiPage"),
        msg="schema text must not be forwarded on the wire",
      )
    }
    Err(error) => abort("test fixture request: " + error.message())
  }
  let without_seen : Array[@local.HttpRequest] = []
  let without_schema = provider_with_response(
    test_config(test_base_url()),
    without_seen,
    json_response(200, success_body("ok", "stop")),
  )
  let _ = expect_success(without_schema, test_request())
  let body = sent_body(sent_request(without_seen))
  assert_true(
    !has_field(body, "response_format"),
    msg="response_format must not be sent without a schema",
  )
}

///|
test "bearer auth and endpoint wiring never place the credential in a URL" {
  let seen : Array[@local.HttpRequest] = []
  let provider = provider_with_response(
    test_config(test_base_url()),
    seen,
    json_response(200, success_body("ok", "stop")),
  )
  let _ = expect_success(provider, test_request())
  let sent = sent_request(seen)
  assert_true(
    sent.url() == "https://api.example.test/v1/chat/completions",
    msg="endpoint URL: " + sent.url(),
  )
  assert_true(
    sent.http_method() == @local.HttpMethod::Post,
    msg="request must be POST",
  )
  assert_true(
    header_value(sent, "authorization") == Some("Bearer sk-test-secret"),
    msg="bearer authorization header",
  )
  assert_true(
    header_value(sent, "content-type") == Some("application/json"),
    msg="content-type header",
  )
  assert_true(
    header_value(sent, "accept") == Some("application/json"),
    msg="accept header",
  )
  assert_true(
    !sent.url().contains("sk-test-secret"),
    msg="the credential must never appear in the URL",
  )
}

///|
test "endpoint joins base URL path prefixes and trailing slashes" {
  let cases : Array[(String, String)] = [
    (
      "https://api.example.test/v1", "https://api.example.test/v1/chat/completions",
    ),
    (
      "https://api.example.test/v1/", "https://api.example.test/v1/chat/completions",
    ),
    ("https://api.example.test", "https://api.example.test/chat/completions"),
  ]
  for entry in cases {
    let (base_url, expected) = entry
    let seen : Array[@local.HttpRequest] = []
    let provider = provider_with_response(
      test_config(base_url),
      seen,
      json_response(200, success_body("ok", "stop")),
    )
    let _ = expect_success(provider, test_request())
    assert_true(
      sent_request(seen).url() == expected,
      msg="base URL <" + base_url + "> joined to the wrong endpoint",
    )
  }
}

///|
test "an omitted api key sends no authorization header" {
  let seen : Array[@local.HttpRequest] = []
  let config = OpenAiConfig::new(test_network(test_base_url()))
  let provider = provider_with_response(
    config,
    seen,
    json_response(200, success_body("ok", "stop")),
  )
  let _ = expect_success(provider, test_request())
  assert_true(
    header_value(sent_request(seen), "authorization") == None,
    msg="no authorization header without an api key",
  )
}

// ---------------------------------------------------------------------------
// Response mapping
// ---------------------------------------------------------------------------

///|
test "successful response maps text, finish reason and exact usage" {
  let seen : Array[@local.HttpRequest] = []
  let provider = provider_with_response(
    test_config(test_base_url()),
    seen,
    json_response(200, success_body("hello", "stop")),
  )
  let response = expect_success(provider, test_request())
  assert_true(response.text() == "hello", msg="response text")
  assert_true(
    response.finish_reason() == @spi.FinishReason::Stop,
    msg="finish reason",
  )
  assert_true(response.usage().input_tokens() == 11, msg="input tokens")
  assert_true(response.usage().output_tokens() == 7, msg="output tokens")
  assert_true(response.usage().total_tokens() == 18, msg="total tokens")
  assert_true(
    !response.usage_estimated(),
    msg="exact usage must not be estimated",
  )
}

///|
test "finish_reason mapping covers the frozen vocabulary" {
  let cases : Array[(String, @spi.FinishReason)] = [
    ("stop", @spi.FinishReason::Stop),
    ("length", @spi.FinishReason::Length),
    ("content_filter", @spi.FinishReason::ContentFilter),
    ("tool_calls", @spi.FinishReason::ToolCalls),
    ("stop_sequence", @spi.FinishReason::Other("stop_sequence")),
  ]
  for entry in cases {
    let (wire, expected) = entry
    let seen : Array[@local.HttpRequest] = []
    let provider = provider_with_response(
      test_config(test_base_url()),
      seen,
      json_response(200, success_body("ok", wire)),
    )
    let response = expect_success(provider, test_request())
    assert_true(
      response.finish_reason() == expected,
      msg="finish_reason <" + wire + "> mapped incorrectly",
    )
  }
}

///|
test "missing usage marks the response usage as estimated" {
  let seen : Array[@local.HttpRequest] = []
  let provider = provider_with_response(
    test_config(test_base_url()),
    seen,
    json_response(200, body_without_usage()),
  )
  let response = expect_success(provider, test_request())
  assert_true(response.usage_estimated(), msg="missing usage must be estimated")
  assert_true(
    response.usage().input_tokens() == 0,
    msg="estimated input tokens",
  )
  assert_true(
    response.usage().output_tokens() == 0,
    msg="estimated output tokens",
  )
  assert_true(
    response.usage().total_tokens() == 0,
    msg="estimated total tokens",
  )
}

///|
test "missing total_tokens is derived from the exact token counts" {
  let seen : Array[@local.HttpRequest] = []
  let provider = provider_with_response(
    test_config(test_base_url()),
    seen,
    json_response(200, body_with_partial_usage()),
  )
  let response = expect_success(provider, test_request())
  assert_true(!response.usage_estimated(), msg="partial usage stays exact")
  assert_true(response.usage().input_tokens() == 5, msg="input tokens")
  assert_true(response.usage().output_tokens() == 3, msg="output tokens")
  assert_true(response.usage().total_tokens() == 8, msg="derived total tokens")
}

///|
test "null content with tool_calls maps to empty text and ToolCalls" {
  let seen : Array[@local.HttpRequest] = []
  let provider = provider_with_response(
    test_config(test_base_url()),
    seen,
    json_response(200, body_with_tool_calls()),
  )
  let response = expect_success(provider, test_request())
  assert_true(response.text() == "", msg="tool-call response text")
  assert_true(
    response.finish_reason() == @spi.FinishReason::ToolCalls,
    msg="tool-call finish reason",
  )
}

///|
test "null content without tool_calls is a fatal protocol failure" {
  let seen : Array[@local.HttpRequest] = []
  let provider = provider_with_response(
    test_config(test_base_url()),
    seen,
    json_response(200, body_with_null_content()),
  )
  let message = expect_provider_error(provider, test_request())
  assert_starts_with(message, "fatal_protocol|200|0|")
  assert_redacted(message)
}

///|
test "empty choices and missing message are fatal protocol failures" {
  let empty_seen : Array[@local.HttpRequest] = []
  let empty = provider_with_response(
    test_config(test_base_url()),
    empty_seen,
    json_response(200, body_with_empty_choices()),
  )
  assert_starts_with(
    expect_provider_error(empty, test_request()),
    "fatal_protocol|200|0|",
  )
  let missing_seen : Array[@local.HttpRequest] = []
  let missing = provider_with_response(
    test_config(test_base_url()),
    missing_seen,
    json_response(200, body_without_message()),
  )
  assert_starts_with(
    expect_provider_error(missing, test_request()),
    "fatal_protocol|200|0|",
  )
}

///|
test "malformed JSON is fatal_protocol and never echoes the body" {
  let seen : Array[@local.HttpRequest] = []
  let provider = provider_with_response(
    test_config(test_base_url()),
    seen,
    json_response(200, "{\"error\":\"invalid api key sk-test-secret\""),
  )
  let message = expect_provider_error(provider, test_request())
  assert_starts_with(message, "fatal_protocol|200|0|")
  assert_redacted(message)
  assert_true(
    !message.contains("invalid api key"),
    msg="the response body must never be echoed: " + message,
  )
}

///|
test "non-JSON-object response bodies are fatal_protocol" {
  let seen : Array[@local.HttpRequest] = []
  let provider = provider_with_response(
    test_config(test_base_url()),
    seen,
    json_response(200, "[]"),
  )
  assert_starts_with(
    expect_provider_error(provider, test_request()),
    "fatal_protocol|200|0|",
  )
}

// ---------------------------------------------------------------------------
// HTTP failure classification
// ---------------------------------------------------------------------------

///|
test "non-2xx statuses use the frozen retry classification" {
  let cases : Array[(Int32, String)] = [
    (429, "retryable_rate_limit|429|0|"),
    (408, "retryable_timeout|408|0|"),
    (500, "retryable_server|500|0|"),
    (503, "retryable_server|503|0|"),
    (401, "fatal_auth|401|0|"),
    (403, "fatal_auth|403|0|"),
    (400, "fatal_request|400|0|"),
    (501, "fatal_protocol|501|0|"),
  ]
  for entry in cases {
    let (status, prefix) = entry
    let seen : Array[@local.HttpRequest] = []
    let provider = provider_with_response(
      test_config(test_base_url()),
      seen,
      json_response(status, body_with_secret()),
    )
    let message = expect_provider_error(provider, test_request())
    assert_starts_with(message, prefix)
    assert_redacted(message)
    assert_true(
      !message.contains("sk-test-secret"),
      msg="the response body must never be echoed: " + message,
    )
  }
}

///|
test "Retry-After is carried into the encoded failure" {
  let cases : Array[(Array[(String, String)], String)] = [
    ([("Retry-After", "2")], "retryable_rate_limit|429|2000|"),
    ([("Retry-After", "120")], "retryable_rate_limit|429|60000|"),
    ([("Retry-After", "soon")], "retryable_rate_limit|429|0|"),
  ]
  for entry in cases {
    let (headers, prefix) = entry
    let seen : Array[@local.HttpRequest] = []
    let provider = provider_with_response(
      test_config(test_base_url()),
      seen,
      @local.HttpResponse::make(429, headers, ""),
    )
    assert_starts_with(expect_provider_error(provider, test_request()), prefix)
  }
}

///|
test "transport failures keep the platform/local classification" {
  let timeout_seen : Array[@local.HttpRequest] = []
  let timeout = provider_with_error(
    test_config(test_base_url()),
    timeout_seen,
    @local.HttpError::Timeout(30000),
  )
  let timeout_message = expect_provider_error(timeout, test_request())
  assert_true(
    timeout_message == @local.HttpError::Timeout(30000).provider_message(),
    msg="timeout must reuse HttpError::provider_message",
  )
  assert_starts_with(timeout_message, "retryable_timeout|0|0|")
  assert_redacted(timeout_message)
  let transport_seen : Array[@local.HttpRequest] = []
  let transport = provider_with_error(
    test_config(test_base_url()),
    transport_seen,
    @local.HttpError::Transport("connection refused"),
  )
  let transport_message = expect_provider_error(transport, test_request())
  assert_true(
    transport_message ==
    "fatal_transport|0|0|transport error: connection refused",
    msg="locked transport encoding: " + transport_message,
  )
  let tls_seen : Array[@local.HttpRequest] = []
  let tls = provider_with_error(
    test_config(test_base_url()),
    tls_seen,
    @local.HttpError::Tls("certificate verify failed"),
  )
  assert_starts_with(
    expect_provider_error(tls, test_request()),
    "fatal_transport|0|0|",
  )
}

///|
test "cancelled transport errors map to SpiError::Cancelled" {
  let seen : Array[@local.HttpRequest] = []
  let provider = provider_with_error(
    test_config(test_base_url()),
    seen,
    @local.HttpError::Cancelled,
  )
  match run_complete(provider, test_request()) {
    Err(@spi.SpiError::Cancelled) => ()
    Ok(_) => abort("cancelled transport must not produce a response")
    Err(other) => abort("expected SpiError::Cancelled, got: " + other.message())
  }
}

// ---------------------------------------------------------------------------
// Cancellation semantics
// ---------------------------------------------------------------------------

///|
test "an already-cancelled token never performs a request" {
  let seen : Array[@local.HttpRequest] = []
  let provider = provider_with_response(
    test_config(test_base_url()),
    seen,
    json_response(200, success_body("ok", "stop")),
  )
  let token = @spi.FakeCancellationToken::make()
  token.cancel()
  match provider.complete(test_request(), token) {
    Err(@spi.SpiError::Cancelled) => ()
    Ok(_) => abort("a cancelled token must not produce a response")
    Err(other) => abort("expected SpiError::Cancelled, got: " + other.message())
  }
  assert_true(seen.length() == 0, msg="no HTTP attempt before cancellation")
}

///|
test "in-flight cancellation predicate is wired to the live token" {
  let seen : Array[@local.HttpRequest] = []
  let token = @spi.FakeCancellationToken::make()
  let provider = OpenAiProvider::make_with_transport(
    test_config(test_base_url()),
    fn(
      network : @local.NetworkConfig,
      request : @local.HttpRequest,
      is_cancelled : (() -> Bool)?,
    ) -> Result[@local.HttpResponse, @local.HttpError] {
      seen.push(request)
      // The unified seam receives the trusted network configuration explicitly.
      if network.base_url() != test_base_url() {
        abort("the transport must receive the configured NetworkConfig")
      }
      // Simulate the caller cancelling while the exchange is in flight.
      token.cancel()
      match is_cancelled {
        Some(predicate) =>
          if predicate() {
            Err(@local.HttpError::Cancelled)
          } else {
            abort("the transport predicate must observe the live token")
          }
        None => abort("the adapter must pass a cancellation predicate")
      }
    },
  )
  match provider.complete(test_request(), token) {
    Err(@spi.SpiError::Cancelled) => ()
    Ok(_) => abort("in-flight cancellation must map to SpiError::Cancelled")
    Err(other) => abort("expected SpiError::Cancelled, got: " + other.message())
  }
  assert_true(seen.length() == 1, msg="exactly one HTTP attempt")
}

// ---------------------------------------------------------------------------
// SPI wiring
// ---------------------------------------------------------------------------

///|
fn[T : @spi.ModelProvider] complete_via_trait(
  provider : T,
  request : @spi.ModelRequest,
  cancel : @spi.FakeCancellationToken,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  provider.complete(request, cancel)
}

///|
test "ModelProvider impl delegates to the inherent adapter" {
  let seen : Array[@local.HttpRequest] = []
  let provider = provider_with_response(
    test_config(test_base_url()),
    seen,
    json_response(200, success_body("trait hello", "stop")),
  )
  let token = @spi.FakeCancellationToken::make()
  match complete_via_trait(provider, test_request(), token) {
    Ok(response) =>
      assert_true(response.text() == "trait hello", msg="trait response text")
    Err(error) => abort("trait completion failed: " + error.message())
  }
}
