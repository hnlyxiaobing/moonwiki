// platform/model_gemini: Google Gemini native `generateContent` adapter
// (api:spi@v2 `ModelProvider`).
//
// The adapter performs exactly one HTTP attempt (no retries: retry policy is
// owned by app/runner), keeps the API key in an in-memory `x-goog-api-key`
// request header (never in the URL/query), and reports every expected failure
// as a `Result`/`SpiError` value (no panic or abort). See `moon.pkg` for the
// full mapping contract.

///|
/// The API version + resource path segment prepended to the configured base
/// URL. `base_url` is the Gemini service root (an optional path prefix is kept
/// verbatim); one trailing `/` is tolerated and normalised away.
const GEMINI_MODELS_PATH : String = "/v1beta/models/"

///|
/// The method suffix appended after the model resource name.
const GEMINI_GENERATE_SUFFIX : String = ":generateContent"

///|
/// Upper bound for a normalised model name (a single URL path segment).
const MAX_MODEL_NAME_LENGTH : Int32 = 200

///|
/// Trusted, in-memory configuration for the Gemini adapter.
///
/// * `network` is an already-validated `@local.NetworkConfig` (base URL,
///   timeout, proxy, CA bundle) that only comes from user-level trusted
///   configuration.
/// * `api_key` is an in-memory secret. It is sent only in the
///   `x-goog-api-key` request header; it is never rendered by this package and
///   is absent from every error string. A missing or unusable key is rejected
///   by [`GeminiProvider::new`].
/// * `default_model` is the fallback model name used when a caller leaves the
///   SPI request model empty. The frozen `ModelRequest::make` rejects empty
///   model names, so the assembly root normally resolves the default model
///   before building a request; the fallback is retained as defence in depth.
/// * `capabilities` is declared by trusted configuration. The adapter never
///   infers or hard-codes model names, limits or prices.
///
/// Every field is private: there is no public accessor for the credential and
/// the type intentionally does not derive `Debug`, so a key can never be read
/// or rendered from outside this package. Inspect `capabilities` through
/// [`GeminiProvider::capabilities`]; everything else is consumed internally.
pub struct GeminiConfig {
  priv network : @local.NetworkConfig
  priv api_key : String?
  priv default_model : String?
  priv capabilities : @spi.ModelCapabilities
}

///|
/// Build a configuration from trusted values.
///
/// `api_key` is `None` when the caller wants no `x-goog-api-key` header, but
/// [`GeminiProvider::new`] still rejects a missing/unusable key because the
/// Gemini `generateContent` endpoint always needs one. There are no public
/// accessors: the credential stays inside the package.
pub fn GeminiConfig::make(
  network : @local.NetworkConfig,
  api_key : String?,
  default_model : String?,
  capabilities : @spi.ModelCapabilities,
) -> GeminiConfig {
  GeminiConfig::{ network, api_key, default_model, capabilities, }
}

///|
/// The Gemini `generateContent` `ModelProvider` implementation.
///
/// `transport` is the private, single-attempt HTTP seam. The production
/// constructor wires it to [`@local.send_http`]; whitebox tests inject a fake
/// transport so no socket or async event loop is ever involved. It is not part
/// of the public API.
///
/// The seam signature is the shared provider transport shape
/// `(NetworkConfig, HttpRequest, cancellation probe) -> Result`; the network
/// configuration is passed on every call and the cancellation probe is handed
/// to `send_http` so an in-flight exchange can be cancelled.
pub struct GeminiProvider {
  priv config : GeminiConfig
  priv transport : (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
    @local.HttpResponse,
    @local.HttpError,
  ]
}

