///|
const ANTHROPIC_VERSION : String = "2023-06-01"

///|
const MESSAGES_PATH : String = "/v1/messages"

///|
struct AnthropicProvider {
  config : AnthropicConfig
  transport : (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
    @local.HttpResponse,
    @local.HttpError,
  ]
}

///|
pub fn AnthropicProvider::new(
  config : AnthropicConfig,
) -> Result[AnthropicProvider, @spi.SpiError] {
  AnthropicProvider::new_with_transport(config, fn(
    network : @local.NetworkConfig,
    request : @local.HttpRequest,
    is_cancelled : (() -> Bool)?,
  ) {
    @local.send_http(network, request, is_cancelled)
  })
}

///|
fn AnthropicProvider::new_with_transport(
  config : AnthropicConfig,
  transport : (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
    @local.HttpResponse,
    @local.HttpError,
  ],
) -> Result[AnthropicProvider, @spi.SpiError] {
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
fn messages_url(network : @local.NetworkConfig) -> String {
  let mut base = network.base_url()
  while base.length() > 1 && base.has_suffix("/") {
    base = base[:base.length() - 1].to_owned()
  }
  base + MESSAGES_PATH
}

///|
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
fn provider_failure(error : @local.HttpError) -> @spi.SpiError {
  match error {
    @local.HttpError::Cancelled => @spi.SpiError::Cancelled
    other => @spi.SpiError::Provider(other.provider_message())
  }
}
