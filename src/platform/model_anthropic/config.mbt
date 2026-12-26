///|
struct AnthropicConfig {
  network : @local.NetworkConfig
  api_key : String?
  default_model : String?
  capabilities : @spi.ModelCapabilities
}

///|
pub fn AnthropicConfig::make(
  network : @local.NetworkConfig,
  api_key : String?,
  default_model : String?,
  capabilities : @spi.ModelCapabilities,
) -> AnthropicConfig {
  AnthropicConfig::{ network, api_key, default_model, capabilities, }
}

///|
pub fn AnthropicConfig::network(self : AnthropicConfig) -> @local.NetworkConfig {
  self.network
}

///|
pub fn AnthropicConfig::has_api_key(self : AnthropicConfig) -> Bool {
  self.api_key is Some(_)
}

///|
pub fn AnthropicConfig::default_model(self : AnthropicConfig) -> String? {
  self.default_model
}

///|
pub fn AnthropicConfig::capabilities(
  self : AnthropicConfig,
) -> @spi.ModelCapabilities {
  self.capabilities
}