///|
/// Build a provider from trusted configuration.
///
/// Returns [`@spi.InvalidArgument`] (never a panic) when the in-memory API key
/// is missing/unusable or the configured default model is not a single safe URL
/// path segment. The `base_url` itself was validated when the
/// `@local.NetworkConfig` was created.
pub fn GeminiProvider::new(
  config : GeminiConfig,
) -> Result[GeminiProvider, @spi.SpiError] {
  // Exactly one exchange; `send_http` itself never retries. The cancellation
  // probe is forwarded so a cancellation that lands while the exchange is in
  // flight cancels it (and is also re-checked after the transport returns).
  GeminiProvider::new_with_transport(config, fn(
    network : @local.NetworkConfig,
    request : @local.HttpRequest,
    is_cancelled : (() -> Bool)?,
  ) {
    @local.send_http(network, request, is_cancelled)
  })
}

///|
/// Package-private constructor: same validation as [`GeminiProvider::new`] with
/// an injected single-attempt transport. Whitebox tests use it to substitute a
/// fake transport; it is not part of the public API.
fn GeminiProvider::new_with_transport(
  config : GeminiConfig,
  transport : (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
    @local.HttpResponse,
    @local.HttpError,
  ],
) -> Result[GeminiProvider, @spi.SpiError] {
  match validate_config(config) {
    Ok(_) => Ok(GeminiProvider::{ config, transport, })
    Err(error) => Err(error)
  }
}

///|
/// Validate the trusted configuration. Error messages never echo the key, the
/// base URL or the model name.
fn validate_config(config : GeminiConfig) -> Result[Unit, @spi.SpiError] {
  match config.api_key {
    Some(key) =>
      if !is_usable_api_key(key) {
        return Err(
          @spi.InvalidArgument(
            "gemini api_key must be a non-empty in-memory value without whitespace or control characters",
          ),
        )
      }
    None => return Err(@spi.InvalidArgument("gemini api_key is required"))
  }
  match config.default_model {
    Some(model) =>
      match normalize_model_name(model) {
        Ok(_) => ()
        Err(reason) =>
          return Err(@spi.InvalidArgument("gemini default_model " + reason))
      }
    None => ()
  }
  Ok(())
}

///|
/// Whether the in-memory key can be placed in an HTTP header value at all: it
/// must be non-empty and contain no whitespace or control characters. The value
/// itself is never rendered.
fn is_usable_api_key(key : String) -> Bool {
  if key.length() == 0 {
    return false
  }
  for c in key {
    let code = c.to_int()
    if code <= 0x20 || code == 0x7f {
      return false
    }
  }
  true
}

///|
/// The declared capabilities of the configured model.
pub fn GeminiProvider::capabilities(
  self : GeminiProvider,
) -> @spi.ModelCapabilities {
  self.config.capabilities
}

///|
/// Frozen SPI implementation (`api:spi@v2`). Forwards to the inherent method
/// below; adds no behaviour.
pub impl @spi.ModelProvider for GeminiProvider with fn capabilities(
  self : GeminiProvider,
) -> @spi.ModelCapabilities {
  GeminiProvider::capabilities(self)
}

///|
/// Perform exactly one Gemini `generateContent` exchange.
///
/// Cancellation is observed before the attempt (no request is sent when the
/// token is already cancelled), forwarded to the transport as a polled
/// predicate (so the synchronous HTTP client can cancel the exchange in
/// flight), and re-checked when the transport returns (an in-flight
/// cancellation discards the response and reports [`@spi.Cancelled`]). Failures
/// use the frozen encoding:
///
/// * a cancelled token / `HttpError::Cancelled` -> `SpiError::Cancelled`;
/// * any other transport error -> `SpiError::Provider(provider_message)`;
/// * a non-2xx HTTP status -> `SpiError::Provider(encode_provider_failure)`;
/// * a malformed success body -> `SpiError::Provider(fatal_protocol encoding)`.
pub fn[T : @spi.CancellationToken] GeminiProvider::complete(
  self : GeminiProvider,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  let model = match resolve_model_name(self.config, request.model()) {
    Ok(model) => model
    Err(error) => return Err(error)
  }
  let body = match build_request_body(request) {
    Ok(body) => body
    Err(error) => return Err(error)
  }
  let key = match self.config.api_key {
    Some(key) => key
    None => return Err(@spi.InvalidArgument("gemini api_key is required"))
  }
  let url = generate_content_url(self.config.network.base_url(), model)
  let headers : Array[(String, String)] = [
    ("content-type", "application/json"),
    ("x-goog-api-key", key),
  ]
  let http_request = match
    @local.HttpRequest::make(@local.Post, url, headers~, body~) {
    Ok(http_request) => http_request
    Err(error) => return Err(@spi.Provider(error.provider_message()))
  }
  let response = match
    (self.transport)(
      self.config.network,
      http_request,
      Some(fn() -> Bool { cancel.is_cancelled() }),
    ) {
    Ok(response) => response
    Err(@local.Cancelled) => return Err(@spi.Cancelled)
    Err(error) => return Err(@spi.Provider(error.provider_message()))
  }
  // Defence in depth: a fake transport (or a client that stops polling) may
  // return a response for an already-cancelled token; never surface it.
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  if !response.is_success() {
    return Err(provider_failure(response))
  }
  parse_success_response(response)
}

