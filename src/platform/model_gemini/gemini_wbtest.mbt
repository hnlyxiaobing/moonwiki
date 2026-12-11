// Whitebox L0 tests for the Gemini `generateContent` adapter.
//
// Why whitebox: the private single-attempt transport seam is injected with a
// fake that returns a canned `@local.HttpResponse` (or `@local.HttpError`), so
// no socket, DNS or async event loop is ever involved. This keeps the
// synchronous adapter callable from a plain `test` block: an in-process
// loopback server plus a synchronous `send_http` bridge is not allowed in one
// process (the bundled runtime owns one event loop), and real TCP evidence for
// the shared client lives in `platform/local`'s `http_wbtest.mbt`.
//
// Every test is offline and deterministic: 127.0.0.1 / external network / DNS
// are never touched, and request bodies are asserted through `@json.parse`.

// ---------------------------------------------------------------------------
// Fixtures
// ---------------------------------------------------------------------------

///|
fn gemini_test_network(base_url : String) -> @local.NetworkConfig raise {
  match @local.NetworkConfig::new(base_url) {
    Ok(config) => config
    Err(error) => fail("unexpected network config error: " + error.message())
  }
}

///|
fn gemini_test_capabilities() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 1048576,
    max_output_tokens: 8192,
    context_window: 2097152,
    supports_tools: false,
    supports_structured_output: true,
  }
}

///|
fn gemini_test_config(
  base_url : String,
  api_key : String?,
  default_model : String?,
) -> GeminiConfig raise {
  GeminiConfig::make(
    gemini_test_network(base_url),
    api_key,
    default_model,
    gemini_test_capabilities(),
  )
}

///|
fn gemini_test_provider(
  transport : (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
    @local.HttpResponse,
    @local.HttpError,
  ],
  base_url? : String,
  api_key? : String,
  default_model? : String,
) -> GeminiProvider raise {
  let config = gemini_test_config(
    base_url.unwrap_or("https://generativelanguage.googleapis.com"),
    Some(api_key.unwrap_or("test-api-key")),
    default_model,
  )
  match GeminiProvider::new_with_transport(config, transport) {
    Ok(provider) => provider
    Err(error) => fail("unexpected provider config error: " + error.message())
  }
}

///|
fn gemini_fixed_transport(
  requests : Array[@local.HttpRequest],
  response : Result[@local.HttpResponse, @local.HttpError],
) -> (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
  @local.HttpResponse,
  @local.HttpError,
] {
  fn(_network, request, _is_cancelled) {
    requests.push(request)
    response
  }
}

///|
fn gemini_json_response(status : Int32, body : String) -> @local.HttpResponse {
  @local.HttpResponse::make(status, [], body)
}

///|
fn gemini_json_response_with_retry_after(
  status : Int32,
  body : String,
  retry_after_seconds : Int32,
) -> @local.HttpResponse {
  @local.HttpResponse::make(
    status,
    [("retry-after", retry_after_seconds.to_string())],
    body,
  )
}

///|
fn gemini_message(
  role : @spi.MessageRole,
  content : String,
) -> @spi.Message raise {
  match @spi.Message::make(role, content, None) {
    Ok(message) => message
    Err(error) => fail("unexpected message error: " + error.message())
  }
}

///|
fn gemini_request(
  model : String,
  messages : Array[@spi.Message],
  temperature? : Double,
  max_output_tokens? : Int32,
  schema? : String,
  revision? : String,
  language? : String,
) -> @spi.ModelRequest raise {
  match
    @spi.ModelRequest::make(
      "req-gemini-1", model, revision, schema, language, temperature, max_output_tokens,
      messages,
    ) {
    Ok(request) => request
    Err(error) => fail("unexpected request error: " + error.message())
  }
}

///|
fn gemini_response_or_fail(
  result : Result[@spi.ModelResponse, @spi.SpiError],
) -> @spi.ModelResponse raise {
  match result {
    Ok(response) => response
    Err(error) => fail("unexpected provider error: " + error.message())
  }
}

///|
fn gemini_provider_error_or_fail(
  result : Result[@spi.ModelResponse, @spi.SpiError],
) -> String raise {
  match result {
    Ok(response) =>
      fail("expected a provider error, got text: " + response.text())
    Err(@spi.Provider(message)) => message
    Err(error) => fail("unexpected error variant: " + error.message())
  }
}

