// platform/model_azure: trusted configuration and its validation.
//
// Configuration enters only through the trusted assembly boundary
// (architecture §9.1 / §9.2): the repository-level `.moonwiki.toml` may never
// supply the base URL, API key, deployment, API version or capability profile.

///|
/// Trusted, in-memory configuration for the Azure OpenAI adapter.
///
/// * `network` — the validated transport configuration (base URL, timeout,
///   proxy, CA bundle). The base URL may be an Azure resource endpoint or an
///   internal gateway and may carry a path prefix. A trailing `/` is
///   normalised away when the endpoint is built; the `/openai/deployments/...`
///   suffix is appended by this adapter, so the configured value must not
///   already contain it.
/// * `api_key` — the Azure key material, kept in memory only. It is sent only
///   as the `api-key` request header (never `Authorization`/Bearer) and never
///   appears in a URL, query string, log line or error string.
/// * `deployment` — optional explicit deployment name; when set it always wins
///   over the request model.
/// * `api_version` — the `api-version` query value. It comes from trusted
///   configuration (it is not a credential, so a query string is acceptable)
///   and must be a non-empty URL-safe token.
/// * `default_model` — optional deployment fallback used only when the request
///   model is empty. It is defensive: the frozen `ModelRequest` constructor
///   rejects an empty model, so normal callers must provide the model.
/// * `capabilities` — the declared capability profile supplied by trusted
///   configuration. The adapter never hardcodes a model name, a price or a
///   capability profile.
///
/// Deliberately does **not** derive `Debug`: `api_key` is a secret and must
/// never be rendered by a derived debug representation.
pub struct AzureConfig {
  priv network : @local.NetworkConfig
  priv api_key : String?
  priv deployment : String?
  priv api_version : String
  priv default_model : String?
  priv capabilities : @spi.ModelCapabilities
}

///|
/// Build a configuration value.
///
/// This is a plain data constructor: it performs no validation. The adapter
/// validates the fields in [`AzureProvider::new`] exactly once and returns
/// `SpiError::InvalidArgument` (never a panic) for an unusable value.
pub fn AzureConfig::make(
  network : @local.NetworkConfig,
  api_key : String?,
  deployment : String?,
  api_version : String,
  default_model : String?,
  capabilities : @spi.ModelCapabilities,
) -> AzureConfig {
  { network, api_key, deployment, api_version, default_model, capabilities, }
}

///|
/// Validate the trusted configuration.
///
/// All failures are `SpiError::InvalidArgument` with a redacted reason: the
/// message never echoes the API key or any configured value.
fn validate_config(config : AzureConfig) -> Result[Unit, @spi.SpiError] {
  match config.api_key {
    Some(key) =>
      if !is_safe_secret(key) {
        return Err(
          @spi.InvalidArgument(
            "Azure OpenAI requires a printable, non-empty in-memory api_key",
          ),
        )
      }
    None =>
      return Err(
        @spi.InvalidArgument("Azure OpenAI requires an in-memory api_key"),
      )
  }
  if !is_safe_segment(config.api_version) {
    return Err(
      @spi.InvalidArgument(
        "api_version must be a non-empty URL-safe token (letters, digits, '.', '-', '_')",
      ),
    )
  }
  match config.deployment {
    Some(deployment) =>
      if !is_safe_segment(deployment) {
        return Err(
          @spi.InvalidArgument(
            "configured deployment must be a non-empty URL-safe token (letters, digits, '.', '-', '_')",
          ),
        )
      }
    None => ()
  }
  match config.default_model {
    Some(model) =>
      if !is_safe_segment(model) {
        return Err(
          @spi.InvalidArgument(
            "configured default_model must be a non-empty URL-safe token (letters, digits, '.', '-', '_')",
          ),
        )
      }
    None => ()
  }
  Ok(())
}

///|
/// Whether a value can be interpolated into a URL path or query segment
/// without escaping.
///
/// The accepted alphabet is deliberately narrow (letters, digits, `.`, `-`,
/// `_`) and `.`/`..` are rejected so a configured value can never traverse out
/// of the `/openai/deployments/<deployment>/chat/completions` path or inject
/// an extra query parameter.
fn is_safe_segment(segment : String) -> Bool {
  if segment.length() == 0 || segment.length() > 128 {
    return false
  }
  if segment == "." || segment == ".." {
    return false
  }
  for c in segment {
    let code = c.to_int()
    let is_alpha = (code >= 65 && code <= 90) || (code >= 97 && code <= 122)
    let is_digit = code >= 48 && code <= 57
    if is_alpha || is_digit {
      continue
    }
    if c == '-' || c == '_' || c == '.' {
      continue
    }
    return false
  }
  true
}

///|
/// Whether a value is usable as an in-memory API key header value: non-empty,
/// bounded and printable (no control characters). The value itself is never
/// echoed by any caller of this predicate.
fn is_safe_secret(secret : String) -> Bool {
  if secret.length() == 0 || secret.length() > 4096 {
    return false
  }
  for c in secret {
    let code = c.to_int()
    if code <= 0x20 || code == 0x7f {
      return false
    }
  }
  true
}
