// Whitebox L0 tests for the Anthropic Messages API adapter.
//
// Why whitebox: the adapter's transport seam is a private field (the frozen
// public SPI is only `ModelProvider` + `AnthropicProvider::new`), so the fake
// transport is injected through the private `AnthropicProvider::new_with_transport`.
// No test opens a socket or calls a real provider: every "HTTP" exchange is a
// canned `@local.HttpResponse` / `@local.HttpError`, and the synchronous
// `send_http` is never reached (real TCP evidence lives in
// `platform/local/http_wbtest.mbt`). The adapter runs from plain `test` blocks
// only -- never from an `async test` context.
//
// Covered contract: request body mapping (system join, mandatory max_tokens,
// message filtering, Tool -> user text, temperature), response parsing (text
// block concatenation, full stop_reason table, usage/estimated), error
// classification (429/5xx/401/403/400/422/408/501 plus transport errors),
// cancellation, and credential redaction.

// ---------------------------------------------------------------------------
// Fixtures and helpers
// ---------------------------------------------------------------------------

///|
fn wbt_network(base_url? : String) -> @local.NetworkConfig raise {
  let url = base_url.unwrap_or("https://api.anthropic.com")
  match @local.NetworkConfig::new(url) {
    Ok(network) => network
    Err(error) => fail("unexpected network config error: " + error.message())
  }
}

///|
fn wbt_capabilities() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 180000,
    max_output_tokens: 8192,
    context_window: 200000,
    supports_tools: true,
    supports_structured_output: true,
  }
}

///|
fn wbt_config_with(
  network : @local.NetworkConfig,
  api_key : String?,
  capabilities : @spi.ModelCapabilities,
) -> AnthropicConfig {
  AnthropicConfig::make(network, api_key, None, capabilities)
}

///|
fn wbt_config(api_key? : String) -> AnthropicConfig raise {
  wbt_config_with(wbt_network(), api_key, wbt_capabilities())
}

///|
fn wbt_transport(
  requests : Array[@local.HttpRequest],
  response : Result[@local.HttpResponse, @local.HttpError],
) -> (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
  @local.HttpResponse,
  @local.HttpError,
] {
  fn(
    _network : @local.NetworkConfig,
    request : @local.HttpRequest,
    _is_cancelled : (() -> Bool)?,
  ) -> Result[@local.HttpResponse, @local.HttpError] {
    requests.push(request)
    response
  }
}

///|
fn wbt_ok_response(
  body : String,
) -> Result[@local.HttpResponse, @local.HttpError] {
  Ok(@local.HttpResponse::make(200, [], body))
}

///|
fn wbt_status_response(
  status : Int32,
  headers : Array[(String, String)],
  body : String,
) -> Result[@local.HttpResponse, @local.HttpError] {
  Ok(@local.HttpResponse::make(status, headers, body))
}

///|
fn wbt_provider(
  config : AnthropicConfig,
  transport : (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
    @local.HttpResponse,
    @local.HttpError,
  ],
) -> AnthropicProvider raise {
  match AnthropicProvider::new_with_transport(config, transport) {
    Ok(provider) => provider
    Err(error) =>
      fail("unexpected provider construction error: " + error.message())
  }
}

///|
fn wbt_message(role : @spi.MessageRole, content : String) -> @spi.Message raise {
  match @spi.Message::make(role, content, None) {
    Ok(message) => message
    Err(error) => fail("unexpected message error: " + error.message())
  }
}

///|
fn wbt_request(
  messages : Array[@spi.Message],
  model? : String,
  max_output_tokens? : Int32,
  temperature? : Double,
  schema? : String,
  language? : String,
  revision? : String,
) -> @spi.ModelRequest raise {
  match
    @spi.ModelRequest::make(
      "req-1",
      model.unwrap_or("claude-3-5-sonnet-20241022"),
      revision,
      schema,
      language,
      temperature,
      max_output_tokens,
      messages,
    ) {
    Ok(request) => request
    Err(error) => fail("unexpected request error: " + error.message())
  }
}

///|
fn wbt_user_request() -> @spi.ModelRequest raise {
  wbt_request([wbt_message(@spi.MessageRole::User, "Hello")])
}

///|
fn wbt_complete(
  provider : AnthropicProvider,
  request : @spi.ModelRequest,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  @spi.ModelProvider::complete(
    provider,
    request,
    @spi.FakeCancellationToken::make(),
  )
}

