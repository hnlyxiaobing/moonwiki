///|
fn[T] must(result : Result[T, @spi.SpiError]) -> T {
  match result {
    Ok(value) => value
    Err(error) => abort("unexpected error: " + error.message())
  }
}

///|
struct TransportCall {
  request : @local.HttpRequest
  is_cancelled : (() -> Bool)?
}

///|
fn provider_with_transport(
  config : AzureConfig,
  transport : (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
    @local.HttpResponse,
    @local.HttpError,
  ],
  calls : Array[TransportCall],
) -> AzureProvider {
  let recording = fn(
    _network : @local.NetworkConfig,
    request : @local.HttpRequest,
    is_cancelled : (() -> Bool)?,
  ) -> Result[@local.HttpResponse, @local.HttpError] {
    calls.push(TransportCall::{ request, is_cancelled, })
    transport(_network, request, is_cancelled)
  }
  must(AzureProvider::new_with_transport(config, recording))
}

///|
fn capabilities_fixture() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 100000,
    max_output_tokens: 4096,
    context_window: 128000,
    supports_tools: false,
    supports_structured_output: true,
  }
}

///|
fn config_fixture(
  base_url : String,
  api_key : String?,
  deployment : String?,
  api_version : String,
  default_model : String?,
) -> AzureConfig {
  let network = match @local.NetworkConfig::new(base_url) {
    Ok(network) => network
    Err(_) => abort("fixture base URL should be accepted")
  }
  AzureConfig::make(
    network,
    api_key,
    deployment,
    api_version,
    default_model,
    capabilities_fixture(),
  )
}

///|
fn default_config_fixture() -> AzureConfig {
  config_fixture(
    "https://moonwiki-test.openai.azure.com",
    Some("test-api-key-do-not-leak"),
    Some("wiki-deploy"),
    "2024-02-01",
    None,
  )
}

///|
fn message_fixture(
  role : @spi.MessageRole,
  content : String,
  name : String?,
) -> @spi.Message {
  match @spi.Message::make(role, content, name) {
    Ok(message) => message
    Err(error) => abort("fixture message: " + error.message())
  }
}

///|
fn request_fixture(
  model : String,
  revision : String?,
  schema : String?,
  language : String?,
  temperature : Double?,
  max_output_tokens : Int32?,
  messages : Array[@spi.Message],
) -> @spi.ModelRequest {
  match
    @spi.ModelRequest::make(
      "req-azure-1", model, revision, schema, language, temperature, max_output_tokens,
      messages,
    ) {
    Ok(request) => request
    Err(error) => abort("fixture request: " + error.message())
  }
}

///|
fn basic_request_fixture() -> @spi.ModelRequest {
  request_fixture("gpt-4o", None, None, None, Some(0.2), Some(256), [
    message_fixture(@spi.MessageRole::System, "be concise", None),
    message_fixture(@spi.MessageRole::User, "hello", Some("alice")),
  ])
}

///|
fn provider_responding(
  config : AzureConfig,
  status : Int32,
  headers : Array[(String, String)],
  body : String,
  calls : Array[TransportCall],
) -> AzureProvider {
  provider_with_transport(
    config,
    fn(
      _network : @local.NetworkConfig,
      _request : @local.HttpRequest,
      _is_cancelled : (() -> Bool)?,
    ) -> Result[@local.HttpResponse, @local.HttpError] {
      Ok(@local.HttpResponse::make(status, headers, body))
    },
    calls,
  )
}

///|
fn provider_failing(
  config : AzureConfig,
  error : @local.HttpError,
  calls : Array[TransportCall],
) -> AzureProvider {
  provider_with_transport(
    config,
    fn(
      _network : @local.NetworkConfig,
      _request : @local.HttpRequest,
      _is_cancelled : (() -> Bool)?,
    ) -> Result[@local.HttpResponse, @local.HttpError] {
      Err(error)
    },
    calls,
  )
}

///|
fn complete_ok(
  provider : AzureProvider,
  request : @spi.ModelRequest,
) -> @spi.ModelResponse {
  must(
    AzureProvider::complete(
      provider,
      request,
      @spi.FakeCancellationToken::make(),
    ),
  )
}

///|
fn complete_error(
  provider : AzureProvider,
  request : @spi.ModelRequest,
) -> @spi.SpiError {
  match
    AzureProvider::complete(
      provider,
      request,
      @spi.FakeCancellationToken::make(),
    ) {
    Ok(_) => abort("expected complete to return an error")
    Err(error) => error
  }
}

