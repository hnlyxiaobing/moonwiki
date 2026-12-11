// Offline L0 fixtures for the Ollama adapter (whitebox).
//
// Hard constraints honoured here:
//   * A synchronous adapter must not be driven from inside an async context and
//     must not start an in-process loopback HTTP server (the bundled runtime
//     owns one event loop per process). Real TCP/TLS evidence lives in
//     `platform/local`'s `http_wbtest.mbt`; here the closed, package-private
//     transport seam replaces `@local.send_http` with a scripted fake, so the
//     full adapter (request mapping, response parsing, classification,
//     redaction, cancellation) runs synchronously and offline.
//   * No external network and no DNS: the only hosts used are `127.0.0.1` and
//     the reserved gateway host name, and no socket is ever opened.
//   * Request/response bodies are parsed with the stdlib JSON decoder so the
//     tests assert semantic mapping rather than incidental byte order.

///|
/// A scripted, counting transport double.
struct FakeTransport {
  scripted : Array[Result[@local.HttpResponse, @local.HttpError]]
  requests : Array[@local.HttpRequest]
  configs : Array[@local.NetworkConfig]
  calls : Array[Int32]
}

///|
fn FakeTransport::make(
  scripted : Array[Result[@local.HttpResponse, @local.HttpError]],
) -> FakeTransport {
  FakeTransport::{ scripted, requests: [], configs: [], calls: [0], }
}

///|
/// A transport that always answers with `response` (any number of calls).
fn FakeTransport::responding(response : @local.HttpResponse) -> FakeTransport {
  FakeTransport::make([Ok(response)])
}

///|
/// A transport that always fails with `error` (any number of calls).
fn FakeTransport::failing(error : @local.HttpError) -> FakeTransport {
  FakeTransport::make([Err(error)])
}

///|
/// The scripted transport as the adapter's private seam.
///
/// Each send records the network config and the request, then returns the next
/// scripted result; an exhausted script fails loudly instead of fabricating a
/// response.
fn FakeTransport::transport(self : FakeTransport) -> OllamaTransport {
  OllamaTransport::{
    send: fn(
      config : @local.NetworkConfig,
      request : @local.HttpRequest,
      _is_cancelled : (() -> Bool)?,
    ) -> Result[@local.HttpResponse, @local.HttpError] {
      self.calls[0] = self.calls[0] + 1
      self.requests.push(request)
      self.configs.push(config)
      let index = self.requests.length() - 1
      if index < self.scripted.length() {
        self.scripted[index]
      } else {
        Err(@local.HttpError::Transport("test transport script exhausted"))
      }
    },
  }
}

// ---------------------------------------------------------------------------
// Configuration / request fixtures
// ---------------------------------------------------------------------------

///|
fn test_network(base_url : String) -> @local.NetworkConfig {
  match @local.NetworkConfig::new(base_url) {
    Ok(config) => config
    Err(error) => abort("test network config: " + error.message())
  }
}

///|
fn test_capabilities() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 4096,
    max_output_tokens: 1024,
    context_window: 8192,
    supports_tools: false,
    supports_structured_output: true,
  }
}

///|
fn test_config(base_url : String) -> OllamaConfig {
  OllamaConfig::new(test_network(base_url), test_capabilities())
}

///|
fn message(role : @spi.MessageRole, content : String) -> @spi.Message {
  match @spi.Message::make(role, content, None) {
    Ok(message) => message
    Err(error) => abort("test message: " + error.message())
  }
}

///|
fn test_request(
  model : String,
  messages : Array[@spi.Message],
  schema? : String,
  temperature? : Double,
  max_output_tokens? : Int32,
  revision? : String,
  language? : String,
) -> @spi.ModelRequest {
  match
    @spi.ModelRequest::make(
      "req-1", model, revision, schema, language, temperature, max_output_tokens,
      messages,
    ) {
    Ok(request) => request
    Err(error) => abort("test model request: " + error.message())
  }
}

///|
fn hello_request() -> @spi.ModelRequest {
  test_request("llama3.2", [message(@spi.MessageRole::User, "hello")])
}

///|
fn provider_with(config : OllamaConfig, fake : FakeTransport) -> OllamaProvider {
  match OllamaProvider::new_with_transport(config, fake.transport()) {
    Ok(provider) => provider
    Err(error) => abort("test ollama provider: " + error.message())
  }
}

// ---------------------------------------------------------------------------
// Response / assertion helpers
// ---------------------------------------------------------------------------

