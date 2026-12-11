// The concrete Ollama `ModelProvider`: exactly one synchronous `/api/chat`
// attempt per `complete`.
//
// Red lines honoured here:
//   * no retry: a failure is returned once as `Err`; `app/runner` owns retry,
//     budget and backoff decisions.
//   * no prompt rewriting, no model fallback, no streaming (stream is always
//     false), no fabricated empty success.
//   * one code path performs the network exchange (this file), and it is
//     injectable only through a package-private seam, so L0 tests never open a
//     socket and the public `.mbti` never grows a transport parameter.

///|
/// The closed transport seam.
///
/// Production always uses [`OllamaTransport::network`], which forwards to
/// `@local.send_http` (one attempt, never retries). Whitebox L0 tests inject a
/// scripted transport so request mapping, response parsing, classification,
/// redaction and cancellation can be exercised synchronously and offline.
/// The seam is package-private and therefore absent from the public `.mbti`.
priv struct OllamaTransport {
  send : (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
    @local.HttpResponse,
    @local.HttpError,
  ]
}

///|
/// The production transport: one synchronous HTTP exchange, no retry.
fn OllamaTransport::network() -> OllamaTransport {
  OllamaTransport::{
    send: fn(
      config : @local.NetworkConfig,
      request : @local.HttpRequest,
      is_cancelled : (() -> Bool)?,
    ) -> Result[@local.HttpResponse, @local.HttpError] {
      @local.send_http(config, request, is_cancelled)
    },
  }
}

///|
/// A synchronous Ollama `/api/chat` provider.
///
/// Build with [`OllamaProvider::new`]; every call to `complete` performs at most
/// one HTTP exchange against `{base_url}/api/chat`. The provider is stateless
/// between calls (no cached response, no retry counter, no global state).
pub struct OllamaProvider {
  priv config : OllamaConfig
  priv chat_url : String
  priv headers : Array[(String, String)]
  priv transport : OllamaTransport
}

///|
/// Build the production provider from a validated configuration.
///
/// Construction validates the derived endpoint and headers up front (and
/// rejects an empty bearer token or empty default model); it never performs
/// network I/O. The chat endpoint is `{base_url}/api/chat` after removing every
/// trailing `/` from `base_url`, so a gateway path prefix is preserved.
///
/// Returns:
///   * `InvalidArgument` for an empty bearer token or an empty default model;
///   * `Provider(fatal_config|...)` when the derived request cannot be built
///     (for example a bearer token containing a control character).
pub fn OllamaProvider::new(
  config : OllamaConfig,
) -> Result[OllamaProvider, @spi.SpiError] {
  OllamaProvider::new_with_transport(config, OllamaTransport::network())
}

///|
/// Build a provider over an injected transport.
///
/// Package-private: only the whitebox tests use it to replace the network with
/// a scripted fake. Production goes through [`OllamaProvider::new`].
fn OllamaProvider::new_with_transport(
  config : OllamaConfig,
  transport : OllamaTransport,
) -> Result[OllamaProvider, @spi.SpiError] {
  match config.default_model() {
    Some(model) =>
      if model.length() == 0 {
        return Err(
          @spi.SpiError::InvalidArgument("ollama default model is empty"),
        )
      }
    None => ()
  }
  let chat_url = chat_endpoint(config.network().base_url())
  let headers : Array[(String, String)] = [("content-type", "application/json")]
  match config.auth() {
    OllamaAuth::NoAuth => ()
    OllamaAuth::Bearer(token) => {
      if token.length() == 0 {
        return Err(
          @spi.SpiError::InvalidArgument("ollama bearer token is empty"),
        )
      }
      // Memory-only credential injection. It is a header value, never a URL
      // component, error detail or log line.
      headers.push(("authorization", "Bearer " + token))
    }
  }
  // Fail fast on an unusable endpoint/header set. POST without a body is a
  // valid probe request, so nothing is sent here.
  match @local.HttpRequest::make(@local.HttpMethod::Post, chat_url, headers~) {
    Ok(_) => ()
    Err(error) => return Err(map_http_error(error))
  }
  Ok(OllamaProvider::{ config, chat_url, headers, transport, })
}

///|
/// The declared capabilities of the configured model (from trusted config, not
/// from a hardcoded model table).
pub fn OllamaProvider::capabilities(
  self : OllamaProvider,
) -> @spi.ModelCapabilities {
  self.config.capabilities()
}

///|
/// The log-safe configuration summary (no token, no request headers).
pub fn OllamaProvider::describe(self : OllamaProvider) -> String {
  self.config.describe()
}

///|
/// Run one `/api/chat` completion.
///
/// Mapping:
///   * request: `{model, messages:[{role,content}], stream:false,
///     options:{temperature?, num_predict?}, format:"json"?}`;
///     `revision` / `language` / `request_id` stay off the wire.
///   * response: `message.content` -> text; `done_reason` mapping
///     (stop/length/other) with a `done:true` fallback to `Stop`;
///     `prompt_eval_count` + `eval_count` -> `Usage` (total is the sum, a
///     missing count sets `usage_estimated = true`).
///   * errors: token cancelled -> `SpiError::Cancelled`; transport
///     `Cancelled` -> `SpiError::Cancelled`; other transport errors ->
///     `Provider(<class>|0|0|detail)`; non-2xx -> `Provider(<class>|status|
///     retry_after_ms|detail)` using `@local.classify_status`; malformed JSON or
///     a missing required field -> `Provider(fatal_protocol|status|0|detail)`.
///
/// Failure detail is always a fixed redacted summary; response bodies, headers,
/// the token and the full URL (query string) are never echoed.
///
/// Cancellation is checked before any work; the `is_cancelled` closure is
/// handed to `send_http`, which polls it while the exchange is in flight.
pub fn[T : @spi.CancellationToken] OllamaProvider::complete(
  self : OllamaProvider,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  let model = match request_model(self.config.default_model(), request) {
    Ok(model) => model
    Err(error) => return Err(error)
  }
  let body = chat_request_body(model, request)
  let http_request = match
    @local.HttpRequest::make(
      @local.HttpMethod::Post,
      self.chat_url,
      headers=self.headers,
      body~,
    ) {
    Ok(request) => request
    Err(error) => return Err(map_http_error(error))
  }
  let is_cancelled : (() -> Bool)? = Some(fn() { cancel.is_cancelled() })
  let response = match
    (self.transport.send)(self.config.network(), http_request, is_cancelled) {
    Ok(response) => response
    Err(error) => return Err(map_http_error(error))
  }
  if !response.is_success() {
    return Err(http_status_failure(response))
  }
  parse_chat_response(response.status(), response.body())
}

// ---------------------------------------------------------------------------
// ModelProvider impl
// ---------------------------------------------------------------------------

///|
/// Frozen SPI implementation (`api:spi@v2`, traits are `pub(open)`).
pub impl @spi.ModelProvider for OllamaProvider with fn capabilities(
  self : OllamaProvider,
) -> @spi.ModelCapabilities {
  OllamaProvider::capabilities(self)
}

///|
/// Frozen SPI implementation (`api:spi@v2`): forwards to the inherent
/// `complete`, adding no behavior and no retry.
pub impl @spi.ModelProvider for OllamaProvider with fn[
  T : @spi.CancellationToken,
] complete(self : OllamaProvider, request : @spi.ModelRequest, cancel : T) -> Result[
  @spi.ModelResponse,
  @spi.SpiError,
] {
  OllamaProvider::complete(self, request, cancel)
}
