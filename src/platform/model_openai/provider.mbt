// platform/model_openai: the `@spi.ModelProvider` adapter and its private
// transport seam.
//
// `api:spi@v2` freezes `ModelProvider.complete` as a *synchronous* method, so
// this adapter performs the HTTP exchange synchronously through
// `@local.send_http`. Exactly one attempt is made per `complete`: retries,
// backoff, budget settlement and event emission belong to `app/runner`.
//
// Failures are encoded with the frozen
// `<class>|<status>|<retry_after_ms>|<redacted_detail>` format from
// `platform/local`, so the runner can classify a provider failure without
// parsing provider prose. An error string never contains the API key, an
// `Authorization` header, request headers, the full request URL or a response
// body.

///|
/// The OpenAI-compatible chat provider.
///
/// Holds trusted configuration plus a private, in-memory transport seam. The
/// seam is a plain function rather than a fifth SPI Port: it exists so whitebox
/// tests can substitute an in-memory fake for the network and must not be made
/// public.
struct OpenAiProvider {
  config : OpenAiConfig
  transport : (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
    @local.HttpResponse,
    @local.HttpError,
  ]
}

///|
/// Build a provider around an explicit transport (private test seam).
///
/// Production always uses [`OpenAiProvider::new`], which delegates here with
/// `@local.send_http`; whitebox tests pass a fake so the protocol mapping can be
/// exercised without sockets (the MoonBit runtime owns one event loop per
/// process, so a synchronous adapter must not drive an in-process server).
///
/// The seam signature is the shared provider transport shape
/// `(NetworkConfig, HttpRequest, cancellation probe) -> Result`; the network
/// configuration is passed on every call so the fake and the production client
/// see the same arguments and no configuration is captured implicitly.
fn OpenAiProvider::make_with_transport(
  config : OpenAiConfig,
  transport : (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
    @local.HttpResponse,
    @local.HttpError,
  ],
) -> OpenAiProvider {
  OpenAiProvider::{ config, transport, }
}

///|
/// Create an adapter from trusted configuration.
///
/// Validation is limited to local configuration invariants: a non-empty,
/// control-character-free API key when one is supplied, a non-empty default
/// model name when one is supplied, and non-negative declared capabilities. The
/// base URL, proxy and CA bundle were already validated by
/// `@local.NetworkConfig`. Expected failures are `Err`, never a panic.
pub fn OpenAiProvider::new(
  config : OpenAiConfig,
) -> Result[OpenAiProvider, @spi.SpiError] {
  match config.api_key {
    Some(key) =>
      if key.length() == 0 {
        return Err(
          @spi.InvalidArgument("api_key must not be empty when provided"),
        )
      } else if contains_control_char(key) {
        return Err(
          @spi.InvalidArgument("api_key must not contain control characters"),
        )
      }
    None => ()
  }
  match config.default_model {
    Some(model) =>
      if model.length() == 0 {
        return Err(
          @spi.InvalidArgument("default_model must not be empty when provided"),
        )
      }
    None => ()
  }
  let capabilities = config.capabilities
  if capabilities.max_input_tokens < 0 ||
    capabilities.max_output_tokens < 0 ||
    capabilities.context_window < 0 {
    return Err(
      @spi.InvalidArgument("declared model capabilities must be non-negative"),
    )
  }
  match config.reasoning_effort {
    Some(effort) =>
      if !is_valid_reasoning_effort(effort) {
        return Err(
          @spi.InvalidArgument(
            "reasoning_effort must be one of none, minimal, low, medium, high",
          ),
        )
      }
    None => ()
  }
  match config.max_completion_tokens {
    Some(tokens) =>
      if tokens < 1 || tokens > 1_048_576 {
        return Err(
          @spi.InvalidArgument(
            "max_completion_tokens must be positive and <= 1048576",
          ),
        )
      }
    None => ()
  }
  match config.thinking_type {
    Some(thinking_type) =>
      if thinking_type.length() == 0 || contains_control_char(thinking_type) {
        return Err(
          @spi.InvalidArgument(
            "thinking_type must be non-empty and free of control characters",
          ),
        )
      }
    None => ()
  }
  Ok(
    OpenAiProvider::make_with_transport(config, fn(
      network : @local.NetworkConfig,
      request : @local.HttpRequest,
      is_cancelled : (() -> Bool)?,
    ) -> Result[@local.HttpResponse, @local.HttpError] {
      @local.send_http(network, request, is_cancelled)
    }),
  )
}