///|
/// Run one `complete` against a 2xx JSON body and return the parsed response.
fn gemini_complete_body(
  status : Int32,
  body : String,
) -> @spi.ModelResponse raise {
  let requests : Array[@local.HttpRequest] = []
  let provider = gemini_test_provider(
    gemini_fixed_transport(requests, Ok(gemini_json_response(status, body))),
  )
  gemini_response_or_fail(
    provider.complete(
      gemini_request("gemini-1.5-pro", [gemini_message(@spi.User, "hello")]),
      @spi.FakeCancellationToken::make(),
    ),
  )
}

///|
/// Run one `complete` against a non-2xx JSON body and return the encoded
/// `SpiError::Provider` message.
fn gemini_complete_error_body(
  status : Int32,
  body : String,
  retry_after_seconds? : Int32,
) -> String raise {
  let requests : Array[@local.HttpRequest] = []
  let response = match retry_after_seconds {
    Some(seconds) =>
      gemini_json_response_with_retry_after(status, body, seconds)
    None => gemini_json_response(status, body)
  }
  let provider = gemini_test_provider(
    gemini_fixed_transport(requests, Ok(response)),
  )
  gemini_provider_error_or_fail(
    provider.complete(
      gemini_request("gemini-1.5-pro", [gemini_message(@spi.User, "hello")]),
      @spi.FakeCancellationToken::make(),
    ),
  )
}

///|
fn gemini_provider_error_from_transport(
  error : @local.HttpError,
) -> @spi.SpiError raise {
  let requests : Array[@local.HttpRequest] = []
  let provider = gemini_test_provider(
    gemini_fixed_transport(requests, Err(error)),
  )
  match
    provider.complete(
      gemini_request("gemini-1.5-pro", [gemini_message(@spi.User, "hello")]),
      @spi.FakeCancellationToken::make(),
    ) {
    Ok(response) => fail("expected a provider error, got: " + response.text())
    Err(provider_error) => provider_error
  }
}

///|
fn gemini_success_body() -> String {
  "{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"Hel\"},{\"text\":\"lo\"},{\"functionCall\":{\"name\":\"ignored\"}}]},\"finishReason\":\"STOP\"}],\"usageMetadata\":{\"promptTokenCount\":10,\"candidatesTokenCount\":5,\"totalTokenCount\":15}}"
}

// ---------------------------------------------------------------------------
// JSON assertion helpers (they reuse the package's private wire helpers)
// ---------------------------------------------------------------------------

///|
fn gemini_json_field_or_fail(
  value : @json.Json,
  name : String,
) -> @json.Json raise {
  match json_field(value, name) {
    Some(field) => field
    None => fail("missing JSON field: " + name)
  }
}

///|
fn gemini_json_text_or_fail(value : @json.Json, name : String) -> String raise {
  match json_string_field(value, name) {
    Some(text) => text
    None => fail("missing JSON string field: " + name)
  }
}

///|
fn gemini_json_items_or_fail(
  value : @json.Json,
  name : String,
) -> Array[@json.Json] raise {
  match json_array_field(value, name) {
    Some(items) => items
    None => fail("missing JSON array field: " + name)
  }
}

///|
fn gemini_json_number_or_fail(
  value : @json.Json,
  name : String,
) -> Double raise {
  match json_field(value, name) {
    Some(@json.Json::Number(number, ..)) => number
    _ => fail("missing JSON number field: " + name)
  }
}

///|
fn gemini_header_value(request : @local.HttpRequest, name : String) -> String? {
  for entry in request.headers() {
    let (key, value) = entry
    if key.equal_ignore_ascii_case(name) {
      return Some(value)
    }
  }
  None
}

///|
/// Split the frozen provider-failure encoding and rebuild the first three
/// segments plus the trailing separator (`class|status|retry_after|`).
fn gemini_class_prefix(message : String) -> String {
  let parts : Array[StringView] = message.split("|").collect()
  if parts.length() < 3 {
    return "<malformed>"
  }
  parts[0].to_owned() +
  "|" +
  parts[1].to_owned() +
  "|" +
  parts[2].to_owned() +
  "|"
}

///|
fn gemini_body_or_fail(request : @local.HttpRequest) -> String raise {
  match request.body() {
    Some(body) => body
    None => fail("request has no body")
  }
}

// ---------------------------------------------------------------------------
// Configuration
// ---------------------------------------------------------------------------

///|
test "new rejects missing or unusable in-memory api keys" {
  let keys : Array[String?] = [
    None,
    Some(""),
    Some("   "),
    Some("key with spaces"),
    Some("key\tvalue"),
  ]
  for key in keys {
    let config = gemini_test_config(
      "https://generativelanguage.googleapis.com",
      key,
      None,
    )
    match GeminiProvider::new(config) {
      Ok(_) => fail("expected an invalid api_key error")
      Err(@spi.InvalidArgument(message)) =>
        assert_true(message.contains("api_key"), msg=message)
      Err(other) => fail("unexpected error: " + other.message())
    }
  }
}

