///|
struct OpenAiProvider {
  config : OpenAiConfig
  transport : (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
    @local.HttpResponse,
    @local.HttpError,
  ]
}

///|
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
pub fn OpenAiProvider::capabilities(
  self : OpenAiProvider,
) -> @spi.ModelCapabilities {
  self.config.capabilities
}

///|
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
fn provider_failure(error : @local.HttpError) -> @spi.SpiError {
  match error {
    @local.HttpError::Cancelled => @spi.Cancelled
    other => @spi.Provider(other.provider_message())
  }
}

///|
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
