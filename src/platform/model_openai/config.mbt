// platform/model_openai: trusted adapter configuration.
//
// `OpenAiConfig` carries only values that come from user-level trusted
// configuration (architecture §9.1): an already-validated
// `@local.NetworkConfig`, an in-memory API key, an optional default model name
// and declared `@spi.ModelCapabilities`. The adapter never reads
// `NetworkConfig::api_key_env`, environment variables, repository files or the
// clock; environment lookup and model-capability selection belong to the api
// assembly root.

///|
/// Conservative capability defaults used when the caller does not declare any.
///
/// The numbers are deliberately modest placeholders that are safe for *any*
/// OpenAI-compatible endpoint: they never promise tools, structured output or a
/// large context window. They are NOT derived from a model name and are NOT
/// pricing data; a real deployment must pass the limits of the model it
/// configured (the api assembly root). `supports_structured_output` is `false`
/// because this adapter only sends the conservative `json_object` response
/// format, never a full JSON schema.
fn conservative_capabilities() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 8192,
    // ADR-022: 0 means "unknown output capability", not a 2048-token limit.
    max_output_tokens: 0,
    context_window: 8192,
    supports_tools: false,
    supports_structured_output: false,
  }
}

///|
/// Trusted configuration for the OpenAI-compatible adapter.
///
/// * `network` is an already validated `@local.NetworkConfig`; its base URL may
///   carry a path prefix (`https://api.openai.com/v1`) and may end with `/`.
///   The adapter appends the fixed `/chat/completions` suffix.
/// * `api_key` is an in-memory secret supplied by the caller. `None` sends no
///   `Authorization` header (private unauthenticated gateways); the key is never
///   read from the environment, never logged and never echoed by an error.
/// * `default_model` is a defensive fallback for an empty request model name.
///   `api:spi@v2` rejects empty model names in `ModelRequest::make`, so a valid
///   request model is normally authoritative.
/// * `capabilities` is reported verbatim by [`OpenAiProvider::capabilities`].
///
/// This type intentionally does not derive `Debug`: the API key must never be
/// rendered by a derived formatter.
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
/// Build a configuration.
///
/// Omitting `api_key` means "no authentication"; omitting `capabilities` uses
/// the conservative, model-name-independent defaults documented on
/// `conservative_capabilities`. Validation of the values happens in
/// [`OpenAiProvider::new`].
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
/// Whether `effort` is one of the supported OpenAI-compatible `reasoning_effort`
/// levels (`none`, `minimal`, `low`, `medium`, `high`). Exact lowercase match;
/// `disabled` is NOT a reasoning_effort level and is rejected here.
pub fn is_valid_reasoning_effort(effort : String) -> Bool {
  effort == "none" ||
  effort == "minimal" ||
  effort == "low" ||
  effort == "medium" ||
  effort == "high"
}

///|
/// Set explicit `reasoning_effort` (validated in `OpenAiProvider::new`).
/// Omitted by default so legacy requests stay byte-identical.
pub fn OpenAiConfig::with_reasoning_effort(
  self : OpenAiConfig,
  effort : String,
) -> OpenAiConfig {
  { ..self, reasoning_effort: Some(effort), }
}

///|
/// Set explicit `max_completion_tokens` (replacing `max_tokens` on the wire so
/// the two mutually exclusive fields are never sent together).
pub fn OpenAiConfig::with_max_completion_tokens(
  self : OpenAiConfig,
  max_completion_tokens : Int32,
) -> OpenAiConfig {
  { ..self, max_completion_tokens: Some(max_completion_tokens), }
}

///|
/// Set an explicit provider `thinking.type` string (opt-in only; `None` omits
/// the `thinking` object entirely — never sends `disabled` by default).
pub fn OpenAiConfig::with_thinking_type(
  self : OpenAiConfig,
  thinking_type : String,
) -> OpenAiConfig {
  { ..self, thinking_type: Some(thinking_type), }
}

///|
/// Attach the non-SPI per-attempt `reasoning_tokens` diagnostic callback
/// (ADR-043). Invoked synchronously at most once per successful `complete`
/// call, only when a valid non-negative reasoning token count was parsed.
pub fn OpenAiConfig::with_on_reasoning_tokens(
  self : OpenAiConfig,
  callback : (Int32) -> Unit,
) -> OpenAiConfig {
  { ..self, on_reasoning_tokens: Some(callback), }
}