///|
test "new rejects an unsafe default model" {
  let models = ["", "models/", "a/b", "../escape", "gemini pro", "gemini?x=1"]
  for model in models {
    let config = gemini_test_config(
      "https://generativelanguage.googleapis.com",
      Some("test-api-key"),
      Some(model),
    )
    match GeminiProvider::new(config) {
      Ok(_) => fail("expected an invalid default_model error")
      Err(@spi.InvalidArgument(message)) =>
        assert_true(message.contains("default_model"), msg=message)
      Err(other) => fail("unexpected error: " + other.message())
    }
  }
}

///|
test "new accepts a safe default model and reports no error" {
  let config = gemini_test_config(
    "https://generativelanguage.googleapis.com",
    Some("test-api-key"),
    Some("models/gemini-2.0-flash"),
  )
  match GeminiProvider::new(config) {
    Ok(_) => ()
    Err(error) => fail("unexpected config error: " + error.message())
  }
}

///|
test "capabilities come from trusted configuration, not hard-coded values" {
  let config = GeminiConfig::make(
    gemini_test_network("https://generativelanguage.googleapis.com"),
    Some("test-api-key"),
    None,
    @spi.ModelCapabilities::{
      max_input_tokens: 111,
      max_output_tokens: 222,
      context_window: 333,
      supports_tools: false,
      supports_structured_output: true,
    },
  )
  match GeminiProvider::new(config) {
    Ok(provider) => {
      inspect(provider.capabilities().max_input_tokens, content="111")
      inspect(provider.capabilities().max_output_tokens, content="222")
      inspect(provider.capabilities().context_window, content="333")
      inspect(provider.capabilities().supports_tools, content="false")
      inspect(
        provider.capabilities().supports_structured_output,
        content="true",
      )
    }
    Err(error) => fail("unexpected config error: " + error.message())
  }
}

///|
test "model resolution prefers the request model and falls back to the default" {
  let config = gemini_test_config(
    "https://generativelanguage.googleapis.com",
    Some("test-api-key"),
    Some("models/gemini-default"),
  )
  match resolve_model_name(config, "gemini-1.5-pro") {
    Ok(model) => inspect(model, content="gemini-1.5-pro")
    Err(error) => fail("unexpected resolution error: " + error.message())
  }
  match resolve_model_name(config, "") {
    Ok(model) => inspect(model, content="gemini-default")
    Err(error) => fail("unexpected resolution error: " + error.message())
  }
  let no_default = gemini_test_config(
    "https://generativelanguage.googleapis.com",
    Some("test-api-key"),
    None,
  )
  match resolve_model_name(no_default, "") {
    Err(@spi.InvalidArgument(_)) => ()
    _ => fail("empty model without a default must be rejected")
  }
}

///|
test "model name normalisation strips models/ and validates one path segment" {
  match normalize_model_name("models/gemini-2.0-flash") {
    Ok(model) => inspect(model, content="gemini-2.0-flash")
    Err(reason) => fail("unexpected rejection: " + reason)
  }
  match normalize_model_name("  gemini-1.5-pro  ") {
    Ok(model) => inspect(model, content="gemini-1.5-pro")
    Err(reason) => fail("unexpected rejection: " + reason)
  }
  let rejected = [
    "", "   ", "models/", "a/b", "models//x", "../etc/passwd", "gemini..pro", "gemini:generateContent",
    "gemini?key=1",
  ]
  for model in rejected {
    match normalize_model_name(model) {
      Ok(normalised) => fail("expected rejection, got: " + normalised)
      Err(_) => ()
    }
  }
}

// ---------------------------------------------------------------------------
// Request mapping
// ---------------------------------------------------------------------------

