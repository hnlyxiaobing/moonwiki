// Offline fixtures for eval: fixed model script + provider factories.
//
// Everything here is deterministic and offline: FakeGitAccess (fixed template),
// scripted ModelResponses, Recording/Replay providers from api:spi. No real
// model, no network, no clock. The fake source path is non-existent on
// purpose because FakeGitAccess ignores it and serves its in-memory template.

///|
let fixture_model_name = "eval-model"

///|
let fixture_provider = "eval-provider"

///|
let fixture_language = "en"

///|
let fixture_now = "2026-01-01T00:00:00Z"

///|
pub fn model_caps() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 1000,
    max_output_tokens: 500,
    context_window: 1500,
    supports_tools: true,
    supports_structured_output: false,
  }
}

///|
pub fn emb_caps() -> @spi.EmbeddingCapabilities {
  @spi.EmbeddingCapabilities::{
    max_batch_size: 64,
    max_dimensions: 1024,
    supports_normalization: true,
  }
}

// Build a scripted ModelResponse with deterministic usage. The Err branches
// are unreachable because the fixture inputs validate; abort there per the
// "fixture unreachable branch may abort" rule.

///|
fn model_resp(text : String) -> @spi.ModelResponse {
  // ModelResponse::make returns Self directly (no Result); Usage::make returns
  // Result and its Err branch is unreachable for valid fixture usage, so the
  // abort there is a fixture-unreachable branch.
  match @spi.Usage::make(120, 60, 180) {
    Ok(usage) =>
      @spi.ModelResponse::make(text, @spi.FinishReason::Stop, usage, false)
    Err(_) => abort("eval: Usage::make rejected fixture usage")
  }
}

///|
/// The fixed offline model script. Extra entries beyond what the pipeline
/// consumes are harmless; a shorter-than-needed script surfaces as
/// ScriptExhausted and fails the run (the Recording/Replay strictness
/// guarantee: nothing is fabricated).
pub fn builtin_script() -> Array[@spi.ModelResponse] {
  [
    model_resp("# README\n\nGenerated README body."),
    model_resp("# src-a\n\nGenerated a.mbt body."),
    model_resp("# docs-b\n\nGenerated b.md body."),
    model_resp("# overview\n\nOverview page body."),
    model_resp("# page-05\n\nPage 05 body."),
    model_resp("# page-06\n\nPage 06 body."),
    model_resp("# page-07\n\nPage 07 body."),
    model_resp("# page-08\n\nPage 08 body."),
    model_resp("# page-09\n\nPage 09 body."),
    model_resp("# page-10\n\nPage 10 body."),
    model_resp("# page-11\n\nPage 11 body."),
    model_resp("# page-12\n\nPage 12 body."),
  ]
}

///|
/// Build a fresh FakeGitAccess from the fixed default template.
pub fn make_git() -> Result[@spi.FakeGitAccess, EvalError] {
  match @spi.FakeGitAccess::default() {
    Ok(git) => Ok(git)
    Err(e) => Err(InvalidFixture("fake git: " + e.message()))
  }
}

///|
/// Build GenerateOptions for a run with the given run_id.
pub fn make_options(
  run_id : String,
) -> Result[@usecases.GenerateOptions, EvalError] {
  match @spi.Source::make_local("/tmp/eval-fixture", "") {
    Ok(source) =>
      match @spi.InventoryPolicy::make([], [], 100, 1_000_000) {
        Ok(policy) =>
          Ok(@usecases.GenerateOptions::{
            ..@usecases.GenerateOptions::default(
              run_id, source, policy, fixture_model_name, fixture_provider, fixture_language,
              fixture_now,
            ),
            output_format: @session.OutputFormat::Markdown,
          })
        Err(e) => Err(InvalidFixture("inventory policy: " + e.message()))
      }
    Err(e) => Err(InvalidFixture("source: " + e.message()))
  }
}

///|
fn make_config() -> @session.SessionConfig {
  @session.SessionConfig::make(
    fixture_model_name, fixture_provider, fixture_language,
  )
}
