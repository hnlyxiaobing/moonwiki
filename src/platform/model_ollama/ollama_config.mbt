///|
struct OllamaConfig {
  network : @local.NetworkConfig
  bearer_token : String?
  default_model : String?
  capabilities : @spi.ModelCapabilities
}

///|
pub fn OllamaConfig::new(
  network : @local.NetworkConfig,
  capabilities : @spi.ModelCapabilities,
) -> OllamaConfig {
  OllamaConfig::{
    network,
    bearer_token: None,
    default_model: None,
    capabilities,
  }
}

///|
pub fn OllamaConfig::with_bearer_token(
  self : OllamaConfig,
  token : String,
) -> OllamaConfig {
  { ..self, bearer_token: Some(token), }
}

///|
pub fn OllamaConfig::with_default_model(
  self : OllamaConfig,
  model : String,
) -> OllamaConfig {
  { ..self, default_model: Some(model), }
}

///|
pub fn OllamaConfig::auth_mode(self : OllamaConfig) -> String {
  match self.bearer_token {
    None => "none"
    Some(_) => "bearer"
  }
}

///|
pub fn OllamaConfig::default_model(self : OllamaConfig) -> String? {
  self.default_model
}

///|
pub fn OllamaConfig::capabilities(
  self : OllamaConfig,
) -> @spi.ModelCapabilities {
  self.capabilities
}

///|
pub fn OllamaConfig::describe(self : OllamaConfig) -> String {
  "ollama(" + self.network.describe() + ", auth=" + self.auth_mode() + ")"
}

///|
fn OllamaConfig::network(self : OllamaConfig) -> @local.NetworkConfig {
  self.network
}

///|
fn OllamaConfig::bearer_token(self : OllamaConfig) -> String? {
  self.bearer_token
}

///|
fn chat_endpoint(base_url : String) -> String {
  let mut trimmed = base_url
  while trimmed.has_suffix("/") {
    trimmed = trimmed[:trimmed.length() - 1].to_owned()
  }
  trimmed + "/api/chat"
}