///|
/// Frozen SPI implementation (`api:spi@v2`). Forwards to the inherent method
/// above; adds no behaviour.
pub impl @spi.ModelProvider for GeminiProvider with fn[
  T : @spi.CancellationToken,
] complete(self : GeminiProvider, request : @spi.ModelRequest, cancel : T) -> Result[
  @spi.ModelResponse,
  @spi.SpiError,
] {
  GeminiProvider::complete(self, request, cancel)
}

// ---------------------------------------------------------------------------
// Request construction
// ---------------------------------------------------------------------------

///|
/// Resolve the effective model name: the SPI request model when present, else
/// the configured `default_model`, then normalise it into one safe path segment.
fn resolve_model_name(
  config : GeminiConfig,
  requested : String,
) -> Result[String, @spi.SpiError] {
  let raw = if requested.length() > 0 {
    requested
  } else {
    match config.default_model {
      Some(model) => model
      None =>
        return Err(
          @spi.InvalidArgument(
            "gemini model name is empty and no default_model is configured",
          ),
        )
    }
  }
  match normalize_model_name(raw) {
    Ok(model) => Ok(model)
    Err(_) =>
      Err(
        @spi.InvalidArgument(
          "gemini model name is not a single safe URL path segment",
        ),
      )
  }
}

///|
/// Normalise a Gemini model name into one URL path segment.
///
/// Deterministic rule: trim surrounding whitespace, strip a single leading
/// `models/` resource prefix (Gemini accepts both `gemini-1.5-pro` and
/// `models/gemini-1.5-pro`), then require the remainder to be non-empty and to
/// consist only of ASCII letters, digits, `.`, `_` and `-`, at most
/// [`MAX_MODEL_NAME_LENGTH`] characters and without a `..` sequence. Anything
/// else (additional `/`, `:`, `?`, `#`, `%`, whitespace, non-ASCII) is rejected
/// so the model name can never introduce a new path segment or query parameter.
fn normalize_model_name(raw : String) -> Result[String, String] {
  let trimmed = raw.trim().to_owned()
  if trimmed.length() == 0 {
    return Err("is empty")
  }
  let stripped = if trimmed.has_prefix("models/") {
    trimmed[7:].to_owned()
  } else {
    trimmed
  }
  if stripped.length() == 0 {
    return Err("is empty after removing the 'models/' prefix")
  }
  if stripped.length() > MAX_MODEL_NAME_LENGTH {
    return Err("is too long")
  }
  if stripped.contains("..") {
    return Err("must not contain '..'")
  }
  for c in stripped {
    let code = c.to_int()
    let is_alphanumeric = (code >= 48 && code <= 57) ||
      (code >= 65 && code <= 90) ||
      (code >= 97 && code <= 122)
    if !is_alphanumeric && c != '-' && c != '_' && c != '.' {
      return Err(
        "contains a character that is not allowed in a URL path segment",
      )
    }
  }
  Ok(stripped)
}

