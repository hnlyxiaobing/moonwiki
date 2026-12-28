///|
#derive(Eq, Debug)
pub(all) enum ModelLatencyClass {
  Slow
  Standard
  Unverified
}

///|
pub fn ModelLatencyClass::label(self : ModelLatencyClass) -> String {
  match self {
    Slow => "slow"
    Standard => "standard"
    Unverified => "unverified"
  }
}

///|
#derive(Eq, Debug)
pub(all) struct ModelProfile {
  profile_id : String
  latency : ModelLatencyClass
  recommended_response_timeout_ms : Int32
  upstream_disconnect_observed_ms : Int32?
  may_exceed_requested_output_tokens : Bool
  reasoning_effort : String?
  temperature_mode : ModelTemperatureMode
  note : String
}

///|
pub fn ModelProfile::profile_id(self : ModelProfile) -> String {
  self.profile_id
}

///|
pub fn ModelProfile::latency(self : ModelProfile) -> ModelLatencyClass {
  self.latency
}

///|
pub fn ModelProfile::recommended_response_timeout_ms(
  self : ModelProfile,
) -> Int32 {
  self.recommended_response_timeout_ms
}

///|
pub fn ModelProfile::upstream_disconnect_observed_ms(
  self : ModelProfile,
) -> Int32? {
  self.upstream_disconnect_observed_ms
}

///|
pub fn ModelProfile::may_exceed_requested_output_tokens(
  self : ModelProfile,
) -> Bool {
  self.may_exceed_requested_output_tokens
}

///|
pub fn ModelProfile::reasoning_effort(self : ModelProfile) -> String? {
  self.reasoning_effort
}

///|
pub fn ModelProfile::note(self : ModelProfile) -> String {
  self.note
}

///|
pub fn ModelProfile::is_slow(self : ModelProfile) -> Bool {
  self.latency is Slow
}

///|

///|
#derive(Eq, Debug)
pub(all) enum ModelTemperatureMode {
  Configurable
  Omitted
}

///|
pub fn ModelProfile::temperature_mode(
  self : ModelProfile,
) -> ModelTemperatureMode {
  self.temperature_mode
}

///|
pub fn model_temperature_for(model : String) -> Double? {
  match model_profile_for(model).temperature_mode {
    Omitted => None
    Configurable => Some(0.0)
  }
}

///|
pub fn model_profile_label(model : String) -> String {
  let profile = model_profile_for(model)
  profile.profile_id + "[" + profile.latency.label() + "]"
}

///|
pub fn model_profile_for(model : String) -> ModelProfile {
  let id = model.trim().to_owned()
  if id == "doubao-seed-2.1-pro" {
    ModelProfile::{
      profile_id: "doubao-seed-2.1-pro",
      latency: Slow,
      recommended_response_timeout_ms: 300000,
      upstream_disconnect_observed_ms: Some(300000),
      may_exceed_requested_output_tokens: true,
      reasoning_effort: None,
      temperature_mode: Configurable,
      note: "slow-response profile: observed successful pages up to ~300 s, upstream close near ~300 s, and output tokens reported above requested max_output_tokens",
    }
  } else if id == "deepseek-v4.1-flash-1214" {
    ModelProfile::{
      profile_id: "deepseek-v4.1-flash-1214",
      latency: Unverified,
      recommended_response_timeout_ms: 300000,
      upstream_disconnect_observed_ms: None,
      may_exceed_requested_output_tokens: false,
      reasoning_effort: None,
      temperature_mode: Configurable,
      note: "no verified timing profile; using the safe generation default 300000 ms",
    }
  } else if id == "glm-5.3-flash" {
    ModelProfile::{
      profile_id: "glm-5.3-flash",
      latency: Unverified,
      recommended_response_timeout_ms: 300000,
      upstream_disconnect_observed_ms: None,
      may_exceed_requested_output_tokens: false,
      reasoning_effort: Some("low"),
      temperature_mode: Configurable,
      note: "probe-calibrated reasoning_effort default low (override with --reasoning-effort); unverified timing profile, using the safe generation default 300000 ms",
    }
  } else if id == "kimi-k3.1-pro" {
    ModelProfile::{
      profile_id: "kimi-k3.1-pro",
      latency: Unverified,
      recommended_response_timeout_ms: 300000,
      upstream_disconnect_observed_ms: None,
      may_exceed_requested_output_tokens: false,
      reasoning_effort: None,
      temperature_mode: Omitted,
      note: "fixed-temperature gateway model: requests omit the temperature field (observed HTTP 400 when temperature was sent)",
    }
  } else {
    ModelProfile::{
      profile_id: "unknown",
      latency: Unverified,
      recommended_response_timeout_ms: 300000,
      upstream_disconnect_observed_ms: None,
      may_exceed_requested_output_tokens: false,
      reasoning_effort: None,
      temperature_mode: Configurable,
      note: "unknown model; using the safe generation default 300000 ms",
    }
  }
}

///|
pub fn model_timeout_preflight_warning(
  model : String,
  effective_response_timeout_ms : Int32,
) -> String? {
  let profile = model_profile_for(model)
  let recommended = profile.recommended_response_timeout_ms
  if effective_response_timeout_ms >= recommended {
    return None
  }
  let trimmed = model.trim().to_owned()
  let model_label = if trimmed.length() == 0 { "(no model)" } else { trimmed }
  let recommendation = "increase it with --timeout-ms " +
    recommended.to_string() +
    " or `mw config set --user model.response_timeout_ms " +
    recommended.to_string() +
    "`"
  match profile.latency {
    Slow =>
      Some(
        "model " +
        model_label +
        " has a slow-response profile (" +
        profile.note +
        "); effective response timeout " +
        effective_response_timeout_ms.to_string() +
        " ms is below the recommended " +
        recommended.to_string() +
        " ms; " +
        recommendation,
      )
    _ =>
      Some(
        "model " +
        model_label +
        " profile is " +
        profile.latency.label() +
        " (" +
        profile.note +
        "); effective response timeout " +
        effective_response_timeout_ms.to_string() +
        " ms is below the safe generation default " +
        recommended.to_string() +
        " ms; " +
        recommendation,
      )
  }
}
