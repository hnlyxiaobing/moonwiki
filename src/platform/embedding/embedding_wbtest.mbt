// Whitebox L0 tests for the OpenAI-compatible embeddings adapter.
//
// Why whitebox and why no loopback server:
//   * The frozen `EmbeddingProvider::embed` is synchronous and `platform/local`
//     bridges it through `@async.run_async_main`, which owns one event loop per
//     process. Running a loopback HTTP server *and* the synchronous bridge in
//     the same process would nest event loops, so the real TCP path is covered
//     once by `platform/local`'s own whitebox HTTP fixtures instead.
//   * These tests therefore inject the private `transport` seam, which receives
//     the fully built `HttpRequest` and returns a fixed
//     `HttpResponse::make(...)` / `Err(HttpError::...)`. That exercises the
//     complete wire mapping (URL, headers, JSON body, status classes, parsing,
//     usage, dimensions, cancellation) offline and deterministically.
//   * No external network, no DNS, no sockets. The configured base URL is
//     127.0.0.1 with the discard port so a stray connection attempt could never
//     reach a real service (and none is attempted here).

///|
const API_KEY : String = "sk-live-secret-do-not-echo"

///|
/// The trusted network configuration shared by most fixtures.
fn trusted_network() -> @local.NetworkConfig {
  match @local.NetworkConfig::new("http://127.0.0.1:9/v1") {
    Ok(network) => network
    Err(error) => abort("network config: " + error.message())
  }
}

///|
fn network_at(base_url : String) -> @local.NetworkConfig {
  match @local.NetworkConfig::new(base_url) {
    Ok(network) => network
    Err(error) => abort("network config: " + error.message())
  }
}

///|
fn test_capabilities(
  max_batch_size : Int32,
  max_dimensions : Int32,
) -> @spi.EmbeddingCapabilities {
  @spi.EmbeddingCapabilities::{
    max_batch_size,
    max_dimensions,
    supports_normalization: false,
  }
}

///|
/// The full trusted configuration fixture: an in-memory API key, a default
/// model, declared capabilities and dimensions support.
fn trusted_config() -> EmbeddingConfig {
  EmbeddingConfig::new(trusted_network())
  .with_api_key(API_KEY)
  .with_default_model("embed-fallback-model")
  .with_capabilities(test_capabilities(4, 16))
  .with_dimensions_support(true)
}

///|
fn config_at(base_url : String) -> EmbeddingConfig {
  EmbeddingConfig::new(network_at(base_url))
  .with_api_key(API_KEY)
  .with_capabilities(test_capabilities(4, 16))
  .with_dimensions_support(true)
}

///|
fn make_batch(
  contents : Array[String],
  dimensions : Int32?,
) -> @spi.EmbeddingBatch {
  let items : Array[@spi.EmbeddingItem] = []
  for content in contents {
    match @spi.EmbeddingItem::make(content) {
      Ok(item) => items.push(item)
      Err(error) => abort("embedding item: " + error.message())
    }
  }
  match
    @spi.EmbeddingBatch::make("req-1", "embed-model", None, dimensions, items) {
    Ok(batch) => batch
    Err(error) => abort("embedding batch: " + error.message())
  }
}

///|
fn ok_response(body : String) -> Result[@local.HttpResponse, @local.HttpError] {
  Ok(@local.HttpResponse::make(200, [], body))
}

///|
fn status_response(
  status : Int32,
  headers : Array[(String, String)],
  body : String,
) -> Result[@local.HttpResponse, @local.HttpError] {
  Ok(@local.HttpResponse::make(status, headers, body))
}

///|
fn failed_exchange(
  error : @local.HttpError,
) -> Result[@local.HttpResponse, @local.HttpError] {
  Err(error)
}