///|
/// Declared capabilities, taken verbatim from the trusted configuration.
pub fn OpenAiProvider::capabilities(
  self : OpenAiProvider,
) -> @spi.ModelCapabilities {
  self.config.capabilities
}

///|
/// Run exactly one Chat Completions exchange.
///
/// A cancellation token that already fired returns `@spi.SpiError::Cancelled`
/// before any request is built or sent. In-flight cancellation is forwarded to
/// the synchronous HTTP client as a polled predicate; a cancelled exchange is
/// mapped to `@spi.SpiError::Cancelled`, never to a retryable provider failure.
pub fn[T : @spi.CancellationToken] OpenAiProvider::complete(
  self : OpenAiProvider,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  let model = match effective_model(self.config, request) {
    Ok(model) => model
    Err(error) => return Err(error)
  }
  let url = chat_completions_url(self.config.network)
  let body = encode_chat_request_with_options(
    request,
    model,
    self.config.reasoning_effort,
    self.config.max_completion_tokens,
    self.config.thinking_type,
  )
  let headers = request_headers(self.config.api_key)
  let http_request = match
    @local.HttpRequest::make(@local.HttpMethod::Post, url, headers~, body~) {
    Ok(http_request) => http_request
    Err(error) => return Err(provider_failure(error))
  }
  let response = match
    (self.transport)(
      self.config.network,
      http_request,
      Some(fn() -> Bool { cancel.is_cancelled() }),
    ) {
    Ok(response) => response
    Err(error) => return Err(provider_failure(error))
  }
  if !response.is_success() {
    return Err(
      @spi.Provider(
        @local.encode_provider_failure(
          @local.classify_status(response.status()),
          response.status(),
          response.retry_after_ms(),
          "provider returned a non-success HTTP status",
        ),
      ),
    )
  }
  match parse_chat_response_with_reasoning(response.body(), response.status()) {
    Ok((model_response, reasoning)) => {
      match (self.config.on_reasoning_tokens, reasoning) {
        (Some(callback), Some(tokens)) => callback(tokens)
        _ => ()
      }
      Ok(model_response)
    }
    Err(error) => Err(error)
  }
}

///|
/// Resolve the model name sent on the wire: the request model wins, the
/// configured default is a defensive fallback for an empty request model.
fn effective_model(
  config : OpenAiConfig,
  request : @spi.ModelRequest,
) -> Result[String, @spi.SpiError] {
  let requested = request.model()
  if requested.length() > 0 {
    return Ok(requested)
  }
  match config.default_model {
    Some(model) => Ok(model)
    None =>
      Err(
        @spi.InvalidArgument(
          "model is empty and no default model is configured",
        ),
      )
  }
}

///|
/// Map an `@local.HttpError` onto the SPI error surface.
///
/// Cancellation is a distinct `SpiError::Cancelled`; every other classified
/// failure becomes `SpiError::Provider` carrying the frozen encoded string
/// (`<class>|<status>|<retry_after_ms>|<redacted_detail>`).
fn provider_failure(error : @local.HttpError) -> @spi.SpiError {
  match error {
    @local.HttpError::Cancelled => @spi.Cancelled
    other => @spi.Provider(other.provider_message())
  }
}

///|
/// Whether `value` contains an ASCII control character (including a line break).
/// Used to reject a credential that could inject an HTTP header.
fn contains_control_char(value : String) -> Bool {
  for c in value {
    let code = c.to_int()
    if code < 0x20 || code == 0x7f {
      return true
    }
  }
  false
}

///|
pub impl @spi.ModelProvider for OpenAiProvider with fn capabilities(
  self : OpenAiProvider,
) -> @spi.ModelCapabilities {
  OpenAiProvider::capabilities(self)
}

///|
pub impl @spi.ModelProvider for OpenAiProvider with fn[
  T : @spi.CancellationToken,
] complete(self : OpenAiProvider, request : @spi.ModelRequest, cancel : T) -> Result[
  @spi.ModelResponse,
  @spi.SpiError,
] {
  OpenAiProvider::complete(self, request, cancel)
}