///|
/// Build the request URL. `base_url` is the trusted service root (a path prefix
/// is preserved); trailing `/` characters are normalised so the result always
/// contains exactly one separator. The model segment has already been validated
/// by [`normalize_model_name`], so no unescaped injection surface remains.
fn generate_content_url(base_url : String, model : String) -> String {
  let mut root = base_url
  while root.length() > 0 && root.has_suffix("/") {
    root = root[:root.length() - 1].to_owned()
  }
  root + GEMINI_MODELS_PATH + model + GEMINI_GENERATE_SUFFIX
}

///|
/// Build the `generateContent` request body.
///
/// * `contents` entries are `{role: "user" | "model", parts: [{text}]}`;
///   assistant messages use Gemini's `"model"` role.
/// * Every `System` message is moved to `systemInstruction.parts[0].text`
///   (multiple system messages are joined with a blank line), because native
///   `generateContent` has no system role inside `contents`.
/// * `Tool` messages are rejected: this adapter does not declare tools, so
///   mapping a tool result onto a user turn would silently change its meaning.
/// * `generationConfig` carries `temperature` / `maxOutputTokens` only when the
///   SPI request provides them, and `responseMimeType = "application/json"`
///   when a schema is requested. The schema text itself is not forwarded.
/// * `revision` and `language` are SPI bookkeeping and are never sent on the
///   wire.
fn build_request_body(
  request : @spi.ModelRequest,
) -> Result[String, @spi.SpiError] {
  let contents : Array[@json.Json] = []
  let system_texts : Array[String] = []
  for message in request.messages() {
    match message.role() {
      @spi.System => system_texts.push(message.content())
      @spi.User => contents.push(gemini_content("user", message.content()))
      @spi.Assistant =>
        contents.push(gemini_content("model", message.content()))
      @spi.Tool =>
        return Err(
          @spi.InvalidArgument("gemini adapter does not support tool messages"),
        )
    }
  }
  if contents.length() == 0 {
    return Err(
      @spi.InvalidArgument(
        "gemini adapter requires at least one user or assistant message",
      ),
    )
  }
  let body : Map[String, @json.Json] = Map([])
  body["contents"] = @json.Json::array(contents)
  if system_texts.length() > 0 {
    let instruction : Map[String, @json.Json] = Map([])
    instruction["parts"] = @json.Json::array([
      gemini_part(join_texts(system_texts, "\n\n")),
    ])
    body["systemInstruction"] = @json.Json::object(instruction)
  }
  let generation : Map[String, @json.Json] = Map([])
  match request.temperature() {
    Some(temperature) =>
      generation["temperature"] = @json.Json::number(temperature)
    None => ()
  }
  match request.max_output_tokens() {
    Some(max_tokens) =>
      generation["maxOutputTokens"] = @json.Json::number(max_tokens.to_double())
    None => ()
  }
  if request.schema() is Some(_) {
    generation["responseMimeType"] = @json.Json::string("application/json")
  }
  if generation.length() > 0 {
    body["generationConfig"] = @json.Json::object(generation)
  }
  Ok(@json.Json::object(body).stringify())
}

///|
/// A Gemini `Content` object: a role plus one text part.
fn gemini_content(role : String, text : String) -> @json.Json {
  let content : Map[String, @json.Json] = Map([])
  content["role"] = @json.Json::string(role)
  content["parts"] = @json.Json::array([gemini_part(text)])
  @json.Json::object(content)
}

///|
/// A Gemini `Part` object carrying plain text.
fn gemini_part(text : String) -> @json.Json {
  let part : Map[String, @json.Json] = Map([])
  part["text"] = @json.Json::string(text)
  @json.Json::object(part)
}

///|
/// Join strings with a separator (the stdlib exposes no `join` helper).
fn join_texts(texts : Array[String], separator : String) -> String {
  let builder = StringBuilder()
  for index, text in texts {
    if index > 0 {
      builder.write_string(separator)
    }
    builder.write_string(text)
  }
  builder.to_string()
}
