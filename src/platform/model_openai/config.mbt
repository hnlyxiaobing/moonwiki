///|
fn conservative_capabilities() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 8192,
    max_output_tokens: 0,
    context_window: 8192,
    supports_tools: false,
    supports_structured_output: false,
  }
}

///|
struct OpenAiConfig {
  network : @local.NetworkConfig
  api_key : String?
  default_model : String?
  capabilities : @spi.ModelCapabilities
  reasoning_effort : String?
  max_completion_tokens : Int32?
  thinking_type : String?
  on_reasoning_tokens : ((Int32) -> Unit)?
}

///|
pub fn OpenAiConfig::new(
  network : @local.NetworkConfig,
  api_key? : String,
  default_model? : String,
  capabilities? : @spi.ModelCapabilities,
) -> OpenAiConfig {
  OpenAiConfig::{
    network,
    api_key,
    default_model,
    capabilities: capabilities.unwrap_or(conservative_capabilities()),
    reasoning_effort: None,
    max_completion_tokens: None,
    thinking_type: None,
    on_reasoning_tokens: None,
  }
}

///|
pub fn is_valid_reasoning_effort(effort : String) -> Bool {
  effort == "none" ||
  effort == "minimal" ||
  effort == "low" ||
  effort == "medium" ||
  effort == "high"
}

///|
pub fn OpenAiConfig::with_reasoning_effort(
  self : OpenAiConfig,
  effort : String,
) -> OpenAiConfig {
  { ..self, reasoning_effort: Some(effort), }
}

///|
pub fn OpenAiConfig::with_max_completion_tokens(
  self : OpenAiConfig,
  max_completion_tokens : Int32,
) -> OpenAiConfig {
  { ..self, max_completion_tokens: Some(max_completion_tokens), }
}

///|
pub fn OpenAiConfig::with_thinking_type(
  self : OpenAiConfig,
  thinking_type : String,
) -> OpenAiConfig {
  { ..self, thinking_type: Some(thinking_type), }
}

///|
pub fn OpenAiConfig::with_on_reasoning_tokens(
  self : OpenAiConfig,
  callback : (Int32) -> Unit,
) -> OpenAiConfig {
  { ..self, on_reasoning_tokens: Some(callback), }
}