///|
fn ok_response(body : String) -> @local.HttpResponse {
  @local.HttpResponse::make(200, [("content-type", "application/json")], body)
}

///|
fn complete(
  provider : OllamaProvider,
  request : @spi.ModelRequest,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  let token = @spi.FakeCancellationToken::make()
  provider.complete(request, token)
}

///|
fn complete_or_abort(
  provider : OllamaProvider,
  request : @spi.ModelRequest,
) -> @spi.ModelResponse {
  match complete(provider, request) {
    Ok(response) => response
    Err(error) => abort("unexpected ollama failure: " + error.message())
  }
}

///|
/// Extract the redacted provider-failure encoding from an expected failure.
fn provider_failure(
  result : Result[@spi.ModelResponse, @spi.SpiError],
) -> String {
  match result {
    Ok(_) => abort("expected a provider failure, got a response")
    Err(@spi.SpiError::Provider(message)) => message
    Err(other) => abort("expected Provider, got: " + other.message())
  }
}

///|
fn assert_cancelled(result : Result[@spi.ModelResponse, @spi.SpiError]) -> Unit {
  match result {
    Err(@spi.SpiError::Cancelled) => ()
    Err(other) => abort("expected Cancelled, got: " + other.message())
    Ok(_) => abort("expected Cancelled, got a response")
  }
}

///|
fn parsed_request_body(request : @local.HttpRequest) -> Map[String, @json.Json] {
  let body = match request.body() {
    Some(body) => body
    None => abort("the adapter request must carry a JSON body")
  }
  let json : @json.Json = @json.parse(body) catch {
    _ => abort("the adapter request body must be valid JSON")
  }
  match json {
    @json.Json::Object(object) => object
    _ => abort("the adapter request body must be a JSON object")
  }
}

///|
fn json_string_field(object : Map[String, @json.Json], key : String) -> String {
  match object.get(key) {
    Some(@json.Json::String(value)) => value
    _ => abort("expected a string field: " + key)
  }
}

///|
fn json_number_field(object : Map[String, @json.Json], key : String) -> Double {
  match object.get(key) {
    Some(@json.Json::Number(value, ..)) => value
    _ => abort("expected a number field: " + key)
  }
}

///|
fn json_bool_field(object : Map[String, @json.Json], key : String) -> Bool {
  match object.get(key) {
    Some(@json.Json::True) => true
    Some(@json.Json::False) => false
    _ => abort("expected a boolean field: " + key)
  }
}

///|
fn json_object_field(
  object : Map[String, @json.Json],
  key : String,
) -> Map[String, @json.Json] {
  match object.get(key) {
    Some(@json.Json::Object(value)) => value
    _ => abort("expected an object field: " + key)
  }
}

///|
fn json_array_field(
  object : Map[String, @json.Json],
  key : String,
) -> Array[@json.Json] {
  match object.get(key) {
    Some(@json.Json::Array(value)) => value
    _ => abort("expected an array field: " + key)
  }
}

///|
fn json_field_present(object : Map[String, @json.Json], key : String) -> Bool {
  match object.get(key) {
    Some(_) => true
    None => false
  }
}

///|
/// Build a canonical `/api/chat` response body.
///
/// `None` for a field omits it entirely (so the "missing field" branches are
/// exercised), and `done` defaults to `true` like a real `stream:false` reply.
fn chat_body(
  content : String,
  done_reason? : String,
  done? : Bool,
  prompt_eval_count? : Int32,
  eval_count? : Int32,
) -> String {
  let message : Map[String, @json.Json] = Map([])
  message["role"] = @json.Json::string("assistant")
  message["content"] = @json.Json::string(content)
  let body : Map[String, @json.Json] = Map([])
  body["model"] = @json.Json::string("llama3.2")
  body["created_at"] = @json.Json::string("2026-01-01T00:00:00Z")
  body["message"] = @json.Json::object(message)
  body["done"] = @json.Json::boolean(done.unwrap_or(true))
  match done_reason {
    Some(reason) => body["done_reason"] = @json.Json::string(reason)
    None => ()
  }
  match prompt_eval_count {
    Some(count) =>
      body["prompt_eval_count"] = @json.Json::number(count.to_double())
    None => ()
  }
  match eval_count {
    Some(count) => body["eval_count"] = @json.Json::number(count.to_double())
    None => ()
  }
  @json.Json::object(body).stringify()
}