///|
fn expect_provider_encoded(error : @spi.SpiError) -> String {
  match error {
    @spi.Provider(encoded) => encoded
    _ => abort("expected SpiError::Provider, got: " + error.message())
  }
}

///|
fn expect_invalid_argument(error : @spi.SpiError) -> String {
  match error {
    @spi.InvalidArgument(reason) => reason
    _ => abort("expected SpiError::InvalidArgument, got: " + error.message())
  }
}

///|
fn expect_cancelled(error : @spi.SpiError) -> Unit {
  match error {
    @spi.Cancelled => ()
    _ => abort("expected SpiError::Cancelled, got: " + error.message())
  }
}

///|
fn request_json(calls : Array[TransportCall]) -> @json.Json raise {
  assert_eq(calls.length(), 1)
  let body = match calls[0].request.body() {
    Some(body) => body
    None => abort("expected the transport to receive a request body")
  }
  @json.parse(body) catch {
    _ => abort("request body is not valid JSON")
  }
}

///|
fn json_field(value : @json.Json, name : String) -> @json.Json? {
  match value {
    @json.Object(fields) => fields.get(name)
    _ => None
  }
}

///|
fn require_field(value : @json.Json, name : String) -> @json.Json {
  match json_field(value, name) {
    Some(field) => field
    None => abort("missing JSON field: " + name)
  }
}

///|
fn as_string(value : @json.Json) -> String {
  match value {
    @json.String(text) => text
    _ => abort("expected a JSON string")
  }
}

///|
fn as_number(value : @json.Json) -> Double {
  match value {
    @json.Number(number, ..) => number
    _ => abort("expected a JSON number")
  }
}

///|
fn as_array(value : @json.Json) -> Array[@json.Json] {
  match value {
    @json.Array(items) => items
    _ => abort("expected a JSON array")
  }
}

///|
fn assert_json_eq(actual : @json.Json, expected : @json.Json) -> Unit raise {
  assert_true(
    actual == expected,
    msg="expected " + expected.stringify() + " but got " + actual.stringify(),
  )
}

///|
fn response_body(text : String, finish_reason : String) -> String {
  @json.Json::object({
    "choices": @json.Json::array([
      @json.Json::object({
        "message": @json.Json::object({
          "role": @json.Json::string("assistant"),
          "content": @json.Json::string(text),
        }),
        "finish_reason": @json.Json::string(finish_reason),
      }),
    ]),
    "usage": @json.Json::object({
      "prompt_tokens": @json.Json::number(11.0),
      "completion_tokens": @json.Json::number(7.0),
      "total_tokens": @json.Json::number(18.0),
    }),
  }).stringify()
}

///|
fn plain_success_body() -> String {
  response_body("ok", "stop")
}

///|
test "config rejects a missing in-memory api_key" {
  let config = config_fixture(
    "https://moonwiki-test.openai.azure.com",
    None,
    Some("wiki-deploy"),
    "2024-02-01",
    None,
  )
  match AzureProvider::new(config) {
    Ok(_) => abort("expected a missing api_key to be rejected")
    Err(error) =>
      assert_true(
        expect_invalid_argument(error).contains("api_key"),
        msg="the rejection must name the missing credential class",
      )
  }
}

///|
test "config rejects an empty or control-containing api_key without echoing it" {
  let cases : Array[String] = ["", " ", "line\nbreak"]
  for key in cases {
    let config = config_fixture(
      "https://moonwiki-test.openai.azure.com",
      Some(key),
      Some("wiki-deploy"),
      "2024-02-01",
      None,
    )
    match AzureProvider::new(config) {
      Ok(_) => abort("expected an unusable api_key to be rejected")
      Err(error) => {
        let reason = expect_invalid_argument(error)
        assert_false(reason.contains("bad"), msg=reason)
        assert_false(reason.contains("line"), msg=reason)
      }
    }
  }
}

///|
test "config rejects unsafe api_version values" {
  let cases : Array[String] = ["", "2024 02", "2024-02-01&x=1", "../v1", "a#b"]
  for version in cases {
    let config = config_fixture(
      "https://moonwiki-test.openai.azure.com",
      Some("test-api-key-do-not-leak"),
      Some("wiki-deploy"),
      version,
      None,
    )
    match AzureProvider::new(config) {
      Ok(_) => abort("expected api_version to be rejected: " + version)
      Err(error) =>
        assert_true(expect_invalid_argument(error).contains("api_version"))
    }
  }
}