///|
fn wbt_text_block(text : String) -> @json.Json {
  @json.Json::object({
    "type": @json.Json::string("text"),
    "text": @json.Json::string(text),
  })
}

///|
fn wbt_expect_ok(
  response : Result[@spi.ModelResponse, @spi.SpiError],
) -> Unit raise {
  match response {
    Ok(_) => ()
    Err(error) => fail("unexpected completion error: " + error.message())
  }
}

///|
fn wbt_tool_block() -> @json.Json {
  @json.Json::object({
    "type": @json.Json::string("tool_use"),
    "id": @json.Json::string("toolu_test"),
    "name": @json.Json::string("lookup"),
    "input": @json.Json::object(Map([])),
  })
}

///|
fn wbt_message_body(
  content : Array[@json.Json],
  stop_reason? : String,
  usage? : (Int32, Int32),
) -> String {
  let fields : Map[String, @json.Json] = Map([])
  fields["id"] = @json.Json::string("msg_test")
  fields["type"] = @json.Json::string("message")
  fields["role"] = @json.Json::string("assistant")
  fields["content"] = @json.Json::array(content)
  fields["stop_reason"] = @json.Json::string(stop_reason.unwrap_or("end_turn"))
  match usage {
    Some((input, output)) => {
      let usage_fields : Map[String, @json.Json] = Map([])
      usage_fields["input_tokens"] = @json.Json::number(input.to_double())
      usage_fields["output_tokens"] = @json.Json::number(output.to_double())
      fields["usage"] = @json.Json::object(usage_fields)
    }
    None => ()
  }
  @json.Json::object(fields).stringify()
}

///|
fn wbt_simple_body(text : String) -> String {
  wbt_message_body([wbt_text_block(text)], usage=(10, 5))
}

///|
fn wbt_body_json(request : @local.HttpRequest) -> @json.Json raise {
  match request.body() {
    Some(body) =>
      @json.parse(body) catch {
        _ => fail("request body is not valid JSON")
      }
    None => fail("request has no body")
  }
}

///|
fn wbt_object(json : @json.Json) -> Map[String, @json.Json] raise {
  match json {
    @json.Json::Object(fields) => fields
    _ => fail("expected a JSON object")
  }
}

///|
fn wbt_string_field(
  fields : Map[String, @json.Json],
  key : String,
) -> String raise {
  match fields.get(key) {
    Some(@json.Json::String(value)) => value
    _ => fail("expected a JSON string field: " + key)
  }
}

///|
fn wbt_int_field(fields : Map[String, @json.Json], key : String) -> Int32 raise {
  match fields.get(key) {
    Some(@json.Json::Number(value, ..)) => value.to_int()
    _ => fail("expected a JSON number field: " + key)
  }
}

///|
fn wbt_number_field(
  fields : Map[String, @json.Json],
  key : String,
) -> Double raise {
  match fields.get(key) {
    Some(@json.Json::Number(value, ..)) => value
    _ => fail("expected a JSON number field: " + key)
  }
}

///|
fn wbt_array_field(
  fields : Map[String, @json.Json],
  key : String,
) -> Array[@json.Json] raise {
  match fields.get(key) {
    Some(@json.Json::Array(items)) => items
    _ => fail("expected a JSON array field: " + key)
  }
}

///|
fn wbt_assert_wire_message(
  item : @json.Json,
  role : String,
  content : String,
) -> Unit raise {
  let fields = match item {
    @json.Json::Object(fields) => fields
    _ => fail("expected a JSON object message")
  }
  assert_true(wbt_string_field(fields, "role") == role, msg="wire message role")
  assert_true(
    wbt_string_field(fields, "content") == content,
    msg="wire message content",
  )
}

///|
fn wbt_header(request : @local.HttpRequest, name : String) -> String? {
  for entry in request.headers() {
    let (key, value) = entry
    if key.equal_ignore_ascii_case(name) {
      return Some(value)
    }
  }
  None
}

///|
fn wbt_segments(text : String) -> Array[String] {
  let out : Array[String] = []
  for piece in text.split("|") {
    out.push(piece.to_owned())
  }
  out
}

///|
fn wbt_failure_segments(error : @spi.SpiError) -> Array[String] raise {
  match error {
    @spi.SpiError::Provider(message) => wbt_segments(message)
    _ => fail("expected SpiError::Provider, got: " + error.message())
  }
}

