// Pure provider/model latency and timeout capability profiles.
//
// The profiles are deliberately conservative metadata, not performance
// guarantees. Only models with observed ledger evidence get a named slow
// profile; unknown models and unverified model ids use a safe generation
// default without fabricated latency numbers. No environment, filesystem,
// clock, or network access happens here.

///|
/// Coarse latency/capability class of a model profile.
#derive(Eq, Debug)
pub(all) enum ModelLatencyClass {
  /// Observed slow responses requiring a long generation timeout.
  Slow
  /// Observed interactive range (reserved for future verified profiles).
  Standard
  /// No verified timing evidence; use the safe generation default.
  Unverified
}

///|
/// Human-readable latency class label.
pub fn ModelLatencyClass::label(self : ModelLatencyClass) -> String {
  match self {
    Slow => "slow"
    Standard => "standard"
    Unverified => "unverified"
  }
}

///|
/// Provider/model capability profile used by timeout defaults and preflight
/// warnings.
#derive(Eq, Debug)
pub(all) struct ModelProfile {
  /// Stable profile id (the matched model id, or "unknown").
  profile_id : String
  latency : ModelLatencyClass
  /// Minimum timeout we recommend for a generation request.
  recommended_response_timeout_ms : Int32
  /// Observed approximate upstream disconnect point, only when evidence exists.
  upstream_disconnect_observed_ms : Int32?
  /// Whether this model has been observed to report output tokens above the
  /// requested max_output_tokens.
  may_exceed_requested_output_tokens : Bool
  /// Calibrated default OpenAI-compatible `reasoning_effort` (`None` when not
  /// calibrated; an explicit CLI/settings value always overrides it).
  reasoning_effort : String?
  /// Fixed, content-free note safe for logs and reports.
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
/// Stable one-line profile label for startup output/diagnostics.
pub fn model_profile_label(model : String) -> String {
  let profile = model_profile_for(model)
  profile.profile_id + "[" + profile.latency.label() + "]"
}

///|
/// Look up the provider/model profile for a model id.
///
/// Named profiles: `doubao-seed-2.1-pro` (observed slow pages up to ~300 s,
/// upstream disconnect near ~300 s, possible output-token overshoot),
/// `deepseek-v4.1-flash-1214` (unverified timing; safe default), and
/// `glm-5.3-flash` (probe-calibrated OpenAI-compatible default `reasoning_effort`
/// `"low"` after default effort exhausted 92% of 4096 output tokens on
/// reasoning; timing class stays `Unverified`). Every other model id falls back
/// to an unknown/unverified safe default; no precise latency number is invented
/// for an unverified model.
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
      note: "probe-calibrated reasoning_effort default low (override with --reasoning-effort); unverified timing profile, using the safe generation default 300000 ms",
    }
  } else {
    ModelProfile::{
      profile_id: "unknown",
      latency: Unverified,
      recommended_response_timeout_ms: 300000,
      upstream_disconnect_observed_ms: None,
      may_exceed_requested_output_tokens: false,
      reasoning_effort: None,
      note: "unknown model; using the safe generation default 300000 ms",
    }
  }
}

///|
/// Startup/preflight warning when the effective response timeout is shorter
/// than the model profile's recommended timeout. Returns an actionable message
/// (with actual and recommended values) or `None` when the timeout is adequate.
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