///|
test "request maps contents, systemInstruction, generationConfig and headers" {
  let requests : Array[@local.HttpRequest] = []
  let provider = gemini_test_provider(
    gemini_fixed_transport(
      requests,
      Ok(gemini_json_response(200, gemini_success_body())),
    ),
  )
  let messages = [
    gemini_message(@spi.System, "sys one"),
    gemini_message(@spi.System, "sys two"),
    gemini_message(@spi.User, "hello"),
    gemini_message(@spi.Assistant, "hi there"),
  ]
  let request = gemini_request(
    "gemini-1.5-pro",
    messages,
    temperature=0.25,
    max_output_tokens=128,
    schema="{\"type\":\"object\"}",
    revision="revision-xyz",
    language="language-xyz",
  )
  let token = @spi.FakeCancellationToken::make()
  let response = gemini_response_or_fail(provider.complete(request, token))
  inspect(response.text(), content="Hello")
  inspect(requests.length(), content="1")
  let http_request = requests[0]
  assert_true(http_request.http_method() == @local.Post, msg="expected POST")
  inspect(
    http_request.url(),
    content="https://generativelanguage.googleapis.com/v1beta/models/gemini-1.5-pro:generateContent",
  )
  // Credential handling: header only, never a URL query parameter.
  match gemini_header_value(http_request, "x-goog-api-key") {
    Some(value) => inspect(value, content="test-api-key")
    None => fail("missing x-goog-api-key header")
  }
  match gemini_header_value(http_request, "content-type") {
    Some(value) => inspect(value, content="application/json")
    None => fail("missing content-type header")
  }
  assert_false(
    http_request.url().contains("test-api-key"),
    msg="api key must not appear in the URL",
  )
  assert_false(
    http_request.url().contains("?"),
    msg="URL must not carry a query",
  )
  assert_false(
    http_request.describe().contains("test-api-key"),
    msg="describe() must not echo the api key",
  )
  // Body mapping.
  let body_text = gemini_body_or_fail(http_request)
  let body = @json.parse(body_text) catch {
    _ => fail("request body is not valid JSON")
  }
  let contents = gemini_json_items_or_fail(body, "contents")
  inspect(contents.length(), content="2")
  inspect(gemini_json_text_or_fail(contents[0], "role"), content="user")
  let user_parts = gemini_json_items_or_fail(contents[0], "parts")
  inspect(gemini_json_text_or_fail(user_parts[0], "text"), content="hello")
  inspect(gemini_json_text_or_fail(contents[1], "role"), content="model")
  let model_parts = gemini_json_items_or_fail(contents[1], "parts")
  inspect(gemini_json_text_or_fail(model_parts[0], "text"), content="hi there")
  let instruction = gemini_json_field_or_fail(body, "systemInstruction")
  let instruction_parts = gemini_json_items_or_fail(instruction, "parts")
  inspect(
    gemini_json_text_or_fail(instruction_parts[0], "text"),
    content="sys one\n\nsys two",
  )
  let generation = gemini_json_field_or_fail(body, "generationConfig")
  let temperature = gemini_json_number_or_fail(generation, "temperature")
  assert_true(temperature == 0.25, msg="temperature must be forwarded")
  let max_tokens = gemini_json_number_or_fail(generation, "maxOutputTokens")
  assert_true(max_tokens == 128.0, msg="maxOutputTokens must be forwarded")
  inspect(
    gemini_json_text_or_fail(generation, "responseMimeType"),
    content="application/json",
  )
  // revision/language are SPI bookkeeping only; the model is a URL segment, not
  // a body field.
  assert_false(body_text.contains("revision-xyz"), msg="revision is off-wire")
  assert_false(body_text.contains("language-xyz"), msg="language is off-wire")
  assert_true(json_field(body, "model") is None, msg="no model body field")
}

///|
test "url joins the base path prefix and normalises trailing slashes" {
  let cases : Array[(String, String, String)] = [
    (
      "https://generativelanguage.googleapis.com", "gemini-1.5-pro", "https://generativelanguage.googleapis.com/v1beta/models/gemini-1.5-pro:generateContent",
    ),
    (
      "https://generativelanguage.googleapis.com/", "gemini-1.5-pro", "https://generativelanguage.googleapis.com/v1beta/models/gemini-1.5-pro:generateContent",
    ),
    (
      "https://gateway.example.com/proxy/gemini/", "models/gemini-2.0-flash", "https://gateway.example.com/proxy/gemini/v1beta/models/gemini-2.0-flash:generateContent",
    ),
  ]
  for entry in cases {
    let (base_url, model, expected) = entry
    let requests : Array[@local.HttpRequest] = []
    let provider = gemini_test_provider(
      gemini_fixed_transport(
        requests,
        Ok(gemini_json_response(200, gemini_success_body())),
      ),
      base_url~,
    )
    gemini_response_or_fail(
      provider.complete(
        gemini_request(model, [gemini_message(@spi.User, "hello")]),
        @spi.FakeCancellationToken::make(),
      ),
    )
    |> ignore
    inspect(requests.length(), content="1")
    assert_true(requests[0].url() == expected, msg=requests[0].url())
    assert_false(requests[0].url().contains("?"), msg="no key query parameter")
    assert_false(
      requests[0].url().contains("key="),
      msg="no key query parameter",
    )
  }
}

