// platform/model_azure: the Azure OpenAI `ModelProvider` adapter.
//
// Endpoint shape (frozen for this adapter):
//
//   POST {base_url}/openai/deployments/{deployment}/chat/completions?api-version={api_version}
//
// `base_url` comes from the validated `@local.NetworkConfig`; a trailing `/`
// is normalised away and the `/openai/deployments/...` suffix is appended by
// this adapter (so the configured value must not already contain it). The
// request therefore always shares the configured origin, which `send_http`
// re-checks before any I/O.
//
// Deployment resolution (deterministic, tested):
//   1. `AzureConfig.deployment` when set (explicit configuration wins);
//   2. otherwise the non-empty `ModelRequest.model`;
//   3. otherwise `AzureConfig.default_model` (defensive fallback; the frozen
//      `ModelRequest` constructor already rejects an empty model).
// A resolved name must be a URL-safe path segment; otherwise the call fails
// with `SpiError::InvalidArgument` before any I/O.
//
// Request/response mapping lives in azure_wire.mbt. The credential is the
// in-memory `api-key` header only. `revision` and `language` are never placed
// on the wire (they are local provenance/locale metadata); architecture SPEC-5
// keeps this adapter without claiming that a specific provider/API version has
// been delivered.
//
// The provider never retries: exactly one `send_http` attempt is made and the
// retry decision belongs to `app/runner` (architecture §8.1).

///|
/// The Azure OpenAI `ModelProvider` adapter.
///
/// The fields are private: the adapter owns its validated configuration and a
/// `transport` seam whose production value is [`@local.send_http`]. The seam is
/// private so L0 tests can inject a fake transport without the public package
/// surface exposing an HTTP hook.
pub struct AzureProvider {
  priv config : AzureConfig
  priv transport : (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
    @local.HttpResponse,
    @local.HttpError,
  ]
}

///|
/// Build the adapter with an injected transport.
///
/// Private on purpose: L0 tests use it to provide a scripted
/// `Result[@local.HttpResponse, @local.HttpError]` without opening a socket.
/// The production path is [`AzureProvider::new`]; this seam is not part of the
/// public package surface.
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
/// Build the adapter from trusted configuration.
///
/// Returns `SpiError::InvalidArgument` (never a panic) when the configuration
/// is unusable: a missing/empty/control-containing `api_key`, or a
/// `deployment`/`default_model`/`api_version` that is not a URL-safe token.
pub fn AzureProvider::new(
  config : AzureConfig,
) -> Result[AzureProvider, @spi.SpiError] {
  // Production transport: the single-attempt synchronous HTTP client.
  // `send_http` only runs from this synchronous SPI method; it is never called
  // from an async context (one event loop per process).
  AzureProvider::new_with_transport(config, fn(network, request, is_cancelled) {
    @local.send_http(network, request, is_cancelled)
  })
}

///|
/// The capability profile declared by trusted configuration.
///
/// Nothing is hardcoded: no model name, no price, no implicit capability.
pub fn AzureProvider::capabilities(
  self : AzureProvider,
) -> @spi.ModelCapabilities {
  self.config.capabilities
}

///|
/// Run exactly one Azure OpenAI Chat Completions attempt.
///
/// Cancellation is honoured before the request is built, is forwarded to the
/// transport as a `() -> Bool` probe, and is re-checked after the exchange: a
/// call cancelled at any point returns `SpiError::Cancelled` instead of a
/// response. There is no retry, no sleep and no fallback here; a failed
/// attempt is a single `Err`.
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

// ---------------------------------------------------------------------------
// Request construction
// ---------------------------------------------------------------------------

///|
/// Build the single request for one completion attempt.
fn build_http_request(
  config : AzureConfig,
  request : @spi.ModelRequest,
) -> Result[@local.HttpRequest, @spi.SpiError] {
  let deployment = match
    resolve_deployment(config.deployment, request.model(), config.default_model) {
    Ok(deployment) => deployment
    Err(reason) => return Err(@spi.InvalidArgument(reason))
  }
  // `validate_config` already rejected an absent/empty key; this branch keeps
  // the invariant local and avoids `unwrap` (expected failures never panic).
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
/// Resolve the deployment name for a request. See the module comment for the
/// frozen precedence rule.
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
/// Build the endpoint URL: normalise trailing slashes, append the frozen Azure
/// path, and carry `api-version` in the query string (the version is trusted,
/// non-credential configuration).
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

// ---------------------------------------------------------------------------
// Frozen SPI implementation (api:spi@v2)
// ---------------------------------------------------------------------------

///|
/// Forward to the inherent implementation: no behavior is added, no retry is
/// performed, and every expected failure stays a `Result` value.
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