///|
fn wbt_assert_provider_class(
  error : @spi.SpiError,
  expected_class : String,
  expected_status : Int32,
  expected_retry_after_ms : Int32,
) -> Unit raise {
  let segments = wbt_failure_segments(error)
  assert_true(
    segments.length() >= 4,
    msg="encoded provider failure must have four segments",
  )
  assert_true(
    segments[0] == expected_class,
    msg="class segment: " + segments[0],
  )
  assert_true(
    segments[1] == expected_status.to_string(),
    msg="status segment: " + segments[1],
  )
  assert_true(
    segments[2] == expected_retry_after_ms.to_string(),
    msg="retry-after segment: " + segments[2],
  )
  assert_true(
    segments[3].length() > 0,
    msg="detail must be a non-empty summary",
  )
}

// ---------------------------------------------------------------------------
// Request mapping
// ---------------------------------------------------------------------------

///|
test "request maps system, messages and mandatory fields exactly" {
  let requests : Array[@local.HttpRequest] = []
  let provider = wbt_provider(
    wbt_config(api_key="sk-ant-test"),
    wbt_transport(requests, wbt_ok_response(wbt_simple_body("Hello"))),
  )
  let messages = [
    wbt_message(@spi.MessageRole::System, "You are a wiki writer."),
    wbt_message(@spi.MessageRole::System, "Answer with strict JSON."),
    wbt_message(@spi.MessageRole::User, "Hello"),
    wbt_message(@spi.MessageRole::Assistant, "Hi there"),
    wbt_message(@spi.MessageRole::Tool, "tool output"),
    wbt_message(@spi.MessageRole::User, "Next"),
  ]
  let response = wbt_complete(
    provider,
    wbt_request(
      messages,
      max_output_tokens=256,
      temperature=0.7,
      schema="{\"type\":\"object\"}",
      language="zh",
      revision="rev-1",
    ),
  )
  let model_response = match response {
    Ok(model_response) => model_response
    Err(error) => fail("unexpected completion error: " + error.message())
  }
  assert_true(model_response.text() == "Hello", msg="response text")
  assert_true(requests.length() == 1, msg="exactly one transport exchange")
  let request = requests[0]
  assert_true(
    request.http_method() == @local.HttpMethod::Post,
    msg="POST request",
  )
  assert_true(
    request.url() == "https://api.anthropic.com/v1/messages",
    msg="messages endpoint",
  )
  match wbt_header(request, "x-api-key") {
    Some(value) =>
      assert_true(value == "sk-ant-test", msg="in-memory api key header")
    None => fail("missing x-api-key header")
  }
  match wbt_header(request, "anthropic-version") {
    Some(value) =>
      assert_true(value == "2023-06-01", msg="frozen API version header")
    None => fail("missing anthropic-version header")
  }
  match wbt_header(request, "content-type") {
    Some(value) => assert_true(value == "application/json", msg="content type")
    None => fail("missing content-type header")
  }
  let fields = wbt_object(wbt_body_json(request))
  assert_true(
    wbt_string_field(fields, "model") == "claude-3-5-sonnet-20241022",
    msg="model from the request",
  )
  assert_true(
    wbt_int_field(fields, "max_tokens") == 256,
    msg="request max_output_tokens wins over the capability default",
  )
  assert_true(
    wbt_string_field(fields, "system") ==
    "You are a wiki writer.\n\nAnswer with strict JSON.",
    msg="system messages joined with a blank line",
  )
  let wire_messages = wbt_array_field(fields, "messages")
  assert_true(
    wire_messages.length() == 4,
    msg="system messages are not on the wire",
  )
  wbt_assert_wire_message(wire_messages[0], "user", "Hello")
  wbt_assert_wire_message(wire_messages[1], "assistant", "Hi there")
  // Tool-role messages are mapped to user text (documented mapping).
  wbt_assert_wire_message(wire_messages[2], "user", "tool output")
  wbt_assert_wire_message(wire_messages[3], "user", "Next")
  assert_true(
    wbt_number_field(fields, "temperature") == 0.7,
    msg="temperature is sent when present",
  )
  // schema/revision/language are SPI metadata, never part of the wire body.
  assert_true(fields.get("schema") is None, msg="schema is not on the wire")
  assert_true(fields.get("revision") is None, msg="revision is not on the wire")
  assert_true(fields.get("language") is None, msg="language is not on the wire")
}