///|
test "config rejects unsafe deployment and default_model values" {
  let cases : Array[String?] = [
    Some(""),
    Some("../escape"),
    Some("a/b"),
    Some("a?b=1"),
  ]
  for deployment in cases {
    let config = config_fixture(
      "https://moonwiki-test.openai.azure.com",
      Some("test-api-key-do-not-leak"),
      deployment,
      "2024-02-01",
      None,
    )
    match AzureProvider::new(config) {
      Ok(_) => abort("expected the deployment to be rejected")
      Err(error) =>
        assert_true(expect_invalid_argument(error).contains("deployment"))
    }
  }
  let config = config_fixture(
    "https://moonwiki-test.openai.azure.com",
    Some("test-api-key-do-not-leak"),
    None,
    "2024-02-01",
    Some("../escape"),
  )
  match AzureProvider::new(config) {
    Ok(_) => abort("expected the default_model to be rejected")
    Err(error) =>
      assert_true(expect_invalid_argument(error).contains("default_model"))
  }
}

///|
test "valid config is accepted" {
  match AzureProvider::new(default_config_fixture()) {
    Ok(_) => ()
    Err(error) =>
      abort("expected the fixture config to be valid: " + error.message())
  }
}

///|
fn request_url_for(
  config : AzureConfig,
  request : @spi.ModelRequest,
) -> String raise {
  let calls : Array[TransportCall] = []
  let provider = provider_responding(
    config,
    200,
    [],
    plain_success_body(),
    calls,
  )
  ignore(complete_ok(provider, request))
  assert_eq(calls.length(), 1)
  calls[0].request.url()
}

///|
test "endpoint uses the explicit deployment and api-version query" {
  let url = request_url_for(default_config_fixture(), basic_request_fixture())
  assert_eq(
    url, "https://moonwiki-test.openai.azure.com/openai/deployments/wiki-deploy/chat/completions?api-version=2024-02-01",
  )
}

///|
test "endpoint normalises a trailing slash on the base URL" {
  let without = config_fixture(
    "https://moonwiki-test.openai.azure.com",
    Some("test-api-key-do-not-leak"),
    Some("wiki-deploy"),
    "2024-02-01",
    None,
  )
  let with_slash = config_fixture(
    "https://moonwiki-test.openai.azure.com/",
    Some("test-api-key-do-not-leak"),
    Some("wiki-deploy"),
    "2024-02-01",
    None,
  )
  assert_eq(
    request_url_for(with_slash, basic_request_fixture()),
    request_url_for(without, basic_request_fixture()),
  )
}

///|
test "endpoint keeps an internal gateway path prefix" {
  let gateway = config_fixture(
    "http://127.0.0.1:8080/azure/",
    Some("test-api-key-do-not-leak"),
    Some("wiki-deploy"),
    "2024-02-01",
    None,
  )
  assert_eq(
    request_url_for(gateway, basic_request_fixture()),
    "http://127.0.0.1:8080/azure/openai/deployments/wiki-deploy/chat/completions?api-version=2024-02-01",
  )
}

///|
test "deployment falls back to the request model when config has none" {
  let config = config_fixture(
    "https://moonwiki-test.openai.azure.com",
    Some("test-api-key-do-not-leak"),
    None,
    "2024-02-01",
    None,
  )
  assert_eq(
    request_url_for(config, basic_request_fixture()),
    "https://moonwiki-test.openai.azure.com/openai/deployments/gpt-4o/chat/completions?api-version=2024-02-01",
  )
}

///|
test "deployment default_model is the last-resort fallback for an empty model" {
  match resolve_deployment(None, "", Some("dep-default")) {
    Ok(deployment) => assert_eq(deployment, "dep-default")
    Err(reason) => abort("expected the default_model fallback: " + reason)
  }
  match resolve_deployment(None, "", None) {
    Ok(_) => abort("expected an error when no deployment can be resolved")
    Err(reason) =>
      assert_true(reason.contains("no deployment name"), msg=reason)
  }
}

