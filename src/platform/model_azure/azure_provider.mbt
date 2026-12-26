///|
struct AzureProvider {
  config : AzureConfig
  transport : (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
    @local.HttpResponse,
    @local.HttpError,
  ]
}

///|
fn AzureProvider::new_with_transport(
  config : AzureConfig,
  transport : (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
    @local.HttpResponse,
    @local.HttpError,
  ],
) -> Result[AzureProvider, @spi.SpiError] {
  match validate_config(config) {
    Err(error) => Err(error)
    Ok(_) => Ok(AzureProvider::{ config, transport, })
  }
}

///|
pub fn AzureProvider::new(
  config : AzureConfig,
) -> Result[AzureProvider, @spi.SpiError] {
  AzureProvider::new_with_transport(config, fn(network, request, is_cancelled) {
    @local.send_http(network, request, is_cancelled)
  })
}

///|
pub fn AzureProvider::capabilities(
  self : AzureProvider,
) -> @spi.ModelCapabilities {
  self.config.capabilities
}

///|
pub fn[T : @spi.CancellationToken] AzureProvider::complete(
  self : AzureProvider,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  let http_request = match build_http_request(self.config, request) {
    Ok(http_request) => http_request
    Err(error) => return Err(error)
  }
  let response = match
    (self.transport)(
      self.config.network,
      http_request,
      Some(fn() { cancel.is_cancelled() }),
    ) {
    Ok(response) => response
    Err(error) => return Err(map_http_error(error))
  }
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  parse_response(response)
}

///|
fn build_http_request(
  config : AzureConfig,
  request : @spi.ModelRequest,
) -> Result[@local.HttpRequest, @spi.SpiError] {
  let deployment = match
    resolve_deployment(config.deployment, request.model(), config.default_model) {
    Ok(deployment) => deployment
    Err(reason) => return Err(@spi.InvalidArgument(reason))
  }
  let api_key = match config.api_key {
    Some(key) => key
    None =>
      return Err(
        @spi.InvalidArgument("Azure OpenAI requires an in-memory api_key"),
      )
  }
  let url = build_endpoint_url(
    config.network.base_url(),
    deployment,
    config.api_version,
  )
  let body = request_body_json(request)
  match
    @local.HttpRequest::make(
      @local.HttpMethod::Post,
      url,
      headers=[("api-key", api_key), ("content-type", "application/json")],
      body~,
    ) {
    Ok(http_request) => Ok(http_request)
    Err(error) => Err(map_http_error(error))
  }
}

///|
fn resolve_deployment(
  configured_deployment : String?,
  request_model : String,
  default_model : String?,
) -> Result[String, String] {
  match configured_deployment {
    Some(deployment) =>
      if is_safe_segment(deployment) {
        Ok(deployment)
      } else {
        Err("the configured deployment name is not URL-safe")
      }
    None =>
      if request_model.length() > 0 {
        if is_safe_segment(request_model) {
          Ok(request_model)
        } else {
          Err("the request model name is not a URL-safe deployment token")
        }
      } else {
        match default_model {
          Some(model) =>
            if is_safe_segment(model) {
              Ok(model)
            } else {
              Err("the configured default_model is not URL-safe")
            }
          None =>
            Err(
              "no deployment name: config.deployment is unset and the request model is empty",
            )
        }
      }
  }
}

///|
fn build_endpoint_url(
  base_url : String,
  deployment : String,
  api_version : String,
) -> String {
  let mut base = base_url
  while base.length() > 8 && base.has_suffix("/") {
    let end = base.length() - 1
    base = base[:end].to_owned()
  }
  base +
  "/openai/deployments/" +
  deployment +
  "/chat/completions?api-version=" +
  api_version
}

///|
pub impl @spi.ModelProvider for AzureProvider with fn capabilities(
  self : AzureProvider,
) -> @spi.ModelCapabilities {
  AzureProvider::capabilities(self)
}

///|
pub impl @spi.ModelProvider for AzureProvider with fn[
  T : @spi.CancellationToken,
] complete(self : AzureProvider, request : @spi.ModelRequest, cancel : T) -> Result[
  @spi.ModelResponse,
  @spi.SpiError,
] {
  AzureProvider::complete(self, request, cancel)
}