///|
/// Build a provider whose transport records every request and always answers
/// with `response`.
fn fake_provider(
  config : EmbeddingConfig,
  response : Result[@local.HttpResponse, @local.HttpError],
) -> (EmbeddingProviderImpl, Array[@local.HttpRequest]) {
  let requests : Array[@local.HttpRequest] = []
  let provider = match
    EmbeddingProviderImpl::new_with_transport(config, fn(
      _network,
      request,
      _is_cancelled,
    ) {
      requests.push(request)
      response
    }) {
    Ok(provider) => provider
    Err(error) => abort("provider: " + error.message())
  }
  (provider, requests)
}

///|
fn run_embed(
  provider : EmbeddingProviderImpl,
  batch : @spi.EmbeddingBatch,
) -> Result[@spi.EmbeddingResponse, @spi.SpiError] {
  @spi.EmbeddingProvider::embed(
    provider,
    batch,
    @spi.FakeCancellationToken::make(),
  )
}

///|
fn expect_success(
  result : Result[@spi.EmbeddingResponse, @spi.SpiError],
) -> @spi.EmbeddingResponse {
  match result {
    Ok(response) => response
    Err(error) => abort("expected success, got: " + error.message())
  }
}

///|
fn expect_provider_message(
  result : Result[@spi.EmbeddingResponse, @spi.SpiError],
) -> String {
  match result {
    Ok(_) => abort("expected a provider failure")
    Err(@spi.Provider(message)) => message
    Err(error) => abort("expected a provider failure, got: " + error.message())
  }
}

///|
fn expect_dimension_mismatch(
  result : Result[@spi.EmbeddingResponse, @spi.SpiError],
) -> String {
  match result {
    Ok(_) => abort("expected a dimension mismatch")
    Err(@spi.DimensionMismatch(message)) => message
    Err(error) =>
      abort("expected a dimension mismatch, got: " + error.message())
  }
}

///|
fn expect_invalid_argument(
  result : Result[@spi.EmbeddingResponse, @spi.SpiError],
) -> String {
  match result {
    Ok(_) => abort("expected an invalid argument")
    Err(@spi.InvalidArgument(message)) => message
    Err(error) => abort("expected an invalid argument, got: " + error.message())
  }
}

///|
fn expect_cancelled(
  result : Result[@spi.EmbeddingResponse, @spi.SpiError],
) -> Unit {
  match result {
    Ok(_) => abort("expected cancellation")
    Err(@spi.Cancelled) => ()
    Err(error) => abort("expected cancellation, got: " + error.message())
  }
}

///|
fn expect_empty_batch(
  result : Result[@spi.EmbeddingResponse, @spi.SpiError],
) -> Unit {
  match result {
    Ok(_) => abort("expected an empty batch error")
    Err(@spi.EmptyBatch) => ()
    Err(error) =>
      abort("expected an empty batch error, got: " + error.message())
  }
}

///|
fn assert_prefix(message : String, prefix : String) -> Unit {
  if !message.has_prefix(prefix) {
    abort("expected message prefix \"" + prefix + "\", got \"" + message + "\"")
  }
}

///|
fn header_value(request : @local.HttpRequest, name : String) -> String? {
  for entry in request.headers() {
    let (key, value) = entry
    if key.equal_ignore_ascii_case(name) {
      return Some(value)
    }
  }
  None
}

///|
fn request_json(requests : Array[@local.HttpRequest]) -> @json.Json {
  if requests.length() != 1 {
    abort(
      "expected exactly one HTTP request, got " + requests.length().to_string(),
    )
  }
  let body = match requests[0].body() {
    Some(body) => body
    None => abort("request body is missing")
  }
  @json.parse(body) catch {
    _ => abort("request body is not valid JSON: " + body)
  }
}

///|
fn object_field(json : @json.Json, name : String) -> @json.Json {
  match json {
    @json.Json::Object(fields) =>
      match fields.get(name) {
        Some(value) => value
        None => abort("missing JSON field \"" + name + "\"")
      }
    _ => abort("expected a JSON object")
  }
}

///|
fn string_field(json : @json.Json, name : String) -> String {
  match object_field(json, name) {
    @json.Json::String(value) => value
    _ => abort("expected JSON field \"" + name + "\" to be a string")
  }
}