///|
test "explicit deployment wins over the request model" {
  match resolve_deployment(Some("explicit"), "gpt-4o", Some("fallback")) {
    Ok(deployment) => assert_eq(deployment, "explicit")
    Err(reason) => abort("expected the explicit deployment: " + reason)
  }
}

///|
test "unsafe request model fails before any transport call" {
  let calls : Array[TransportCall] = []
  let provider = provider_responding(
    default_config_fixture_without_deployment(),
    200,
    [],
    plain_success_body(),
    calls,
  )
  let request = request_fixture(
    "../escape",
    None,
    None,
    None,
    Some(0.2),
    Some(16),
    [message_fixture(@spi.MessageRole::User, "hello", None)],
  )
  let error = complete_error(provider, request)
  assert_true(expect_invalid_argument(error).contains("URL-safe"))
  assert_eq(calls.length(), 0)
}

///|
fn default_config_fixture_without_deployment() -> AzureConfig {
  config_fixture(
    "https://moonwiki-test.openai.azure.com",
    Some("test-api-key-do-not-leak"),
    None,
    "2024-02-01",
    None,
  )
}

///|
test "request body maps roles, name, temperature, max_tokens and messages" {
  let calls : Array[TransportCall] = []
  let provider = provider_responding(
    default_config_fixture(),
    200,
    [],
    plain_success_body(),
    calls,
  )
  ignore(complete_ok(provider, basic_request_fixture()))
  let body = request_json(calls)
  let expected = @json.Json::object({
    "messages": @json.Json::array([
      @json.Json::object({
        "role": @json.Json::string("system"),
        "content": @json.Json::string("be concise"),
      }),
      @json.Json::object({
        "role": @json.Json::string("user"),
        "content": @json.Json::string("hello"),
        "name": @json.Json::string("alice"),
      }),
    ]),
    "temperature": @json.Json::number(0.2),
    "max_tokens": @json.Json::number(256.0),
  })
  assert_json_eq(body, expected)
  assert_eq(as_number(require_field(body, "temperature")), 0.2)
  assert_eq(as_number(require_field(body, "max_tokens")), 256.0)
  assert_true(json_field(body, "model") is None)
}

///|
test "request body maps every message role" {
  let calls : Array[TransportCall] = []
  let provider = provider_responding(
    default_config_fixture(),
    200,
    [],
    plain_success_body(),
    calls,
  )
  let request = request_fixture("gpt-4o", None, None, None, None, None, [
    message_fixture(@spi.MessageRole::System, "s", None),
    message_fixture(@spi.MessageRole::User, "u", None),
    message_fixture(@spi.MessageRole::Assistant, "a", None),
    message_fixture(@spi.MessageRole::Tool, "a", None),
  ])
  ignore(complete_ok(provider, request))
  let messages = as_array(require_field(request_json(calls), "messages"))
  let roles : Array[String] = []
  for message in messages {
    roles.push(as_string(require_field(message, "role")))
  }
  assert_eq(roles.length(), 4)
  assert_eq(roles[0], "system")
  assert_eq(roles[1], "user")
  assert_eq(roles[2], "assistant")
  assert_eq(roles[3], "tool")
}

///|
test "tool messages are sent without the unsupported name field" {
  let calls : Array[TransportCall] = []
  let provider = provider_responding(
    default_config_fixture(),
    200,
    [],
    plain_success_body(),
    calls,
  )
  let request = request_fixture("gpt-4o", None, None, None, None, None, [
    message_fixture(@spi.MessageRole::Tool, "tool result", Some("wiki_search")),
  ])
  ignore(complete_ok(provider, request))
  let messages = as_array(require_field(request_json(calls), "messages"))
  assert_eq(messages.length(), 1)
  let message = messages[0]
  assert_eq(as_string(require_field(message, "role")), "tool")
  assert_eq(as_string(require_field(message, "content")), "tool result")
  assert_true(json_field(message, "name") is None)
}

///|
test "schema requests json_object and revision/language stay off the wire" {
  let calls : Array[TransportCall] = []
  let provider = provider_responding(
    default_config_fixture(),
    200,
    [],
    plain_success_body(),
    calls,
  )
  let request = request_fixture(
    "gpt-4o",
    Some("2024-02-01"),
    Some("page_schema"),
    Some("zh"),
    None,
    None,
    [message_fixture(@spi.MessageRole::User, "hello", None)],
  )
  ignore(complete_ok(provider, request))
  let body = request_json(calls)
  let response_format = require_field(body, "response_format")
  assert_eq(as_string(require_field(response_format, "type")), "json_object")
  assert_true(json_field(body, "revision") is None)
  assert_true(json_field(body, "language") is None)
  assert_true(json_field(body, "temperature") is None)
  assert_true(json_field(body, "max_tokens") is None)
}