///|
test "max_tokens falls back to the configured capability default" {
  let requests : Array[@local.HttpRequest] = []
  let provider = wbt_provider(
    wbt_config(),
    wbt_transport(requests, wbt_ok_response(wbt_simple_body("Hi"))),
  )
  let response = wbt_complete(provider, wbt_user_request())
  wbt_expect_ok(response)
  assert_true(requests.length() == 1, msg="one exchange")
  let fields = wbt_object(wbt_body_json(requests[0]))
  assert_true(
    wbt_int_field(fields, "max_tokens") == 8192,
    msg="capability default max_tokens",
  )
  assert_true(
    fields.get("temperature") is None,
    msg="temperature omitted when absent",
  )
  assert_true(fields.get("system") is None, msg="system omitted when absent")
}

///|
test "non-positive request max_tokens is rejected before the transport" {
  let requests : Array[@local.HttpRequest] = []
  let provider = wbt_provider(
    wbt_config(),
    wbt_transport(requests, wbt_ok_response(wbt_simple_body("Hi"))),
  )
  match
    wbt_complete(
      provider,
      wbt_request(
        [wbt_message(@spi.MessageRole::User, "x")],
        max_output_tokens=0,
      ),
    ) {
    Ok(_) => fail("expected InvalidArgument for max_output_tokens = 0")
    Err(error) =>
      match error {
        @spi.SpiError::InvalidArgument(_) => ()
        _ => fail("expected InvalidArgument, got: " + error.message())
      }
  }
  assert_true(
    requests.length() == 0,
    msg="no network exchange for an invalid request",
  )
}

///|
test "missing max_tokens with a zero capability default is rejected" {
  let requests : Array[@local.HttpRequest] = []
  let capabilities = @spi.ModelCapabilities::{
    max_input_tokens: 1000,
    max_output_tokens: 0,
    context_window: 1000,
    supports_tools: false,
    supports_structured_output: false,
  }
  let provider = wbt_provider(
    wbt_config_with(wbt_network(), None, capabilities),
    wbt_transport(requests, wbt_ok_response(wbt_simple_body("Hi"))),
  )
  match wbt_complete(provider, wbt_user_request()) {
    Ok(_) => fail("expected InvalidArgument when no max_tokens is available")
    Err(error) =>
      match error {
        @spi.SpiError::InvalidArgument(_) => ()
        _ => fail("expected InvalidArgument, got: " + error.message())
      }
  }
  assert_true(
    requests.length() == 0,
    msg="no network exchange for an invalid request",
  )
}

///|
test "request with only system messages is rejected" {
  let requests : Array[@local.HttpRequest] = []
  let provider = wbt_provider(
    wbt_config(),
    wbt_transport(requests, wbt_ok_response(wbt_simple_body("Hi"))),
  )
  match
    wbt_complete(
      provider,
      wbt_request([wbt_message(@spi.MessageRole::System, "system only")]),
    ) {
    Ok(_) => fail("expected InvalidArgument for a system-only request")
    Err(error) =>
      match error {
        @spi.SpiError::InvalidArgument(_) => ()
        _ => fail("expected InvalidArgument, got: " + error.message())
      }
  }
  assert_true(
    requests.length() == 0,
    msg="no network exchange for an invalid request",
  )
}

///|
test "path-prefixed base url and trailing slash are normalised" {
  let requests : Array[@local.HttpRequest] = []
  let provider = wbt_provider(
    wbt_config_with(
      wbt_network(base_url="https://gateway.example.com/anthropic/"),
      None,
      wbt_capabilities(),
    ),
    wbt_transport(requests, wbt_ok_response(wbt_simple_body("Hi"))),
  )
  wbt_expect_ok(wbt_complete(provider, wbt_user_request()))
  assert_true(requests.length() == 1, msg="one exchange")
  assert_true(
    requests[0].url() == "https://gateway.example.com/anthropic/v1/messages",
    msg="base path prefix is preserved",
  )
}

///|
test "no api key configured sends no x-api-key header" {
  let requests : Array[@local.HttpRequest] = []
  let provider = wbt_provider(
    wbt_config(),
    wbt_transport(requests, wbt_ok_response(wbt_simple_body("Hi"))),
  )
  wbt_expect_ok(wbt_complete(provider, wbt_user_request()))
  assert_true(requests.length() == 1, msg="one exchange")
  assert_true(
    wbt_header(requests[0], "x-api-key") is None,
    msg="no credential header without a configured key",
  )
}