///|
fn number_field(json : @json.Json, name : String) -> Double {
  match object_field(json, name) {
    @json.Json::Number(value, ..) => value
    _ => abort("expected JSON field \"" + name + "\" to be a number")
  }
}

///|
fn array_field(json : @json.Json, name : String) -> Array[@json.Json] {
  match object_field(json, name) {
    @json.Json::Array(values) => values
    _ => abort("expected JSON field \"" + name + "\" to be an array")
  }
}

///|
fn optional_field(json : @json.Json, name : String) -> @json.Json? {
  match json {
    @json.Json::Object(fields) => fields.get(name)
    _ => abort("expected a JSON object")
  }
}

// ---------------------------------------------------------------------------
// Request mapping
// ---------------------------------------------------------------------------

///|
test "request URL, method and headers match the OpenAI embeddings contract" {
  let (provider, requests) = fake_provider(
    trusted_config(),
    ok_response("{\"data\":[{\"index\":0,\"embedding\":[0.5]}]}"),
  )
  let batch = make_batch(["alpha"], None)
  let _ = expect_success(run_embed(provider, batch))
  assert_true(requests.length() == 1, msg="exactly one attempt")
  assert_true(
    requests[0].http_method() == @local.Post,
    msg="embeddings requests are POST",
  )
  assert_true(
    requests[0].url() == "http://127.0.0.1:9/v1/embeddings",
    msg=requests[0].url(),
  )
  assert_true(
    header_value(requests[0], "authorization") == Some("Bearer " + API_KEY),
    msg="bearer authorization uses the in-memory key",
  )
  assert_true(
    header_value(requests[0], "content-type") == Some("application/json"),
    msg="JSON content type",
  )
}

///|
test "request body maps model, input order, count and dimensions" {
  let (provider, requests) = fake_provider(
    trusted_config(),
    ok_response(
      "{\"data\":[{\"index\":0,\"embedding\":[0.5,0.25]},{\"index\":1,\"embedding\":[0.75,0.125]}]}",
    ),
  )
  let batch = make_batch(["first item", "second item"], Some(2))
  let _ = expect_success(run_embed(provider, batch))
  let body = request_json(requests)
  assert_true(
    string_field(body, "model") == "embed-model",
    msg="model comes from the batch",
  )
  let input = array_field(body, "input")
  assert_true(input.length() == 2, msg="one input per batch item")
  match input[0] {
    @json.Json::String(value) =>
      assert_true(value == "first item", msg="input order preserved")
    _ => abort("input[0] must be a string")
  }
  match input[1] {
    @json.Json::String(value) =>
      assert_true(value == "second item", msg="input order preserved")
    _ => abort("input[1] must be a string")
  }
  assert_true(number_field(body, "dimensions") == 2.0, msg="dimensions sent")
}

///|
test "base URL trailing slashes are normalised" {
  let cases : Array[(String, String)] = [
    ("http://127.0.0.1:9", "http://127.0.0.1:9/embeddings"),
    ("http://127.0.0.1:9/", "http://127.0.0.1:9/embeddings"),
    ("http://127.0.0.1:9/v1", "http://127.0.0.1:9/v1/embeddings"),
    ("http://127.0.0.1:9/v1/", "http://127.0.0.1:9/v1/embeddings"),
    ("http://127.0.0.1:9/a/b//", "http://127.0.0.1:9/a/b/embeddings"),
  ]
  for entry in cases {
    let (base_url, expected) = entry
    let (provider, requests) = fake_provider(
      config_at(base_url),
      ok_response("{\"data\":[{\"index\":0,\"embedding\":[0.5]}]}"),
    )
    let _ = expect_success(run_embed(provider, make_batch(["alpha"], None)))
    assert_true(requests[0].url() == expected, msg=requests[0].url())
  }
}