///|
test "request carries the api-key header, content-type, and no bearer token" {
  let calls : Array[TransportCall] = []
  let provider = provider_responding(
    default_config_fixture(),
    200,
    [],
    plain_success_body(),
    calls,
  )
  ignore(complete_ok(provider, basic_request_fixture()))
  assert_eq(calls.length(), 1)
  let request = calls[0].request
  let mut api_key_header = ""
  let mut content_type = ""
  let mut bearer = false
  for header in request.headers() {
    let (name, value) = header
    if name.equal_ignore_ascii_case("api-key") {
      api_key_header = value
    }
    if name.equal_ignore_ascii_case("content-type") {
      content_type = value
    }
    if name.equal_ignore_ascii_case("authorization") {
      bearer = true
    }
  }
  assert_eq(api_key_header, "test-api-key-do-not-leak")
  assert_eq(content_type, "application/json")
  assert_false(bearer, msg="Azure OpenAI must use api-key, not a Bearer token")
  assert_false(request.url().contains("test-api-key-do-not-leak"))
  assert_false(request.describe().contains("test-api-key-do-not-leak"))
}

///|
test "failure errors never leak the api key or a hostile error message" {
  let calls : Array[TransportCall] = []
  let provider = provider_failing(
    default_config_fixture(),
    @local.Transport("connection refused"),
    calls,
  )
  let error = complete_error(provider, basic_request_fixture())
  let encoded = expect_provider_encoded(error)
  assert_false(encoded.contains("test-api-key-do-not-leak"))
  let calls2 : Array[TransportCall] = []
  let body = @json.Json::object({
    "error": @json.Json::object({
      "code": @json.Json::string("invalid_request_error"),
      "message": @json.Json::string(
        "TOP-SECRET-PROMPT test-api-key-do-not-leak\nsecond line",
      ),
    }),
  }).stringify()
  let provider2 = provider_responding(
    default_config_fixture(),
    400,
    [],
    body,
    calls2,
  )
  let encoded2 = expect_provider_encoded(
    complete_error(provider2, basic_request_fixture()),
  )
  assert_true(encoded2.has_prefix("fatal_request|400|0|"), msg=encoded2)
  assert_true(encoded2.contains("invalid_request_error"), msg=encoded2)
  assert_false(encoded2.contains("TOP-SECRET-PROMPT"), msg=encoded2)
  assert_false(encoded2.contains("test-api-key-do-not-leak"), msg=encoded2)
  assert_false(encoded2.contains_char('\n'), msg=encoded2)
}

///|
test "successful response maps text, finish_reason and usage" {
  let calls : Array[TransportCall] = []
  let body = response_body("hello world", "stop")
  let provider = provider_responding(
    default_config_fixture(),
    200,
    [],
    body,
    calls,
  )
  let response = complete_ok(provider, basic_request_fixture())
  assert_eq(response.text(), "hello world")
  assert_true(response.finish_reason() is @spi.FinishReason::Stop)
  assert_eq(response.usage().input_tokens(), 11)
  assert_eq(response.usage().output_tokens(), 7)
  assert_eq(response.usage().total_tokens(), 18)
  assert_false(response.usage_estimated())
}

///|
test "successful response concatenates array content parts" {
  let calls : Array[TransportCall] = []
  let body = @json.Json::object({
    "choices": @json.Json::array([
      @json.Json::object({
        "message": @json.Json::object({
          "content": @json.Json::array([
            @json.Json::object({
              "type": @json.Json::string("text"),
              "text": @json.Json::string("hello "),
            }),
            @json.Json::object({
              "type": @json.Json::string("text"),
              "text": @json.Json::string("world"),
            }),
          ]),
        }),
        "finish_reason": @json.Json::string("length"),
      }),
    ]),
  }).stringify()
  let provider = provider_responding(
    default_config_fixture(),
    200,
    [],
    body,
    calls,
  )
  let response = complete_ok(provider, basic_request_fixture())
  assert_eq(response.text(), "hello world")
  assert_true(response.finish_reason() is @spi.FinishReason::Length)
}