///|
test "capabilities echo trusted limits but never claim unsupported features" {
  let requests : Array[@local.HttpRequest] = []
  let provider = wbt_provider(
    wbt_config(),
    wbt_transport(requests, wbt_ok_response(wbt_simple_body("Hi"))),
  )
  let capabilities = @spi.ModelProvider::capabilities(provider)
  assert_true(capabilities.context_window == 200000, msg="context window")
  assert_true(capabilities.max_input_tokens == 180000, msg="max input")
  assert_true(capabilities.max_output_tokens == 8192, msg="max output")
  assert_true(
    !capabilities.supports_structured_output,
    msg="no native JSON mode",
  )
  assert_true(
    !capabilities.supports_tools,
    msg="no tool definitions on the wire",
  )
}

// ---------------------------------------------------------------------------
// Response parsing
// ---------------------------------------------------------------------------

///|
test "response concatenates text blocks, ignores tool blocks and maps usage" {
  let requests : Array[@local.HttpRequest] = []
  let body = wbt_message_body(
    [wbt_text_block("Hello "), wbt_tool_block(), wbt_text_block("world")],
    stop_reason="end_turn",
    usage=(10, 5),
  )
  let provider = wbt_provider(
    wbt_config(),
    wbt_transport(requests, wbt_ok_response(body)),
  )
  let model_response = match wbt_complete(provider, wbt_user_request()) {
    Ok(model_response) => model_response
    Err(error) => fail("unexpected completion error: " + error.message())
  }
  assert_true(
    model_response.text() == "Hello world",
    msg="text blocks concatenated",
  )
  assert_true(
    model_response.finish_reason() == @spi.FinishReason::Stop,
    msg="end_turn maps to Stop",
  )
  assert_true(!model_response.usage_estimated(), msg="reported usage is exact")
  let usage = model_response.usage()
  assert_true(usage.input_tokens() == 10, msg="input tokens")
  assert_true(usage.output_tokens() == 5, msg="output tokens")
  assert_true(usage.total_tokens() == 15, msg="total is input + output")
}

///|
test "stop_reason table maps every documented value" {
  let cases : Array[(String, @spi.FinishReason)] = [
    ("end_turn", @spi.FinishReason::Stop),
    ("stop_sequence", @spi.FinishReason::Stop),
    ("max_tokens", @spi.FinishReason::Length),
    ("tool_use", @spi.FinishReason::ToolCalls),
    ("refusal", @spi.FinishReason::ContentFilter),
    ("pause_turn", @spi.FinishReason::Other("pause_turn")),
  ]
  for case in cases {
    let (reason, expected) = case
    let requests : Array[@local.HttpRequest] = []
    let body = wbt_message_body(
      [wbt_text_block("x")],
      stop_reason=reason,
      usage=(1, 1),
    )
    let provider = wbt_provider(
      wbt_config(),
      wbt_transport(requests, wbt_ok_response(body)),
    )
    let model_response = match wbt_complete(provider, wbt_user_request()) {
      Ok(model_response) => model_response
      Err(error) => fail("unexpected completion error: " + error.message())
    }
    assert_true(
      model_response.finish_reason() == expected,
      msg="finish reason for " + reason,
    )
  }
}

///|
test "missing usage marks the response usage as estimated" {
  let requests : Array[@local.HttpRequest] = []
  let body = wbt_message_body([wbt_text_block("x")], stop_reason="end_turn")
  let provider = wbt_provider(
    wbt_config(),
    wbt_transport(requests, wbt_ok_response(body)),
  )
  let model_response = match wbt_complete(provider, wbt_user_request()) {
    Ok(model_response) => model_response
    Err(error) => fail("unexpected completion error: " + error.message())
  }
  assert_true(model_response.usage_estimated(), msg="usage is estimated")
  let usage = model_response.usage()
  assert_true(usage.input_tokens() == 0, msg="zero input estimate")
  assert_true(usage.output_tokens() == 0, msg="zero output estimate")
  assert_true(usage.total_tokens() == 0, msg="zero total estimate")
}