///|
test "dimensions are omitted when the provider does not support them" {
  let config = trusted_config().with_dimensions_support(false)
  let (provider, requests) = fake_provider(
    config,
    ok_response(
      "{\"data\":[{\"index\":0,\"embedding\":[0.5,0.25]},{\"index\":1,\"embedding\":[0.75,0.125]}]}",
    ),
  )
  let _ = expect_success(run_embed(provider, make_batch(["a", "b"], Some(2))))
  let body = request_json(requests)
  match optional_field(body, "dimensions") {
    Some(_) => abort("dimensions must not be sent when unsupported")
    None => ()
  }
}

///|
test "dimensions are omitted when the batch has none" {
  let (provider, requests) = fake_provider(
    trusted_config(),
    ok_response("{\"data\":[{\"index\":0,\"embedding\":[0.5,0.25,0.125]}]}"),
  )
  let _ = expect_success(run_embed(provider, make_batch(["a"], None)))
  let body = request_json(requests)
  match optional_field(body, "dimensions") {
    Some(_) => abort("dimensions must only be sent when the batch carries them")
    None => ()
  }
}

///|
test "an absent api key produces no authorization header" {
  let config = EmbeddingConfig::new(trusted_network()).with_capabilities(
    test_capabilities(4, 16),
  )
  let (provider, requests) = fake_provider(
    config,
    ok_response("{\"data\":[{\"index\":0,\"embedding\":[0.5]}]}"),
  )
  let _ = expect_success(run_embed(provider, make_batch(["a"], None)))
  assert_true(
    header_value(requests[0], "authorization") == None,
    msg="no key means no authorization header",
  )
}

///|
test "the request body never contains the api key" {
  let (provider, requests) = fake_provider(
    trusted_config(),
    ok_response("{\"data\":[{\"index\":0,\"embedding\":[0.5]}]}"),
  )
  let _ = expect_success(run_embed(provider, make_batch(["alpha"], None)))
  let body = match requests[0].body() {
    Some(body) => body
    None => abort("request body is missing")
  }
  assert_true(!body.contains(API_KEY), msg="secret must stay in the header")
}

// ---------------------------------------------------------------------------
// Input validation
// ---------------------------------------------------------------------------

///|
test "an empty batch is EmptyBatch and performs no HTTP exchange" {
  let (provider, requests) = fake_provider(
    trusted_config(),
    ok_response("{\"data\":[]}"),
  )
  let batch = make_batch([], None)
  expect_empty_batch(run_embed(provider, batch))
  assert_true(requests.length() == 0, msg="no request for an empty batch")
}

///|
test "a batch over max_batch_size is InvalidArgument and is never truncated" {
  let (provider, requests) = fake_provider(
    trusted_config(),
    ok_response("{\"data\":[]}"),
  )
  let batch = make_batch(["a", "b", "c", "d", "e"], None)
  let message = expect_invalid_argument(run_embed(provider, batch))
  assert_true(
    message.contains("max_batch_size"),
    msg="error names the configured limit: " + message,
  )
  assert_true(requests.length() == 0, msg="no request for an oversized batch")
}

///|
test "max_dimensions is enforced only when dimensions are sent" {
  let config = trusted_config().with_capabilities(test_capabilities(4, 2))
  let (provider, requests) = fake_provider(
    config,
    ok_response("{\"data\":[{\"index\":0,\"embedding\":[0.5,0.25,0.125]}]}"),
  )
  let message = expect_invalid_argument(
    run_embed(provider, make_batch(["a"], Some(3))),
  )
  assert_true(
    message.contains("max_dimensions"),
    msg="error names the configured limit: " + message,
  )
  assert_true(
    requests.length() == 0,
    msg="no request for an oversized dimension",
  )
}

///|
test "max_dimensions is not applied to omitted dimensions" {
  let config = trusted_config()
    .with_capabilities(test_capabilities(4, 2))
    .with_dimensions_support(false)
  let (provider, _) = fake_provider(
    config,
    ok_response("{\"data\":[{\"index\":0,\"embedding\":[0.5,0.25,0.125]}]}"),
  )
  let _ = expect_success(run_embed(provider, make_batch(["a"], Some(3))))
}