///|
test "finish_reason mapping covers every frozen variant" {
  let cases : Array[(String, String)] = [
    ("stop", "stop"),
    ("length", "length"),
    ("content_filter", "content_filter"),
    ("tool_calls", "tool_calls"),
    ("function_call", "other:function_call"),
  ]
  for entry in cases {
    let (wire, expected) = entry
    let calls : Array[TransportCall] = []
    let provider = provider_responding(
      default_config_fixture(),
      200,
      [],
      response_body("ok", wire),
      calls,
    )
    let response = complete_ok(provider, basic_request_fixture())
    assert_eq(response.finish_reason().to_string(), expected)
  }
}

///|
test "missing finish_reason maps to a non-committal other reason" {
  let calls : Array[TransportCall] = []
  let body = @json.Json::object({
    "choices": @json.Json::array([
      @json.Json::object({
        "message": @json.Json::object({ "content": @json.Json::string("ok") }),
      }),
    ]),
  }).stringify()
  let provider = provider_responding(
    default_config_fixture(),
    200,
    [],
    body,
    calls,
  )
  let response = complete_ok(provider, basic_request_fixture())
  assert_eq(response.finish_reason().to_string(), "other:unknown")
}

///|
test "missing usage is marked estimated with zero counts" {
  let calls : Array[TransportCall] = []
  let body = @json.Json::object({
    "choices": @json.Json::array([
      @json.Json::object({
        "message": @json.Json::object({ "content": @json.Json::string("ok") }),
        "finish_reason": @json.Json::string("stop"),
      }),
    ]),
  }).stringify()
  let provider = provider_responding(
    default_config_fixture(),
    200,
    [],
    body,
    calls,
  )
  let response = complete_ok(provider, basic_request_fixture())
  assert_true(response.usage_estimated())
  assert_eq(response.usage().input_tokens(), 0)
  assert_eq(response.usage().output_tokens(), 0)
  assert_eq(response.usage().total_tokens(), 0)
}

///|
test "partial usage is also marked estimated" {
  let calls : Array[TransportCall] = []
  let body = @json.Json::object({
    "choices": @json.Json::array([
      @json.Json::object({
        "message": @json.Json::object({ "content": @json.Json::string("ok") }),
        "finish_reason": @json.Json::string("stop"),
      }),
    ]),
    "usage": @json.Json::object({ "prompt_tokens": @json.Json::number(3.0) }),
  }).stringify()
  let provider = provider_responding(
    default_config_fixture(),
    200,
    [],
    body,
    calls,
  )
  let response = complete_ok(provider, basic_request_fixture())
  assert_true(response.usage_estimated())
  assert_eq(response.usage().total_tokens(), 0)
}

///|
test "malformed success JSON is fatal_protocol" {
  let calls : Array[TransportCall] = []
  let provider = provider_responding(
    default_config_fixture(),
    200,
    [],
    "{not json",
    calls,
  )
  let encoded = expect_provider_encoded(
    complete_error(provider, basic_request_fixture()),
  )
  assert_true(encoded.has_prefix("fatal_protocol|200|0|"), msg=encoded)
}

///|
test "empty choices array is fatal_protocol" {
  let calls : Array[TransportCall] = []
  let body = @json.Json::object({ "choices": @json.Json::array([]) }).stringify()
  let provider = provider_responding(
    default_config_fixture(),
    200,
    [],
    body,
    calls,
  )
  let encoded = expect_provider_encoded(
    complete_error(provider, basic_request_fixture()),
  )
  assert_true(encoded.has_prefix("fatal_protocol|200|0|"), msg=encoded)
  assert_true(encoded.contains("empty"), msg=encoded)
}