///|
test "unsafe request model names are rejected before any request" {
  let names = [
    "a/b", "models//x", "gemini:generateContent", "gemini?key=secret", "../etc/passwd",
    "gemini 1.5", "gemini#frag", "models/",
  ]
  for name in names {
    let requests : Array[@local.HttpRequest] = []
    let provider = gemini_test_provider(
      gemini_fixed_transport(
        requests,
        Ok(gemini_json_response(200, gemini_success_body())),
      ),
    )
    match
      provider.complete(
        gemini_request(name, [gemini_message(@spi.User, "hello")]),
        @spi.FakeCancellationToken::make(),
      ) {
      Ok(_) => fail("expected rejection of model: " + name)
      Err(@spi.InvalidArgument(message)) =>
        assert_true(message.contains("model"), msg=message)
      Err(other) => fail("unexpected error: " + other.message())
    }
    inspect(requests.length(), content="0")
  }
}

///|
test "optional generationConfig fields are omitted when the request omits them" {
  let requests : Array[@local.HttpRequest] = []
  let provider = gemini_test_provider(
    gemini_fixed_transport(
      requests,
      Ok(gemini_json_response(200, gemini_success_body())),
    ),
  )
  gemini_response_or_fail(
    provider.complete(
      gemini_request("gemini-1.5-pro", [gemini_message(@spi.User, "hello")]),
      @spi.FakeCancellationToken::make(),
    ),
  )
  |> ignore
  let body = @json.parse(gemini_body_or_fail(requests[0])) catch {
    _ => fail("request body is not valid JSON")
  }
  assert_true(
    json_field(body, "generationConfig") is None,
    msg="empty generationConfig must be omitted",
  )
  assert_true(
    json_field(body, "systemInstruction") is None,
    msg="systemInstruction must be omitted without system messages",
  )
  // A schema alone adds only responseMimeType.
  let requests_with_schema : Array[@local.HttpRequest] = []
  let schema_provider = gemini_test_provider(
    gemini_fixed_transport(
      requests_with_schema,
      Ok(gemini_json_response(200, gemini_success_body())),
    ),
  )
  gemini_response_or_fail(
    schema_provider.complete(
      gemini_request(
        "gemini-1.5-pro",
        [gemini_message(@spi.User, "hello")],
        schema="{}",
      ),
      @spi.FakeCancellationToken::make(),
    ),
  )
  |> ignore
  let schema_body = @json.parse(gemini_body_or_fail(requests_with_schema[0])) catch {
    _ => fail("request body is not valid JSON")
  }
  let generation = gemini_json_field_or_fail(schema_body, "generationConfig")
  inspect(
    gemini_json_text_or_fail(generation, "responseMimeType"),
    content="application/json",
  )
  assert_true(
    json_field(generation, "temperature") is None,
    msg="temperature must stay absent",
  )
  assert_true(
    json_field(generation, "maxOutputTokens") is None,
    msg="maxOutputTokens must stay absent",
  )
}

///|
test "tool messages and system-only requests are rejected explicitly" {
  let requests : Array[@local.HttpRequest] = []
  let provider = gemini_test_provider(
    gemini_fixed_transport(
      requests,
      Ok(gemini_json_response(200, gemini_success_body())),
    ),
  )
  match
    provider.complete(
      gemini_request("gemini-1.5-pro", [
        gemini_message(@spi.User, "hello"),
        gemini_message(@spi.Tool, "{}"),
      ]),
      @spi.FakeCancellationToken::make(),
    ) {
    Ok(_) => fail("expected a rejection of tool messages")
    Err(@spi.InvalidArgument(message)) =>
      assert_true(message.contains("tool"), msg=message)
    Err(other) => fail("unexpected error: " + other.message())
  }
  match
    provider.complete(
      gemini_request("gemini-1.5-pro", [
        gemini_message(@spi.System, "only system"),
      ]),
      @spi.FakeCancellationToken::make(),
    ) {
    Ok(_) => fail("expected a rejection of a system-only request")
    Err(@spi.InvalidArgument(_)) => ()
    Err(other) => fail("unexpected error: " + other.message())
  }
  inspect(requests.length(), content="0")
}

// ---------------------------------------------------------------------------
// Response parsing
// ---------------------------------------------------------------------------