// ---------------------------------------------------------------------------
// Response mapping
// ---------------------------------------------------------------------------

///|
test "vectors are ordered by index, not by array position" {
  let (provider, _) = fake_provider(
    trusted_config(),
    ok_response(
      "{\"model\":\"embed-model\",\"data\":[{\"index\":1,\"embedding\":[0.75,0.125]},{\"index\":0,\"embedding\":[0.5,0.25]}],\"usage\":{\"prompt_tokens\":4,\"total_tokens\":4}}",
    ),
  )
  let response = expect_success(
    run_embed(provider, make_batch(["a", "b"], Some(2))),
  )
  assert_true(response.request_id() == "req-1", msg="request id is echoed")
  let vectors = response.vectors()
  assert_true(vectors.length() == 2, msg="one vector per item")
  let first = vectors[0].values()
  assert_true(first[0] == 0.5, msg="index 0 first")
  assert_true(first[1] == 0.25, msg="index 0 second value")
  match vectors[0].dimension() {
    Some(dimension) => assert_true(dimension == 2, msg="observed dimension")
    None => abort("a decoded vector has a known dimension")
  }
  let second = vectors[1].values()
  assert_true(second[0] == 0.75, msg="index 1 second")
}

///|
test "an element without index keeps its array position" {
  let (provider, _) = fake_provider(
    trusted_config(),
    ok_response(
      "{\"data\":[{\"embedding\":[0.5,0.25]},{\"embedding\":[0.75,0.125]}]}",
    ),
  )
  let response = expect_success(
    run_embed(provider, make_batch(["a", "b"], Some(2))),
  )
  let vectors = response.vectors()
  assert_true(vectors[0].values()[0] == 0.5, msg="first element stays first")
  assert_true(vectors[1].values()[0] == 0.75, msg="second element stays second")
}

///|
test "the response model falls back to the batch model" {
  let (provider, _) = fake_provider(
    trusted_config(),
    ok_response("{\"data\":[{\"index\":0,\"embedding\":[0.5,0.25]}]}"),
  )
  let response = expect_success(run_embed(provider, make_batch(["a"], Some(2))))
  assert_true(
    response.model() == "embed-model",
    msg="missing response model falls back to the batch model",
  )
}

///|
test "a data count mismatch is a fatal_protocol provider failure" {
  let (provider, _) = fake_provider(
    trusted_config(),
    ok_response("{\"data\":[{\"index\":0,\"embedding\":[0.5,0.25]}]}"),
  )
  let message = expect_provider_message(
    run_embed(provider, make_batch(["a", "b"], Some(2))),
  )
  assert_prefix(message, "fatal_protocol|200|0|")
}

///|
test "inconsistent vector lengths are a DimensionMismatch" {
  let (provider, _) = fake_provider(
    trusted_config(),
    ok_response(
      "{\"data\":[{\"index\":0,\"embedding\":[0.5,0.25]},{\"index\":1,\"embedding\":[0.75,0.125,0.0625]}]}",
    ),
  )
  let message = expect_dimension_mismatch(
    run_embed(provider, make_batch(["a", "b"], None)),
  )
  assert_true(
    message.contains("inconsistent lengths"),
    msg="diagnostic names the inconsistency: " + message,
  )
}

///|
test "a provider that ignores the requested dimensions is DimensionMismatch" {
  let (provider, _) = fake_provider(
    trusted_config(),
    ok_response("{\"data\":[{\"index\":0,\"embedding\":[0.5,0.25,0.125]}]}"),
  )
  let message = expect_dimension_mismatch(
    run_embed(provider, make_batch(["a"], Some(2))),
  )
  assert_true(
    message.contains("requested dimensions"),
    msg="diagnostic names the requested dimensions: " + message,
  )
}