///|
test "unsupported content shapes are fatal_protocol" {
  let bodies : Array[String] = [
    @json.Json::object({
      "choices": @json.Json::array([
        @json.Json::object({
          "message": @json.Json::object({ "content": @json.Json::null() }),
        }),
      ]),
    }).stringify(),
    @json.Json::object({
      "choices": @json.Json::array([
        @json.Json::object({
          "message": @json.Json::object({ "content": @json.Json::number(1.0) }),
        }),
      ]),
    }).stringify(),
    @json.Json::object({
      "choices": @json.Json::array([
        @json.Json::object({
          "message": @json.Json::object({
            "content": @json.Json::array([
              @json.Json::object({ "type": @json.Json::string("image_url") }),
            ]),
          }),
        }),
      ]),
    }).stringify(),
    @json.Json::object({
      "choices": @json.Json::array([
        @json.Json::object({
          "message": @json.Json::object({ "content": @json.Json::string("ok") }),
          "finish_reason": @json.Json::number(1.0),
        }),
      ]),
    }).stringify(),
  ]
  for body in bodies {
    let calls : Array[TransportCall] = []
    let provider = provider_responding(
      default_config_fixture(),
      200,
      [],
      body,
      calls,
    )
    let encoded = expect_provider_encoded(
      complete_error(provider, basic_request_fixture()),
    )
    assert_true(encoded.has_prefix("fatal_protocol|200|0|"), msg=encoded)
  }
}

///|
fn encoded_failure(
  status : Int32,
  headers : Array[(String, String)],
  body : String,
) -> String {
  let calls : Array[TransportCall] = []
  let provider = provider_responding(
    default_config_fixture(),
    status,
    headers,
    body,
    calls,
  )
  expect_provider_encoded(complete_error(provider, basic_request_fixture()))
}

///|
test "frozen HTTP status classes are encoded with their exact tokens" {
  let cases : Array[(Int32, String)] = [
    (400, "fatal_request|400|0|"),
    (401, "fatal_auth|401|0|"),
    (403, "fatal_auth|403|0|"),
    (404, "fatal_request|404|0|"),
    (408, "retryable_timeout|408|0|"),
    (429, "retryable_rate_limit|429|0|"),
    (500, "retryable_server|500|0|"),
    (501, "fatal_protocol|501|0|"),
    (503, "retryable_server|503|0|"),
  ]
  for entry in cases {
    let (status, prefix) = entry
    let encoded = encoded_failure(status, [], "{}")
    assert_true(encoded.has_prefix(prefix), msg=encoded)
  }
}

///|
test "429 honours retry-after-ms" {
  let encoded = encoded_failure(429, [("retry-after-ms", "2000")], "{}")
  assert_true(encoded.has_prefix("retryable_rate_limit|429|2000|"), msg=encoded)
}

///|
test "429 falls back to the standard Retry-After header" {
  let encoded = encoded_failure(429, [("retry-after", "3")], "{}")
  assert_true(encoded.has_prefix("retryable_rate_limit|429|3000|"), msg=encoded)
}

///|
test "429 falls back to Retry-After when retry-after-ms is not numeric" {
  let encoded = encoded_failure(
    429,
    [("retry-after-ms", "soon"), ("retry-after", "5")],
    "{}",
  )
  assert_true(encoded.has_prefix("retryable_rate_limit|429|5000|"), msg=encoded)
}

///|
test "429 retry-after-ms is capped to a bounded delay" {
  let encoded = encoded_failure(429, [("retry-after-ms", "999999")], "{}")
  assert_true(
    encoded.has_prefix("retryable_rate_limit|429|60000|"),
    msg=encoded,
  )
}

///|
test "malformed failure body is still classified by HTTP status" {
  let encoded = encoded_failure(503, [], "not json at all")
  assert_true(encoded.has_prefix("retryable_server|503|0|"), msg=encoded)
}

///|
test "transport failures use the frozen HttpError classification" {
  let cases : Array[(@local.HttpError, String)] = [
    (@local.Timeout(250), "retryable_timeout|0|0|"),
    (@local.Transport("connection refused"), "fatal_transport|0|0|"),
    (@local.Tls("handshake failed"), "fatal_transport|0|0|"),
    (@local.Protocol("malformed response"), "fatal_protocol|0|0|"),
    (@local.InvalidConfig("bad header"), "fatal_config|0|0|"),
    (@local.BodyRead("unexpected eof"), "fatal_transport|0|0|"),
  ]
  for entry in cases {
    let (error, prefix) = entry
    let calls : Array[TransportCall] = []
    let provider = provider_failing(default_config_fixture(), error, calls)
    let encoded = expect_provider_encoded(
      complete_error(provider, basic_request_fixture()),
    )
    assert_true(encoded.has_prefix(prefix), msg=encoded)
  }
}