///|
test "partial or malformed usage marks the response usage as estimated" {
  let cases : Array[(String, Int32, Int32)] = [
    // only input_tokens present
    (
      "{\"content\":[{\"type\":\"text\",\"text\":\"x\"}],\"stop_reason\":\"end_turn\",\"usage\":{\"input_tokens\":7}}",
      7, 0,
    ),
    // fractional counter is not a valid token count
    (
      "{\"content\":[{\"type\":\"text\",\"text\":\"x\"}],\"stop_reason\":\"end_turn\",\"usage\":{\"input_tokens\":1.5,\"output_tokens\":2}}",
      0, 2,
    ),
  ]
  for case in cases {
    let (body, expected_input, expected_output) = case
    let requests : Array[@local.HttpRequest] = []
    let provider = wbt_provider(
      wbt_config(),
      wbt_transport(requests, wbt_ok_response(body)),
    )
    let model_response = match wbt_complete(provider, wbt_user_request()) {
      Ok(model_response) => model_response
      Err(error) => fail("unexpected completion error: " + error.message())
    }
    assert_true(model_response.usage_estimated(), msg="usage is estimated")
    let usage = model_response.usage()
    assert_true(
      usage.input_tokens() == expected_input,
      msg="available input count",
    )
    assert_true(
      usage.output_tokens() == expected_output,
      msg="available output count",
    )
  }
}

///|
test "missing stop_reason maps to Other without failing" {
  let requests : Array[@local.HttpRequest] = []
  let body = "{\"content\":[{\"type\":\"text\",\"text\":\"x\"}],\"usage\":{\"input_tokens\":1,\"output_tokens\":1}}"
  let provider = wbt_provider(
    wbt_config(),
    wbt_transport(requests, wbt_ok_response(body)),
  )
  let model_response = match wbt_complete(provider, wbt_user_request()) {
    Ok(model_response) => model_response
    Err(error) => fail("unexpected completion error: " + error.message())
  }
  assert_true(
    model_response.finish_reason() == @spi.FinishReason::Other(""),
    msg="missing stop_reason is an Other finish reason",
  )
}

// ---------------------------------------------------------------------------
// Malformed success responses -> fatal_protocol
// ---------------------------------------------------------------------------

///|
test "malformed success responses map to fatal_protocol" {
  let cases : Array[String] = [
    // not JSON at all
    "not json",
    // JSON but not an object
     "[]",
    // object without content
     "{}",
    // content is not an array
     "{\"content\":\"text\"}",
    // content block is not an object
     "{\"content\":[42]}",
    // text block without a text string
     "{\"content\":[{\"type\":\"text\"}]}",
    // stop_reason is not a string
     "{\"content\":[{\"type\":\"text\",\"text\":\"x\"}],\"stop_reason\":7}",
  ]
  for body in cases {
    let requests : Array[@local.HttpRequest] = []
    let provider = wbt_provider(
      wbt_config(),
      wbt_transport(requests, wbt_ok_response(body)),
    )
    match wbt_complete(provider, wbt_user_request()) {
      Ok(_) => fail("expected a fatal_protocol failure for body: " + body)
      Err(error) => wbt_assert_provider_class(error, "fatal_protocol", 200, 0)
    }
  }
}

// ---------------------------------------------------------------------------
// Error classification
// ---------------------------------------------------------------------------

///|
test "non 2xx statuses map to frozen retry classes with status and retry-after" {
  let cases : Array[(Int32, String, Bool)] = [
    (400, "fatal_request", false),
    (401, "fatal_auth", false),
    (403, "fatal_auth", false),
    (422, "fatal_request", false),
    (408, "retryable_timeout", false),
    (429, "retryable_rate_limit", true),
    (500, "retryable_server", false),
    (503, "retryable_server", false),
    (529, "retryable_server", false),
    (501, "fatal_protocol", false),
  ]
  for case in cases {
    let (status, expected_class, has_retry_after) = case
    let headers : Array[(String, String)] = if has_retry_after {
      [("retry-after", "2")]
    } else {
      []
    }
    let requests : Array[@local.HttpRequest] = []
    let error_body = "{\"type\":\"error\",\"error\":{\"message\":\"sk-ant-secret\"}}"
    let provider = wbt_provider(
      wbt_config(),
      wbt_transport(requests, wbt_status_response(status, headers, error_body)),
    )
    match wbt_complete(provider, wbt_user_request()) {
      Ok(_) => fail("expected an error for HTTP status " + status.to_string())
      Err(error) => {
        let expected_retry_after = if has_retry_after { 2000 } else { 0 }
        wbt_assert_provider_class(
          error, expected_class, status, expected_retry_after,
        )
        let segments = wbt_failure_segments(error)
        assert_true(
          !segments[3].contains("sk-ant-secret"),
          msg="error detail must not echo the response body",
        )
        assert_true(requests.length() == 1, msg="one attempt, no retry")
      }
    }
  }
}