///|
test "invalid index permutations are a fatal_protocol provider failure" {
  let (provider, _) = fake_provider(
    trusted_config(),
    ok_response(
      "{\"data\":[{\"index\":1,\"embedding\":[0.5,0.25]},{\"index\":1,\"embedding\":[0.75,0.125]}]}",
    ),
  )
  let message = expect_provider_message(
    run_embed(provider, make_batch(["a", "b"], Some(2))),
  )
  assert_prefix(message, "fatal_protocol|200|0|")
}

///|
test "a non-numeric embedding value is a fatal_protocol provider failure" {
  let (provider, _) = fake_provider(
    trusted_config(),
    ok_response("{\"data\":[{\"index\":0,\"embedding\":[\"nope\"]}]}"),
  )
  let message = expect_provider_message(
    run_embed(provider, make_batch(["a"], None)),
  )
  assert_prefix(message, "fatal_protocol|200|0|")
}

///|
test "an empty embedding vector is a fatal_protocol provider failure" {
  let (provider, _) = fake_provider(
    trusted_config(),
    ok_response("{\"data\":[{\"index\":0,\"embedding\":[]}]}"),
  )
  let message = expect_provider_message(
    run_embed(provider, make_batch(["a"], None)),
  )
  assert_prefix(message, "fatal_protocol|200|0|")
}

///|
test "malformed JSON is a fatal_protocol provider failure" {
  let (provider, _) = fake_provider(trusted_config(), ok_response("not json"))
  let message = expect_provider_message(
    run_embed(provider, make_batch(["a"], None)),
  )
  assert_prefix(message, "fatal_protocol|200|0|")
}

///|
test "a missing data array is a fatal_protocol provider failure" {
  let (provider, _) = fake_provider(
    trusted_config(),
    ok_response("{\"model\":\"embed-model\"}"),
  )
  let message = expect_provider_message(
    run_embed(provider, make_batch(["a"], None)),
  )
  assert_prefix(message, "fatal_protocol|200|0|")
}

// ---------------------------------------------------------------------------
// Usage mapping
// ---------------------------------------------------------------------------

///|
test "usage tokens become a non-estimated Usage" {
  let (provider, _) = fake_provider(
    trusted_config(),
    ok_response(
      "{\"data\":[{\"index\":0,\"embedding\":[0.5,0.25]}],\"usage\":{\"prompt_tokens\":5,\"total_tokens\":7}}",
    ),
  )
  let response = expect_success(run_embed(provider, make_batch(["a"], Some(2))))
  let usage = response.usage()
  assert_true(usage.input_tokens() == 5, msg="prompt tokens")
  assert_true(usage.output_tokens() == 2, msg="total minus prompt")
  assert_true(usage.total_tokens() == 7, msg="total tokens")
  assert_true(
    !response.usage_estimated(),
    msg="reported usage is not estimated",
  )
}

///|
test "missing usage is estimated conservatively" {
  let (provider, _) = fake_provider(
    trusted_config(),
    ok_response("{\"data\":[{\"index\":0,\"embedding\":[0.5,0.25]}]}"),
  )
  let response = expect_success(run_embed(provider, make_batch(["a"], Some(2))))
  let usage = response.usage()
  assert_true(response.usage_estimated(), msg="missing usage is estimated")
  assert_true(usage.input_tokens() == 0, msg="no invented prompt tokens")
  assert_true(usage.output_tokens() == 0, msg="no invented output tokens")
  assert_true(usage.total_tokens() == 0, msg="no invented total tokens")
}

///|
test "an inconsistent usage total is estimated" {
  let (provider, _) = fake_provider(
    trusted_config(),
    ok_response(
      "{\"data\":[{\"index\":0,\"embedding\":[0.5,0.25]}],\"usage\":{\"prompt_tokens\":5,\"total_tokens\":3}}",
    ),
  )
  let response = expect_success(run_embed(provider, make_batch(["a"], Some(2))))
  let usage = response.usage()
  assert_true(response.usage_estimated(), msg="inconsistent usage is estimated")
  assert_true(usage.input_tokens() == 5, msg="prompt tokens retained")
  assert_true(usage.output_tokens() == 0, msg="output is a non-negative floor")
  assert_true(
    usage.total_tokens() == 5,
    msg="total falls back to prompt tokens",
  )
}

