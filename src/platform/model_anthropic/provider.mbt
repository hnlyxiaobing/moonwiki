// platform/model_anthropic: the Anthropic Messages API `ModelProvider` adapter.
//
// One call is exactly one HTTP exchange. The adapter never retries: a failed
// `complete` is reported as `Err` and the retry decision (with budget
// reservation) belongs to `app/runner`. Every transport failure is classified
// with `platform:local`'s frozen `RetryClass` encoding
// (`<class>|<http_status>|<retry_after_ms>|<redacted_detail>`) so the runner
// can parse the first three `|`-separated segments.
//
// Cancellation: the token is checked before any network I/O (`Cancelled` short
// circuits with no request built or sent), is forwarded to the transport as a
// live `() -> Bool` predicate so a request can be aborted while it is in
// flight, and is re-checked after the exchange. `HttpError::Cancelled` from the
// transport is mapped back to `SpiError::Cancelled`. SPI `complete` is
// synchronous, so the transport itself is the single-attempt synchronous
// `send_http`.
//
// Secret handling: the API key only ever lives in the in-memory `x-api-key`
// request header. Errors use `HttpError::provider_message()` /
// `encode_provider_failure(...)` with fixed redacted details -- never a header
// value, never a URL query, never a response body.

///|
/// The frozen Anthropic API version header value.
const ANTHROPIC_VERSION : String = "2023-06-01"

///|
/// The Messages API path appended to `NetworkConfig::base_url()`.
const MESSAGES_PATH : String = "/v1/messages"

///|
/// The Anthropic Messages API `ModelProvider` adapter.
///
/// The `transport` seam is private: it is the L0 test injection point (a fake
/// transport returns a canned `HttpResponse`) and is deliberately not part of
/// the public surface, so this package exposes exactly the SPI plus
/// [`AnthropicProvider::new`]. The production default calls
/// `@local.send_http`, the single-attempt synchronous `platform:local`
/// exchange, and forwards the caller's in-flight cancellation predicate.
///
/// The seam takes the `NetworkConfig` explicitly (instead of capturing it in a
/// closure) so the fake transport can assert which trusted network it was
/// handed and so the production closure is a thin wrapper over `send_http`.
pub struct AnthropicProvider {
  priv config : AnthropicConfig
  priv transport : (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
    @local.HttpResponse,
    @local.HttpError,
  ]
}

///|
/// Build the adapter from trusted, already-validated configuration.
///
/// Rejects an explicitly empty in-memory API key and negative capability
/// limits (`InvalidArgument`, no network I/O). The mandatory `max_tokens`
/// fallback is validated per request: a request that supplies its own positive
/// `max_output_tokens` works even when the configured capability default is
/// unset.
pub fn AnthropicProvider::new(
  config : AnthropicConfig,
) -> Result[AnthropicProvider, @spi.SpiError] {
  // Production transport: exactly one synchronous `platform:local` HTTP
  // exchange. `complete` hands over its live cancellation predicate, which
  // `send_http` polls while the exchange is in flight; nothing here retries.
  AnthropicProvider::new_with_transport(config, fn(
    network : @local.NetworkConfig,
    request : @local.HttpRequest,
    is_cancelled : (() -> Bool)?,
  ) {
    @local.send_http(network, request, is_cancelled)
  })
}

///|
/// Build the adapter with an injected transport.
///
/// Private by design (the fifth-range "Port" redline): only the offline
/// whitebox L0 suite may call this, so the public `.mbti` never widens the
/// frozen SPI with a test seam.
fn AnthropicProvider::new_with_transport(
  config : AnthropicConfig,
  transport : (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
    @local.HttpResponse,
    @local.HttpError,
  ],
) -> Result[AnthropicProvider, @spi.SpiError] {
  // The package-private field is used here so the secret never needs a public
  // accessor; only this validation branch reads the key value.
  match config.api_key {
    Some(key) =>
      if key.length() == 0 {
        return Err(
          @spi.SpiError::InvalidArgument("anthropic api_key must not be empty"),
        )
      }
    None => ()
  }
  let capabilities = config.capabilities()
  if capabilities.max_input_tokens < 0 ||
    capabilities.max_output_tokens < 0 ||
    capabilities.context_window < 0 {
    return Err(
      @spi.SpiError::InvalidArgument("anthropic capability limits must be >= 0"),
    )
  }
  Ok(AnthropicProvider::{ config, transport, })
}

///|
/// Derive the Messages API URL from the configured base URL.
///
/// `base_url` may carry a path prefix (a gateway deployment); trailing slashes
/// are normalised so the result is `<origin><prefix>/v1/messages`. The origin
/// itself is never replaced, and `HttpRequest::make` re-validates that the
/// request targets the configured origin.
fn messages_url(network : @local.NetworkConfig) -> String {
  let mut base = network.base_url()
  while base.length() > 1 && base.has_suffix("/") {
    base = base[:base.length() - 1].to_owned()
  }
  base + MESSAGES_PATH
}

///|
/// Build the request headers: the frozen API version, the JSON content type and,
/// only when configured, the in-memory API key. Header values never appear in
/// diagnostics (`HttpRequest::describe` renders header names only).
fn request_headers(api_key : String?) -> Array[(String, String)] {
  let headers : Array[(String, String)] = []
  headers.push(("anthropic-version", ANTHROPIC_VERSION))
  headers.push(("content-type", "application/json"))
  match api_key {
    Some(key) => headers.push(("x-api-key", key))
    None => ()
  }
  headers
}

