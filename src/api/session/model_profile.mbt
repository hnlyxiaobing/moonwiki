///|
pub type ModelProfile = @model.ModelProfile

///|
pub fn default_response_timeout_ms() -> Int32 {
  @local.default_response_timeout_ms()
}

///|
pub fn default_connect_timeout_ms() -> Int32 {
  @local.default_connect_timeout_ms()
}

///|
pub fn effective_connect_timeout_ms(response_timeout_ms : Int32) -> Int32 {
  let connect = default_connect_timeout_ms()
  if response_timeout_ms > 0 && response_timeout_ms < connect {
    response_timeout_ms
  } else {
    connect
  }
}

///|
pub fn model_profile_for(model : String) -> @model.ModelProfile {
  @model.model_profile_for(model)
}

///|
pub fn model_profile_label(model : String) -> String {
  @model.model_profile_label(model)
}

///|
pub fn model_timeout_preflight_warning(
  model : String,
  effective_response_timeout_ms : Int32,
) -> String? {
  @model.model_timeout_preflight_warning(model, effective_response_timeout_ms)
}

///|
pub type ReasoningTracker = @usecases.ReasoningTracker

///|
pub fn make_reasoning_tracker() -> ReasoningTracker {
  @usecases.ReasoningTracker::make()
}

///|
pub fn is_valid_reasoning_effort(effort : String) -> Bool {
  @model_openai.is_valid_reasoning_effort(effort)
}