///|
test "successful response concatenates parts and maps finishReason and usage" {
  let response = gemini_complete_body(200, gemini_success_body())
  inspect(response.text(), content="Hello")
  inspect(response.finish_reason().to_string(), content="stop")
  inspect(response.usage().input_tokens(), content="10")
  inspect(response.usage().output_tokens(), content="5")
  inspect(response.usage().total_tokens(), content="15")
  inspect(response.usage_estimated(), content="false")
}

///|
test "finishReason maps onto the frozen enum" {
  let cases : Array[(String, String)] = [
    ("STOP", "stop"),
    ("MAX_TOKENS", "length"),
    ("SAFETY", "content_filter"),
    ("RECITATION", "content_filter"),
    ("OTHER", "other:OTHER"),
    ("BLOCKLIST", "other:BLOCKLIST"),
  ]
  for entry in cases {
    let (token, expected) = entry
    let body = "{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"x\"}]},\"finishReason\":\"" +
      token +
      "\"}]}"
    let response = gemini_complete_body(200, body)
    assert_true(
      response.finish_reason().to_string() == expected,
      msg=token + " mapped to " + response.finish_reason().to_string(),
    )
  }
  // A missing finishReason maps to Other("").
  let missing = gemini_complete_body(
    200, "{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"x\"}]}}]}",
  )
  inspect(missing.finish_reason().to_string(), content="other:")
}

///|
test "a SAFETY-blocked candidate without content yields empty text, not fatal" {
  let response = gemini_complete_body(
    200, "{\"candidates\":[{\"finishReason\":\"SAFETY\"}]}",
  )
  inspect(response.text(), content="")
  inspect(response.finish_reason().to_string(), content="content_filter")
  inspect(response.usage_estimated(), content="true")
}

///|
test "usage metadata absence and partiality are marked estimated" {
  let absent = gemini_complete_body(
    200, "{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"ok\"}]},\"finishReason\":\"STOP\"}]}",
  )
  inspect(absent.usage().input_tokens(), content="0")
  inspect(absent.usage().output_tokens(), content="0")
  inspect(absent.usage().total_tokens(), content="0")
  inspect(absent.usage_estimated(), content="true")
  let partial = gemini_complete_body(
    200, "{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"ok\"}]},\"finishReason\":\"STOP\"}],\"usageMetadata\":{\"promptTokenCount\":7}}",
  )
  inspect(partial.usage().input_tokens(), content="7")
  inspect(partial.usage().output_tokens(), content="0")
  inspect(partial.usage().total_tokens(), content="7")
  inspect(partial.usage_estimated(), content="true")
  let missing_total = gemini_complete_body(
    200, "{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"ok\"}]},\"finishReason\":\"STOP\"}],\"usageMetadata\":{\"promptTokenCount\":3,\"candidatesTokenCount\":4}}",
  )
  inspect(missing_total.usage().input_tokens(), content="3")
  inspect(missing_total.usage().output_tokens(), content="4")
  inspect(missing_total.usage().total_tokens(), content="7")
  inspect(missing_total.usage_estimated(), content="true")
  let malformed = gemini_complete_body(
    200, "{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"ok\"}]},\"finishReason\":\"STOP\"}],\"usageMetadata\":{\"promptTokenCount\":1.5,\"candidatesTokenCount\":\"many\",\"totalTokenCount\":-2}}",
  )
  inspect(malformed.usage().input_tokens(), content="0")
  inspect(malformed.usage().output_tokens(), content="0")
  inspect(malformed.usage().total_tokens(), content="0")
  inspect(malformed.usage_estimated(), content="true")
  let non_object = gemini_complete_body(
    200, "{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"ok\"}]},\"finishReason\":\"STOP\"}],\"usageMetadata\":\"not an object\"}",
  )
  inspect(non_object.usage().total_tokens(), content="0")
  inspect(non_object.usage_estimated(), content="true")
}

///|
test "malformed success bodies are classified as fatal_protocol" {
  let bodies = [
    "not json", "{}", "[]", "{\"candidates\":[]}", "{\"candidates\":\"nope\"}", "{\"candidates\":[42]}",
    "{\"candidates\":[{\"content\":{\"parts\":{}}}]}",
  ]
  for body in bodies {
    let message = gemini_complete_error_body(200, body)
    assert_true(
      gemini_class_prefix(message) == "fatal_protocol|200|0|",
      msg=message,
    )
  }
}

// ---------------------------------------------------------------------------
// Failure classification
// ---------------------------------------------------------------------------