///|
/// Resolve the model id sent on the wire.
///
/// A non-empty request model always wins. `config.default_model` is a defensive
/// fallback for an empty request model; the SPI validates that a request model
/// is non-empty, so this branch is unreachable for a well-formed
/// `ModelRequest`.
fn effective_model(
  config : AnthropicConfig,
  request : @spi.ModelRequest,
) -> Result[String, @spi.SpiError] {
  let model = request.model()
  if model.length() > 0 {
    return Ok(model)
  }
  match config.default_model() {
    Some(fallback) =>
      if fallback.length() > 0 {
        Ok(fallback)
      } else {
        Err(@spi.SpiError::InvalidArgument("anthropic model is empty"))
      }
    None => Err(@spi.SpiError::InvalidArgument("anthropic model is empty"))
  }
}

///|
/// Resolve the mandatory `max_tokens` value.
///
/// A positive `request.max_output_tokens` wins; otherwise the configured
/// capability default is used. A request that leaves both unavailable is an
/// `InvalidArgument` before any network I/O -- the adapter never fabricates a
/// token limit.
fn resolve_max_tokens(
  config : AnthropicConfig,
  request : @spi.ModelRequest,
) -> Result[Int32, @spi.SpiError] {
  match request.max_output_tokens() {
    Some(value) =>
      if value > 0 {
        Ok(value)
      } else {
        Err(
          @spi.SpiError::InvalidArgument(
            "anthropic max_output_tokens must be positive",
          ),
        )
      }
    None => {
      let fallback = config.capabilities().max_output_tokens
      if fallback > 0 {
        Ok(fallback)
      } else {
        Err(
          @spi.SpiError::InvalidArgument(
            "anthropic max_output_tokens is required: the request has none and no positive capability default is configured",
          ),
        )
      }
    }
  }
}

///|
/// The declared capabilities of this provider.
///
/// Limits come from trusted configuration, but the two flags are owned by the
/// adapter and are always `false`: the Messages API has no native JSON mode
/// (`schema` is ignored and JSON is validated by the usecases layer) and this
/// adapter sends no tool definitions. Claiming either would be dishonest to the
/// caller.
pub impl @spi.ModelProvider for AnthropicProvider with fn capabilities(
  self : AnthropicProvider,
) -> @spi.ModelCapabilities {
  let declared = self.config.capabilities()
  @spi.ModelCapabilities::{
    max_input_tokens: declared.max_input_tokens,
    max_output_tokens: declared.max_output_tokens,
    context_window: declared.context_window,
    supports_tools: false,
    supports_structured_output: false,
  }
}

///|
/// Run exactly one Messages API call.
///
/// Steps: cancellation check -> local request validation (`model`,
/// `max_tokens`, at least one user/assistant turn) -> one transport exchange
/// with the live cancellation predicate -> post-exchange cancellation check ->
/// status classification on failure -> response parsing on success. No retry,
/// no fallback, no prompt rewriting.
///
/// The `schema`, `revision` and `language` request fields are intentionally not
/// sent: the Messages API has no native JSON mode and no revision/channel
/// parameter. `schema` semantics remain with the usecases layer (strict JSON in
/// a fenced prompt), so `supports_structured_output` is reported as `false`.
pub impl @spi.ModelProvider for AnthropicProvider with fn[
  T : @spi.CancellationToken,
] complete(self : AnthropicProvider, request : @spi.ModelRequest, cancel : T) -> Result[
  @spi.ModelResponse,
  @spi.SpiError,
] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  let model = match effective_model(self.config, request) {
    Ok(model) => model
    Err(error) => return Err(error)
  }
  let max_tokens = match resolve_max_tokens(self.config, request) {
    Ok(max_tokens) => max_tokens
    Err(error) => return Err(error)
  }
  let wire_messages = collect_wire_messages(request.messages())
  if wire_messages.length() == 0 {
    return Err(
      @spi.SpiError::InvalidArgument(
        "anthropic request needs at least one user or assistant message",
      ),
    )
  }
  let body = build_request_body(
    model,
    max_tokens,
    join_system_messages(request.messages()),
    wire_messages,
    request.temperature(),
  )
  let http_request = match
    @local.HttpRequest::make(
      @local.HttpMethod::Post,
      messages_url(self.config.network()),
      headers=request_headers(self.config.api_key),
      body~,
    ) {
    Ok(http_request) => http_request
    Err(error) => return Err(provider_failure(error))
  }
  let response = match
    (self.transport)(
      self.config.network(),
      http_request,
      Some(fn() -> Bool { cancel.is_cancelled() }),
    ) {
    Ok(response) => response
    Err(error) => return Err(provider_failure(error))
  }
  // A token that fired while the exchange was in flight wins over the
  // response: the caller asked to stop, so no work is reported as completed.
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  if !response.is_success() {
    let status = response.status()
    let detail = "anthropic messages API returned HTTP " + status.to_string()
    return Err(
      @spi.SpiError::Provider(
        @local.encode_provider_failure(
          @local.classify_status(status),
          status,
          response.retry_after_ms(),
          detail,
        ),
      ),
    )
  }
  parse_model_response(response.status(), response.body())
}

///|
/// Map a failed transport exchange onto the SPI error surface.
///
/// Cancellation is a distinct `SpiError::Cancelled`; every other classified
/// failure becomes `SpiError::Provider` carrying the frozen
/// `<class>|<status>|<retry_after_ms>|<redacted_detail>` encoding from
/// `platform:local`. `HttpError::provider_message` only renders this module's
/// fixed redacted fragments -- never a header value, credential or full URL.
fn provider_failure(error : @local.HttpError) -> @spi.SpiError {
  match error {
    @local.HttpError::Cancelled => @spi.SpiError::Cancelled
    other => @spi.SpiError::Provider(other.provider_message())
  }
}
