///|
struct EmbeddingConfig {
  network : @local.NetworkConfig
  api_key : String?
  default_model : String?
  capabilities : @spi.EmbeddingCapabilities
  supports_dimensions : Bool
}

///|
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
pub fn EmbeddingConfig::network(self : EmbeddingConfig) -> @local.NetworkConfig {
  self.network
}

///|
pub fn EmbeddingConfig::capabilities(
  self : EmbeddingConfig,
) -> @spi.EmbeddingCapabilities {
  self.capabilities
}

///|
pub fn EmbeddingConfig::default_model(self : EmbeddingConfig) -> String? {
  self.default_model
}

///|
pub fn EmbeddingConfig::supports_dimensions(self : EmbeddingConfig) -> Bool {
  self.supports_dimensions
}

///|
pub fn EmbeddingConfig::with_api_key(
  self : EmbeddingConfig,
  api_key : String,
) -> EmbeddingConfig {
  { ..self, api_key: Some(api_key), }
}

///|
pub fn EmbeddingConfig::with_default_model(
  self : EmbeddingConfig,
  model : String,
) -> EmbeddingConfig {
  { ..self, default_model: Some(model), }
}

///|
pub fn EmbeddingConfig::with_capabilities(
  self : EmbeddingConfig,
  capabilities : @spi.EmbeddingCapabilities,
) -> EmbeddingConfig {
  { ..self, capabilities, }
}

///|
pub fn EmbeddingConfig::with_dimensions_support(
  self : EmbeddingConfig,
  supported : Bool,
) -> EmbeddingConfig {
  { ..self, supports_dimensions: supported, }
}

///|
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
fn has_control_character(value : String) -> Bool {
  for character in value {
    let code = character.to_int()
    if code < 0x20 || code == 0x7f {
      return true
    }
  }
  false
}
