///|
priv struct OllamaTransport {
  send : (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
    @local.HttpResponse,
    @local.HttpError,
  ]
}

///|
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
struct OllamaProvider {
  config : OllamaConfig
  chat_url : String
  headers : Array[(String, String)]
  transport : OllamaTransport
}

///|
pub fn OllamaProvider::new(
  config : OllamaConfig,
) -> Result[OllamaProvider, @spi.SpiError] {
  OllamaProvider::new_with_transport(config, OllamaTransport::network())
}

///|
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
  match config.bearer_token() {
    None => ()
    Some(token) => {
      if token.length() == 0 {
        return Err(
          @spi.SpiError::InvalidArgument("ollama bearer token is empty"),
        )
      }
      headers.push(("authorization", "Bearer " + token))
    }
  }
  match @local.HttpRequest::make(@local.HttpMethod::Post, chat_url, headers~) {
    Ok(_) => ()
    Err(error) => return Err(map_http_error(error))
  }
  Ok(OllamaProvider::{ config, chat_url, headers, transport, })
}

///|
pub fn OllamaProvider::capabilities(
  self : OllamaProvider,
) -> @spi.ModelCapabilities {
  self.config.capabilities()
}

///|
pub fn OllamaProvider::describe(self : OllamaProvider) -> String {
  self.config.describe()
}

///|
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

///|
pub impl @spi.ModelProvider for OllamaProvider with fn capabilities(
  self : OllamaProvider,
) -> @spi.ModelCapabilities {
  OllamaProvider::capabilities(self)
}

///|
pub impl @spi.ModelProvider for OllamaProvider with fn[
  T : @spi.CancellationToken,
] complete(self : OllamaProvider, request : @spi.ModelRequest, cancel : T) -> Result[
  @spi.ModelResponse,
  @spi.SpiError,
] {
  OllamaProvider::complete(self, request, cancel)
}
