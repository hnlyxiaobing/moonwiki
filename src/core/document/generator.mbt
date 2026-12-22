// Generator mode vocabulary (ADR-033 Phase 3, additive).
//
// `llm` is the historical whole-page PageJson path and remains the default.
// `hybrid` combines the deterministic base with narrative LLM slots in one
// per-page call. `deterministic` runs only the deterministic block compiler
// with zero model calls.

///|
/// Page generation mode.
#derive(Eq, Debug)
pub(all) enum GeneratorMode {
  /// Historical whole-page PageJson generator (default, unchanged).
  Llm
  /// Deterministic base + narrative LLM slots (one multi-slot call per page).
  Hybrid
  /// Deterministic block compiler only (zero model calls).
  Deterministic
}

///|
/// Canonical lowercase spelling used in CLI/state/report.
pub fn GeneratorMode::to_string(self : GeneratorMode) -> String {
  match self {
    Llm => "llm"
    Hybrid => "hybrid"
    Deterministic => "deterministic"
  }
}

///|
/// Parse the canonical CLI spelling (`llm` | `hybrid` | `deterministic`).
pub fn parse_generator_mode(spec : String) -> GeneratorMode? {
  let text = spec.trim().to_owned()
  if text == "llm" {
    Some(Llm)
  } else if text == "hybrid" {
    Some(Hybrid)
  } else if text == "deterministic" {
    Some(Deterministic)
  } else {
    None
  }
}