///|
test "a pre-cancelled token returns Cancelled before any HTTP attempt" {
  let calls : Array[TransportCall] = []
  let provider = provider_responding(
    default_config_fixture(),
    200,
    [],
    plain_success_body(),
    calls,
  )
  let token = @spi.FakeCancellationToken::make()
  token.cancel()
  match AzureProvider::complete(provider, basic_request_fixture(), token) {
    Ok(_) => abort("expected Cancelled")
    Err(error) => expect_cancelled(error)
  }
  assert_eq(calls.length(), 0)
}

///|
test "transport cancellation maps to SpiError::Cancelled" {
  let calls : Array[TransportCall] = []
  let provider = provider_failing(
    default_config_fixture(),
    @local.Cancelled,
    calls,
  )
  match
    AzureProvider::complete(
      provider,
      basic_request_fixture(),
      @spi.FakeCancellationToken::make(),
    ) {
    Ok(_) => abort("expected Cancelled")
    Err(error) => expect_cancelled(error)
  }
}

///|
test "cancellation during the exchange wins over a successful response" {
  let calls : Array[TransportCall] = []
  let token = @spi.FakeCancellationToken::make()
  let provider = provider_with_transport(
    default_config_fixture(),
    fn(
      _network : @local.NetworkConfig,
      _request : @local.HttpRequest,
      _is_cancelled : (() -> Bool)?,
    ) -> Result[@local.HttpResponse, @local.HttpError] {
      token.cancel()
      Ok(@local.HttpResponse::make(200, [], plain_success_body()))
    },
    calls,
  )
  match AzureProvider::complete(provider, basic_request_fixture(), token) {
    Ok(_) => abort("expected Cancelled")
    Err(error) => expect_cancelled(error)
  }
  assert_eq(calls.length(), 1)
}

///|
test "the transport receives a cancellation probe bound to the caller's token" {
  let calls : Array[TransportCall] = []
  let token = @spi.FakeCancellationToken::make()
  let provider = provider_responding(
    default_config_fixture(),
    200,
    [],
    plain_success_body(),
    calls,
  )
  ignore(AzureProvider::complete(provider, basic_request_fixture(), token))
  assert_eq(calls.length(), 1)
  let probe = match calls[0].is_cancelled {
    Some(probe) => probe
    None => abort("expected the transport to receive a cancellation probe")
  }
  assert_false(probe())
  token.cancel()
  assert_true(probe())
}

///|
test "capabilities come from trusted configuration" {
  let calls : Array[TransportCall] = []
  let provider = provider_responding(
    default_config_fixture(),
    200,
    [],
    plain_success_body(),
    calls,
  )
  let capabilities = AzureProvider::capabilities(provider)
  assert_eq(capabilities.max_input_tokens, 100000)
  assert_eq(capabilities.max_output_tokens, 4096)
  assert_eq(capabilities.context_window, 128000)
  assert_false(capabilities.supports_tools)
  assert_true(capabilities.supports_structured_output)
}

///|
fn[P : @spi.ModelProvider] trait_complete(
  provider : P,
  request : @spi.ModelRequest,
  token : @spi.FakeCancellationToken,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  provider.complete(request, token)
}

///|
fn[P : @spi.ModelProvider] trait_capabilities(
  provider : P,
) -> @spi.ModelCapabilities {
  provider.capabilities()
}

///|
test "adapter satisfies the frozen ModelProvider trait" {
  let calls : Array[TransportCall] = []
  let provider = provider_responding(
    default_config_fixture(),
    200,
    [],
    plain_success_body(),
    calls,
  )
  let capabilities = trait_capabilities(provider)
  assert_eq(capabilities.context_window, 128000)
  let response = must(
    trait_complete(
      provider,
      basic_request_fixture(),
      @spi.FakeCancellationToken::make(),
    ),
  )
  assert_eq(response.text(), "ok")
}

///|
test "unsafe server error codes are not surfaced" {
  let calls : Array[TransportCall] = []
  let body = @json.Json::object({
    "error": @json.Json::object({
      "code": @json.Json::string("bad|code\nwith control"),
      "message": @json.Json::string("ignored"),
    }),
  }).stringify()
  let provider = provider_responding(
    default_config_fixture(),
    400,
    [],
    body,
    calls,
  )
  let encoded = expect_provider_encoded(
    complete_error(provider, basic_request_fixture()),
  )
  assert_true(encoded.has_prefix("fatal_request|400|0|"), msg=encoded)
  assert_false(encoded.contains("bad|code"), msg=encoded)
  assert_false(encoded.contains_char('\n'), msg=encoded)
}