///|
test "transport errors map to frozen retry classes" {
  let cases : Array[(@local.HttpError, String)] = [
    (@local.Timeout(30000), "retryable_timeout"),
    (@local.Transport("connection refused"), "fatal_transport"),
    (@local.Tls("handshake failed"), "fatal_transport"),
    (@local.Protocol("malformed headers"), "fatal_protocol"),
    (@local.InvalidConfig("bad base url"), "fatal_config"),
    (@local.BodyRead("truncated"), "fatal_transport"),
  ]
  for case in cases {
    let (transport_error, expected_class) = case
    let requests : Array[@local.HttpRequest] = []
    let provider = wbt_provider(
      wbt_config(),
      wbt_transport(requests, Err(transport_error)),
    )
    match wbt_complete(provider, wbt_user_request()) {
      Ok(_) => fail("expected a provider failure from the transport error")
      Err(error) => {
        wbt_assert_provider_class(error, expected_class, 0, 0)
        assert_true(requests.length() == 1, msg="one attempt, no retry")
      }
    }
  }
}

///|
test "http cancellation maps to SpiError::Cancelled" {
  let requests : Array[@local.HttpRequest] = []
  let provider = wbt_provider(
    wbt_config(),
    wbt_transport(requests, Err(@local.HttpError::Cancelled)),
  )
  match wbt_complete(provider, wbt_user_request()) {
    Err(@spi.SpiError::Cancelled) => assert_true(true, msg="cancelled")
    Err(error) => fail("expected Cancelled, got: " + error.message())
    Ok(_) => fail("expected Cancelled, got a response")
  }
  assert_true(
    requests.length() == 1,
    msg="the transport exchange was attempted",
  )
}

///|
test "cancelled token short-circuits before building or sending a request" {
  let requests : Array[@local.HttpRequest] = []
  let provider = wbt_provider(
    wbt_config(api_key="sk-ant-test"),
    wbt_transport(requests, wbt_ok_response(wbt_simple_body("Hi"))),
  )
  let token = @spi.FakeCancellationToken::make()
  token.cancel()
  match @spi.ModelProvider::complete(provider, wbt_user_request(), token) {
    Err(@spi.SpiError::Cancelled) => assert_true(true, msg="cancelled")
    Err(error) => fail("expected Cancelled, got: " + error.message())
    Ok(_) => fail("expected Cancelled, got a response")
  }
  assert_true(
    requests.length() == 0,
    msg="no network exchange after cancellation",
  )
}

///|
test "in-flight cancellation is forwarded to the transport as a live predicate" {
  // The seam receives the trusted network explicitly and a live cancellation
  // predicate (not a snapshot), so `send_http` can abort a request in flight.
  let requests : Array[@local.HttpRequest] = []
  let networks : Array[String] = []
  let predicate_seen : Array[Bool] = []
  let token = @spi.FakeCancellationToken::make()
  let provider = match
    AnthropicProvider::new_with_transport(wbt_config(api_key="sk-ant-test"), fn(
      network : @local.NetworkConfig,
      request : @local.HttpRequest,
      is_cancelled : (() -> Bool)?,
    ) -> Result[@local.HttpResponse, @local.HttpError] {
      networks.push(network.base_url())
      requests.push(request)
      // Simulate the caller cancelling while the exchange is in flight.
      token.cancel()
      match is_cancelled {
        Some(predicate) => {
          predicate_seen.push(predicate())
          Err(@local.HttpError::Cancelled)
        }
        None => {
          predicate_seen.push(false)
          Err(@local.HttpError::Transport("cancellation predicate missing"))
        }
      }
    }) {
    Ok(provider) => provider
    Err(error) =>
      fail("unexpected provider construction error: " + error.message())
  }
  match @spi.ModelProvider::complete(provider, wbt_user_request(), token) {
    Err(@spi.SpiError::Cancelled) => assert_true(true, msg="cancelled")
    Err(error) => fail("expected Cancelled, got: " + error.message())
    Ok(_) => fail("expected Cancelled, got a response")
  }
  assert_true(requests.length() == 1, msg="one in-flight exchange")
  assert_true(
    networks.length() == 1 && networks[0] == "https://api.anthropic.com",
    msg="the seam receives the configured network",
  )
  assert_true(
    predicate_seen.length() == 1 && predicate_seen[0],
    msg="the forwarded predicate observes the live token",
  )
}