// ---------------------------------------------------------------------------
// HTTP failure classification (frozen `class|status|retry_after|detail` form)
// ---------------------------------------------------------------------------

///|
test "HTTP 429 is classified as retryable_rate_limit with Retry-After" {
  let (provider, _) = fake_provider(
    trusted_config(),
    status_response(429, [("retry-after", "2")], ""),
  )
  let message = expect_provider_message(
    run_embed(provider, make_batch(["a"], None)),
  )
  assert_prefix(message, "retryable_rate_limit|429|2000|")
}

///|
test "HTTP 503 is classified as retryable_server" {
  let (provider, _) = fake_provider(
    trusted_config(),
    status_response(503, [], ""),
  )
  let message = expect_provider_message(
    run_embed(provider, make_batch(["a"], None)),
  )
  assert_prefix(message, "retryable_server|503|0|")
}

///|
test "HTTP 401 is classified as fatal_auth" {
  let (provider, _) = fake_provider(
    trusted_config(),
    status_response(401, [], ""),
  )
  let message = expect_provider_message(
    run_embed(provider, make_batch(["a"], None)),
  )
  assert_prefix(message, "fatal_auth|401|0|")
}

///|
test "HTTP 400 is classified as fatal_request" {
  let (provider, _) = fake_provider(
    trusted_config(),
    status_response(400, [], ""),
  )
  let message = expect_provider_message(
    run_embed(provider, make_batch(["a"], None)),
  )
  assert_prefix(message, "fatal_request|400|0|")
}

///|
test "a transport timeout keeps the retryable_timeout classification" {
  let (provider, _) = fake_provider(
    trusted_config(),
    failed_exchange(@local.Timeout(1500)),
  )
  let message = expect_provider_message(
    run_embed(provider, make_batch(["a"], None)),
  )
  assert_prefix(message, "retryable_timeout|0|0|")
}

///|
test "a transport failure keeps the fatal_transport classification" {
  let (provider, _) = fake_provider(
    trusted_config(),
    failed_exchange(@local.Transport("connection refused")),
  )
  let message = expect_provider_message(
    run_embed(provider, make_batch(["a"], None)),
  )
  assert_prefix(message, "fatal_transport|0|0|")
}

///|
test "an exchange cancelled by the transport maps to SpiError::Cancelled" {
  let (provider, _) = fake_provider(
    trusted_config(),
    failed_exchange(@local.Cancelled),
  )
  expect_cancelled(run_embed(provider, make_batch(["a"], None)))
}

///|
test "provider failures never echo the api key" {
  let cases : Array[Result[@local.HttpResponse, @local.HttpError]] = [
    status_response(401, [], "invalid api key " + API_KEY),
    status_response(500, [], ""),
    ok_response("not json"),
  ]
  for response in cases {
    let (provider, _) = fake_provider(trusted_config(), response)
    let message = expect_provider_message(
      run_embed(provider, make_batch(["a"], None)),
    )
    assert_true(!message.contains(API_KEY), msg="secret leaked: " + message)
    assert_true(!message.contains("Bearer"), msg="header leaked: " + message)
  }
}

// ---------------------------------------------------------------------------
// Cancellation
// ---------------------------------------------------------------------------

///|
test "a pre-cancelled token returns Cancelled without an HTTP exchange" {
  let (provider, requests) = fake_provider(
    trusted_config(),
    ok_response("{\"data\":[{\"index\":0,\"embedding\":[0.5]}]}"),
  )
  let token = @spi.FakeCancellationToken::make()
  token.cancel()
  let result = @spi.EmbeddingProvider::embed(
    provider,
    make_batch(["a"], None),
    token,
  )
  expect_cancelled(result)
  assert_true(requests.length() == 0, msg="cancelled before send")
}

