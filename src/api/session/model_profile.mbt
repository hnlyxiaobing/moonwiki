// Additive Session-layer exposure of the pure timeout/model-profile metadata
// (ADR-037; api:session@v2 additive only). The cli cannot import core/model
// directly, so it reaches these pure helpers through the api/session wall.

///|
/// Re-exported provider/model capability profile (pure core/model data).
pub type ModelProfile = @model.ModelProfile

///|
/// Default response/header/generation timeout (300 000 ms).
pub fn default_response_timeout_ms() -> Int32 {
  @local.default_response_timeout_ms()
}

///|
/// Default connect/TLS timeout (15 000 ms).
pub fn default_connect_timeout_ms() -> Int32 {
  @local.default_connect_timeout_ms()
}

///|
/// Effective connect/TLS deadline: the shorter of the configured connect
/// timeout and the response timeout, so a short explicit timeout bounds the
/// whole exchange.
pub fn effective_connect_timeout_ms(response_timeout_ms : Int32) -> Int32 {
  let connect = default_connect_timeout_ms()
  if response_timeout_ms > 0 && response_timeout_ms < connect {
    response_timeout_ms
  } else {
    connect
  }
}

///|
/// Look up the pure provider/model latency profile for `model`.
pub fn model_profile_for(model : String) -> @model.ModelProfile {
  @model.model_profile_for(model)
}

///|
/// Stable one-line model profile label for startup/status output.
pub fn model_profile_label(model : String) -> String {
  @model.model_profile_label(model)
}

///|
/// Actionable startup/preflight warning when the effective response timeout is
/// below the model profile recommendation; `None` when adequate.
pub fn model_timeout_preflight_warning(
  model : String,
  effective_response_timeout_ms : Int32,
) -> String? {
  @model.model_timeout_preflight_warning(model, effective_response_timeout_ms)
}

///|
/// Re-exported non-SPI reasoning diagnostics tracker type (ADR-043).
pub type ReasoningTracker = @usecases.ReasoningTracker

///|
/// Construct a fresh per-run `ReasoningTracker` (no global singleton).
pub fn make_reasoning_tracker() -> ReasoningTracker {
  @usecases.ReasoningTracker::make()
}

///|
/// Whether `effort` is a valid OpenAI-compatible `reasoning_effort` value
/// (`none`, `minimal`, `low`, `medium`, `high`).
pub fn is_valid_reasoning_effort(effort : String) -> Bool {
  @model_openai.is_valid_reasoning_effort(effort)
}