// ---------------------------------------------------------------------------
// Configuration validation and credential redaction
// ---------------------------------------------------------------------------

///|
test "config exposes only api key presence, never the key value" {
  // The public `.mbti` has no `api_key -> String?` getter (redline: a readable
  // credential accessor). Presence is the only thing callers can observe.
  assert_true(!wbt_config().has_api_key(), msg="no key configured")
  assert_true(
    wbt_config(api_key="sk-ant-test").has_api_key(),
    msg="key configured",
  )
  assert_true(
    wbt_config_with(wbt_network(), Some(""), wbt_capabilities()).has_api_key(),
    msg="even an empty string counts as configured presence",
  )
}

///|
test "new rejects an explicitly empty api key" {
  match AnthropicProvider::new(wbt_config(api_key="")) {
    Ok(_) => fail("expected InvalidArgument for an empty api key")
    Err(error) =>
      match error {
        @spi.SpiError::InvalidArgument(_) =>
          assert_true(true, msg="invalid argument")
        _ => fail("expected InvalidArgument, got: " + error.message())
      }
  }
}

///|
test "new rejects negative capability limits" {
  let capabilities = @spi.ModelCapabilities::{
    max_input_tokens: 1000,
    max_output_tokens: -1,
    context_window: 1000,
    supports_tools: false,
    supports_structured_output: false,
  }
  match
    AnthropicProvider::new(wbt_config_with(wbt_network(), None, capabilities)) {
    Ok(_) => fail("expected InvalidArgument for negative capability limits")
    Err(error) =>
      match error {
        @spi.SpiError::InvalidArgument(_) =>
          assert_true(true, msg="invalid argument")
        _ => fail("expected InvalidArgument, got: " + error.message())
      }
  }
}

///|
test "credentials never appear in errors or request descriptions" {
  let secret = "sk-ant-secret-value-123"
  // 401 path: the server echoes the key, the adapter must not.
  let requests : Array[@local.HttpRequest] = []
  let provider = wbt_provider(
    wbt_config(api_key=secret),
    wbt_transport(
      requests,
      wbt_status_response(
        401,
        [],
        "{\"error\":{\"message\":\"invalid key sk-ant-secret-value-123\"}}",
      ),
    ),
  )
  match wbt_complete(provider, wbt_user_request()) {
    Ok(_) => fail("expected an auth failure")
    Err(error) => {
      assert_true(
        !error.message().contains(secret),
        msg="error message must not contain the api key",
      )
      let segments = wbt_failure_segments(error)
      assert_true(
        !segments[3].contains(secret),
        msg="error detail must not contain the api key",
      )
      wbt_assert_provider_class(error, "fatal_auth", 401, 0)
    }
  }
  assert_true(requests.length() == 1, msg="one exchange")
  let describe = requests[0].describe()
  assert_true(
    !describe.contains(secret),
    msg="HttpRequest::describe must not render header values",
  )
  match requests[0].body() {
    Some(body) =>
      assert_true(
        !body.contains(secret),
        msg="the request body must not contain the api key",
      )
    None => fail("request has no body")
  }
  // Malformed 2xx body: the body content must not be echoed into the error.
  let leak_requests : Array[@local.HttpRequest] = []
  let leak_provider = wbt_provider(
    wbt_config(api_key=secret),
    wbt_transport(
      leak_requests,
      wbt_ok_response("{\"leak\":\"sk-ant-secret-value-123\"}"),
    ),
  )
  match wbt_complete(leak_provider, wbt_user_request()) {
    Ok(_) => fail("expected a fatal_protocol failure")
    Err(error) => {
      let segments = wbt_failure_segments(error)
      assert_true(
        !segments[3].contains(secret),
        msg="error detail must not echo the response body secret",
      )
      assert_true(
        !segments[3].contains("leak"),
        msg="error detail must not echo response body fields",
      )
      wbt_assert_provider_class(error, "fatal_protocol", 200, 0)
    }
  }
}