///|
test "non-2xx responses use the frozen classification encoding" {
  let cases : Array[(Int32, Int32, String, String)] = [
    (
      429, 2, "{\"error\":{\"code\":429,\"status\":\"RESOURCE_EXHAUSTED\",\"message\":\"quota\"}}",
      "retryable_rate_limit|429|2000|",
    ),
    (
      403, 0, "{\"error\":{\"code\":403,\"status\":\"RESOURCE_EXHAUSTED\",\"message\":\"Quota exceeded for quota metric\"}}",
      "retryable_rate_limit|403|0|",
    ),
    (
      403, 0, "{\"error\":{\"code\":403,\"status\":\"PERMISSION_DENIED\",\"details\":[{\"reason\":\"RATE_LIMIT_EXCEEDED\"}]}}",
      "retryable_rate_limit|403|0|",
    ),
    (
      403, 0, "{\"error\":{\"code\":403,\"message\":\"quota exceeded\"}}", "retryable_rate_limit|403|0|",
    ),
    (
      403, 0, "{\"error\":{\"code\":403,\"status\":\"PERMISSION_DENIED\",\"message\":\"API key not valid. Please pass a valid API key.\"}}",
      "fatal_auth|403|0|",
    ),
    (403, 0, "forbidden", "fatal_auth|403|0|"),
    (
      401, 0, "{\"error\":{\"code\":401,\"status\":\"UNAUTHENTICATED\"}}", "fatal_auth|401|0|",
    ),
    (
      400, 0, "{\"error\":{\"code\":400,\"status\":\"INVALID_ARGUMENT\"}}", "fatal_request|400|0|",
    ),
    (404, 0, "{}", "fatal_request|404|0|"),
    (418, 0, "{}", "fatal_request|418|0|"),
    (500, 0, "{}", "retryable_server|500|0|"),
    (503, 3, "{}", "retryable_server|503|3000|"),
    (501, 0, "{}", "fatal_protocol|501|0|"),
  ]
  for entry in cases {
    let (status, retry_after_seconds, body, expected) = entry
    let message = gemini_complete_error_body(status, body, retry_after_seconds~)
    assert_true(gemini_class_prefix(message) == expected, msg=message)
  }
}

///|
test "transport errors map onto the frozen classes" {
  let cases : Array[(@local.HttpError, String)] = [
    (@local.Timeout(1000), "retryable_timeout|0|0|"),
    (@local.Transport("connection refused"), "fatal_transport|0|0|"),
    (@local.Tls("handshake failed"), "fatal_transport|0|0|"),
    (@local.Protocol("malformed response"), "fatal_protocol|0|0|"),
    (@local.InvalidConfig("bad configuration"), "fatal_config|0|0|"),
    (@local.BodyRead("read failed"), "fatal_transport|0|0|"),
  ]
  for entry in cases {
    let (error, expected) = entry
    let provider_error = gemini_provider_error_from_transport(error)
    match provider_error {
      @spi.Provider(message) =>
        assert_true(gemini_class_prefix(message) == expected, msg=message)
      other => fail("unexpected error variant: " + other.message())
    }
  }
  // `HttpError::Cancelled` is the one transport failure that is not a Provider
  // error: it maps onto `SpiError::Cancelled`.
  match gemini_provider_error_from_transport(@local.Cancelled) {
    @spi.Cancelled => ()
    other => fail("expected Cancelled, got: " + other.message())
  }
}

///|
test "provider performs exactly one attempt per complete and never retries" {
  let requests : Array[@local.HttpRequest] = []
  let provider = gemini_test_provider(
    gemini_fixed_transport(
      requests,
      Err(@local.Transport("connection refused")),
    ),
  )
  for _ in 0..<3 {
    match
      provider.complete(
        gemini_request("gemini-1.5-pro", [gemini_message(@spi.User, "hello")]),
        @spi.FakeCancellationToken::make(),
      ) {
      Err(@spi.Provider(_)) => ()
      _ => fail("expected a provider error")
    }
  }
  inspect(requests.length(), content="3")
}

// ---------------------------------------------------------------------------
// Cancellation
// ---------------------------------------------------------------------------

///|
test "cancellation is observed before the exchange" {
  let requests : Array[@local.HttpRequest] = []
  let provider = gemini_test_provider(
    gemini_fixed_transport(
      requests,
      Ok(gemini_json_response(200, gemini_success_body())),
    ),
  )
  let token = @spi.FakeCancellationToken::make()
  token.cancel()
  match
    provider.complete(
      gemini_request("gemini-1.5-pro", [gemini_message(@spi.User, "hello")]),
      token,
    ) {
    Err(@spi.Cancelled) => ()
    Ok(response) => fail("expected cancellation, got: " + response.text())
    Err(other) => fail("unexpected error: " + other.message())
  }
  inspect(requests.length(), content="0")
}