///|
test "the transport receives the network config and a live cancellation probe" {
  let token = @spi.FakeCancellationToken::make()
  let mut probe_seen = false
  let provider = match
    EmbeddingProviderImpl::new_with_transport(trusted_config(), fn(
      network,
      _request,
      is_cancelled,
    ) {
      // The unified seam must receive the trusted network configuration.
      if network.base_url() != "http://127.0.0.1:9/v1" {
        abort("the transport must receive the configured NetworkConfig")
      }
      match is_cancelled {
        Some(predicate) => {
          probe_seen = true
          // The probe is bound to the live token: cancelling now makes it true.
          token.cancel()
          if !predicate() {
            abort(
              "the transport cancellation probe must observe the live token",
            )
          }
        }
        None => abort("the adapter must pass a cancellation probe")
      }
      ok_response("{\"data\":[{\"index\":0,\"embedding\":[0.5]}]}")
    }) {
    Ok(provider) => provider
    Err(error) => abort("provider: " + error.message())
  }
  let result = @spi.EmbeddingProvider::embed(
    provider,
    make_batch(["a"], None),
    token,
  )
  expect_cancelled(result)
  assert_true(probe_seen, msg="the transport must receive a cancellation probe")
}

// ---------------------------------------------------------------------------
// Configuration validation / capabilities
// ---------------------------------------------------------------------------

///|
test "declared capabilities are read from configuration" {
  let provider = match EmbeddingProviderImpl::new(trusted_config()) {
    Ok(provider) => provider
    Err(error) => abort("provider: " + error.message())
  }
  let capabilities = @spi.EmbeddingProvider::capabilities(provider)
  assert_true(capabilities.max_batch_size == 4, msg="max_batch_size")
  assert_true(capabilities.max_dimensions == 16, msg="max_dimensions")
  assert_true(!capabilities.supports_normalization, msg="normalization")
}

///|
test "invalid capabilities are rejected at construction" {
  let bad_batch = trusted_config().with_capabilities(test_capabilities(0, 16))
  match EmbeddingProviderImpl::new(bad_batch) {
    Ok(_) => abort("max_batch_size = 0 must be rejected")
    Err(@spi.InvalidArgument(message)) =>
      assert_true(message.contains("max_batch_size"), msg=message)
    Err(error) => abort("unexpected error: " + error.message())
  }
  let bad_dimensions = trusted_config().with_capabilities(
    test_capabilities(4, -1),
  )
  match EmbeddingProviderImpl::new(bad_dimensions) {
    Ok(_) => abort("negative max_dimensions must be rejected")
    Err(@spi.InvalidArgument(message)) =>
      assert_true(message.contains("max_dimensions"), msg=message)
    Err(error) => abort("unexpected error: " + error.message())
  }
}

///|
test "an empty or control-character api key is rejected" {
  let empty_key = trusted_config().with_api_key("  ")
  match EmbeddingProviderImpl::new(empty_key) {
    Ok(_) => abort("empty api key must be rejected")
    Err(@spi.InvalidArgument(message)) =>
      assert_true(message.contains("api_key"), msg=message)
    Err(error) => abort("unexpected error: " + error.message())
  }
  let control_key = trusted_config().with_api_key("sk-\u{0}leak")
  match EmbeddingProviderImpl::new(control_key) {
    Ok(_) => abort("control characters in the api key must be rejected")
    Err(@spi.InvalidArgument(message)) =>
      assert_true(message.contains("control character"), msg=message)
    Err(error) => abort("unexpected error: " + error.message())
  }
}

///|
test "the configuration exposes the trusted network and defaults" {
  let config = trusted_config()
  assert_true(
    config.network().base_url() == "http://127.0.0.1:9/v1",
    msg="base URL",
  )
  assert_true(
    config.default_model() == Some("embed-fallback-model"),
    msg="default model",
  )
  assert_true(config.supports_dimensions(), msg="dimensions support")
  assert_true(!config.capabilities().supports_normalization, msg="capabilities")
}
