// platform/embedding: trusted configuration for the OpenAI-compatible
// embeddings adapter (platform:embedding@v1).
//
// Trust boundary (architecture §9.1): `base_url`, proxy, CA bundle and timeout
// come from an already-validated `@local.NetworkConfig` built from user-level
// trusted configuration (or explicit CLI flags). The API key is supplied as an
// in-memory value by the assembly root; it is never read from the environment
// here, never written into a URL and never rendered by an error or a log line.

///|
/// Trusted configuration for [`EmbeddingProviderImpl`].
///
/// * `network` supplies the base URL, proxy, CA bundle and timeout.
/// * `api_key` is a memory-only secret. It is only ever placed into the
///   in-memory `Authorization` header. This type deliberately does not derive
///   `Debug` and exposes no secret accessor.
/// * `default_model` is the model name an assembly root would use while
///   composing batches. The adapter always sends `EmbeddingBatch::model()` on
///   the wire so the frozen batch fingerprint and the request stay aligned.
/// * `capabilities` are the declared provider limits, read from trusted
///   configuration rather than hard-coded model names.
/// * `supports_dimensions` states whether the endpoint accepts the optional
///   OpenAI `dimensions` request field. When it is `false`, a batch that
///   carries `dimensions` is still embedded but the field is omitted from the
///   request body (sending it to a gateway that does not know it would be a
///   `400`).
pub struct EmbeddingConfig {
  priv network : @local.NetworkConfig
  priv api_key : String?
  priv default_model : String?
  priv capabilities : @spi.EmbeddingCapabilities
  priv supports_dimensions : Bool
}

///|
/// Build a configuration for an already-validated [`@local.NetworkConfig`].
///
/// The defaults are deliberately conservative because capabilities must come
/// from trusted configuration, never from a guessed model name:
/// `max_batch_size = 1`, `max_dimensions = 0` (no declared limit check),
/// `supports_normalization = false`, `supports_dimensions = false`, no API key
/// and no default model. The assembly root is expected to set the real values
/// with the `with_*` builders.
pub fn EmbeddingConfig::new(network : @local.NetworkConfig) -> EmbeddingConfig {
  EmbeddingConfig::{
    network,
    api_key: None,
    default_model: None,
    capabilities: @spi.EmbeddingCapabilities::{
      max_batch_size: 1,
      max_dimensions: 0,
      supports_normalization: false,
    },
    supports_dimensions: false,
  }
}

///|
/// The validated network configuration (base URL, proxy, CA bundle, timeout).
pub fn EmbeddingConfig::network(self : EmbeddingConfig) -> @local.NetworkConfig {
  self.network
}

///|
/// The declared (trusted) provider capabilities.
pub fn EmbeddingConfig::capabilities(
  self : EmbeddingConfig,
) -> @spi.EmbeddingCapabilities {
  self.capabilities
}

///|
/// The optional default model name (`None` when the caller always sets the
/// model on the batch).
pub fn EmbeddingConfig::default_model(self : EmbeddingConfig) -> String? {
  self.default_model
}

///|
/// Whether the endpoint accepts the optional OpenAI `dimensions` request field.
pub fn EmbeddingConfig::supports_dimensions(self : EmbeddingConfig) -> Bool {
  self.supports_dimensions
}

///|
/// Set the in-memory API key used for the `Authorization: Bearer` header.
///
/// Replace-only: the key is copied into memory and must not be persisted.
pub fn EmbeddingConfig::with_api_key(
  self : EmbeddingConfig,
  api_key : String,
) -> EmbeddingConfig {
  { ..self, api_key: Some(api_key), }
}

///|
/// Set the default model name carried by the configuration (see
/// [`EmbeddingConfig`] for how it relates to the wire model).
pub fn EmbeddingConfig::with_default_model(
  self : EmbeddingConfig,
  model : String,
) -> EmbeddingConfig {
  { ..self, default_model: Some(model), }
}

///|
/// Set the declared provider capabilities.
pub fn EmbeddingConfig::with_capabilities(
  self : EmbeddingConfig,
  capabilities : @spi.EmbeddingCapabilities,
) -> EmbeddingConfig {
  { ..self, capabilities, }
}

///|
/// Declare whether the endpoint accepts the optional `dimensions` field.
pub fn EmbeddingConfig::with_dimensions_support(
  self : EmbeddingConfig,
  supported : Bool,
) -> EmbeddingConfig {
  { ..self, supports_dimensions: supported, }
}

///|
/// Validate the trusted configuration.
///
/// Every violation is `SpiError::InvalidArgument`: no network I/O happens and
/// no secret is echoed. `max_dimensions = 0` means "no declared limit"; use a
/// positive value to enforce one.
fn validate_config(config : EmbeddingConfig) -> Result[Unit, @spi.SpiError] {
  match config.api_key {
    Some(key) =>
      if key.trim().length() == 0 {
        return Err(@spi.InvalidArgument("embedding api_key is empty"))
      } else if has_control_character(key) {
        return Err(
          @spi.InvalidArgument("embedding api_key contains a control character"),
        )
      }
    None => ()
  }
  match config.default_model {
    Some(model) =>
      if model.trim().length() == 0 {
        return Err(@spi.InvalidArgument("embedding default model is empty"))
      }
    None => ()
  }
  let capabilities = config.capabilities
  if capabilities.max_batch_size < 1 {
    return Err(
      @spi.InvalidArgument("EmbeddingCapabilities.max_batch_size must be >= 1"),
    )
  }
  if capabilities.max_dimensions < 0 {
    return Err(
      @spi.InvalidArgument(
        "EmbeddingCapabilities.max_dimensions must be >= 0 (0 means no declared limit)",
      ),
    )
  }
  Ok(())
}

///|
/// Whether the string contains an ASCII control character (never allowed in an
/// HTTP header value, so a key containing one would fail late in the request
/// builder; reject it up front instead).
fn has_control_character(value : String) -> Bool {
  for character in value {
    let code = character.to_int()
    if code < 0x20 || code == 0x7f {
      return true
    }
  }
  false
}