///|
test "cancellation during the exchange discards the response" {
  let token = @spi.FakeCancellationToken::make()
  let requests : Array[@local.HttpRequest] = []
  let mut probe_seen = false
  let provider = gemini_test_provider(fn(network, request, is_cancelled) {
    requests.push(request)
    // The unified seam must receive the trusted network configuration.
    if network.base_url() != "https://generativelanguage.googleapis.com" {
      abort("the transport must receive the configured NetworkConfig")
    }
    match is_cancelled {
      Some(predicate) => {
        probe_seen = true
        // The probe is bound to the live token: cancelling now makes it true.
        token.cancel()
        if !predicate() {
          abort("the transport cancellation probe must observe the live token")
        }
      }
      None => abort("the adapter must pass a cancellation probe")
    }
    Ok(gemini_json_response(200, gemini_success_body()))
  })
  match
    provider.complete(
      gemini_request("gemini-1.5-pro", [gemini_message(@spi.User, "hello")]),
      token,
    ) {
    Err(@spi.Cancelled) => ()
    Ok(response) => fail("expected cancellation, got: " + response.text())
    Err(other) => fail("unexpected error: " + other.message())
  }
  inspect(requests.length(), content="1")
  inspect(probe_seen, content="true")
}

// ---------------------------------------------------------------------------
// Redaction
// ---------------------------------------------------------------------------

///|
test "failure paths never echo the api key, headers or URLs" {
  let key = "AIzaSy-GEMINI-SECRET-0000"
  let cases : Array[(Int32, String)] = [
    (
      429, "{\"error\":{\"status\":\"RESOURCE_EXHAUSTED\",\"message\":\"API key AIzaSy-GEMINI-SECRET-0000 is over quota\"}}",
    ),
    (
      403, "{\"error\":{\"status\":\"PERMISSION_DENIED\",\"message\":\"API key AIzaSy-GEMINI-SECRET-0000 is not valid\"}}",
    ),
    (200, "AIzaSy-GEMINI-SECRET-0000 is not json"),
  ]
  for entry in cases {
    let (status, body) = entry
    let requests : Array[@local.HttpRequest] = []
    let provider = gemini_test_provider(
      gemini_fixed_transport(requests, Ok(gemini_json_response(status, body))),
      api_key=key,
    )
    let message = match
      provider.complete(
        gemini_request("gemini-1.5-pro", [gemini_message(@spi.User, "hello")]),
        @spi.FakeCancellationToken::make(),
      ) {
      Ok(response) => fail("expected an error, got: " + response.text())
      Err(@spi.Provider(message)) => message
      Err(other) => fail("unexpected error: " + other.message())
    }
    assert_false(message.contains(key), msg=message)
    assert_false(message.contains("x-goog-api-key"), msg=message)
    assert_false(message.contains("https://"), msg=message)
    assert_false(message.contains("?"), msg=message)
    // The request itself must never put the key in the URL.
    assert_false(requests[0].url().contains(key), msg=requests[0].url())
    assert_false(
      requests[0].describe().contains(key),
      msg=requests[0].describe(),
    )
  }
}

// ---------------------------------------------------------------------------
// Trait surface
// ---------------------------------------------------------------------------

///|
fn[T : @spi.ModelProvider] gemini_capabilities_via_trait(
  provider : T,
) -> @spi.ModelCapabilities {
  provider.capabilities()
}

///|
fn[T : @spi.ModelProvider, C : @spi.CancellationToken] gemini_complete_via_trait(
  provider : T,
  request : @spi.ModelRequest,
  cancel : C,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  provider.complete(request, cancel)
}

///|
test "implements the frozen ModelProvider trait" {
  let requests : Array[@local.HttpRequest] = []
  let provider = gemini_test_provider(
    gemini_fixed_transport(
      requests,
      Ok(gemini_json_response(200, gemini_success_body())),
    ),
  )
  let capabilities = gemini_capabilities_via_trait(provider)
  inspect(capabilities.max_output_tokens, content="8192")
  inspect(capabilities.context_window, content="2097152")
  let response = gemini_response_or_fail(
    gemini_complete_via_trait(
      provider,
      gemini_request("gemini-1.5-pro", [gemini_message(@spi.User, "hello")]),
      @spi.FakeCancellationToken::make(),
    ),
  )
  inspect(response.text(), content="Hello")
}
