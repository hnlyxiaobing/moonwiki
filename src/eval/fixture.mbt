// Offline fixtures for eval: fixed model script + provider factories.
//
// Everything here is deterministic and offline: FakeGitAccess (fixed template),
// scripted PageJson ModelResponses, Recording/Replay providers from api:spi.
// No real model, no network, no clock. The fake source path is non-existent on
// purpose because FakeGitAccess ignores it and serves its in-memory template.
//
// ADR-010: PageJson is the sole publish protocol. The default fake repository
// plans exactly two pages (`src` then `docs`); the fixed script below returns a
// contract-compliant strict PageIr JSON page grounded in each page's offered
// evidence ids, so record + replay exercise the real template, citation audit
// and page-contract gates instead of the retired Markdown protocol.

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
/// Deterministic filler for the contract body-length minimum of the fixture
/// page's DocKind, with a small margin over the minimum (Module 4000,
/// Architecture 8000) so template and citation text never erode the check.
fn fixture_padding(count : Int32) -> String {
  let mut out = ""
  let mut i = 0
  while i < count {
    out = out + "x"
    i = i + 1
  }
  out
}

///|
/// Build one strict PageIr JSON page for the default eval fixture.
///
/// `page_id` must be path-shaped, `sections` must list every required section
/// of the page's DocKind in template order, and `evidence_id` must be one of
/// the evidence ids offered in that page's request (never fabricated). The
/// first required section carries a fact claim citing `evidence_id`; every
/// required section carries body text; the last required section carries
/// `padding` filler characters so the DocKind minimum body length is met.
/// Escape-free inputs are a fixture invariant: page ids, titles, sections and
/// evidence ids below are fixed literals with no JSON metacharacters.
fn fixture_page_json(
  page_id : String,
  title : String,
  sections : Array[String],
  evidence_id : String,
  padding : Int32,
) -> String {
  let mut blocks = "{\"type\":\"heading\",\"level\":1,\"text\":\"" +
    title +
    "\"}"
  let per_section_padding = if sections.length() > 0 {
    padding / sections.length()
  } else {
    0
  }
  let mut i = 0
  while i < sections.length() {
    let section = sections[i]
    blocks = blocks +
      ",{\"type\":\"heading\",\"level\":2,\"text\":\"" +
      section +
      "\"}"
    if i == 0 {
      blocks = blocks +
        ",{\"type\":\"paragraph\",\"text\":\"本节内容基于页面证据。\"}" +
        ",{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"来源依据 1。\",\"evidence_ids\":[\"" +
        evidence_id +
        "\"]}"
    } else {
      blocks = blocks +
        ",{\"type\":\"paragraph\",\"text\":\"" +
        section +
        "相关说明。\"}"
    }
    // ADR-012 §D: spread filler across every required section.
    if per_section_padding > 0 {
      blocks = blocks +
        ",{\"type\":\"paragraph\",\"text\":\"" +
        fixture_padding(per_section_padding) +
        "\"}"
    }
    i = i + 1
  }
  "{\"schema_version\":1,\"page_id\":\"" +
  page_id +
  "\",\"confidence\":\"high\",\"blocks\":[" +
  blocks +
  "]}"
}

///|
/// The fixed offline model script. Extra entries beyond what the pipeline
/// consumes are harmless; a shorter-than-needed script surfaces as
/// ScriptExhausted and fails the run (the Recording/Replay strictness
/// guarantee: nothing is fabricated).
///
/// The default `FakeGitAccess` plan yields two pages, in this deterministic
/// order:
///   1. `src`  (PageKind::ReferencedPackage -> DocKind::Module), whose page
///      evidence offers only `src/a.mbt#L1-L3`;
///   2. `docs` (PageKind::Architecture -> DocKind::Architecture), whose page
///      evidence offers only `docs/b.md#L1-L1`.
/// Each page fills every required section of its DocKind, clears the kind's
/// minimum body length, and cites its evidence id in a fact claim (the
/// deterministic template adds the evidence-grounded Mermaid skeleton), so the
/// rendered output passes links / references / citation audit / mermaid /
/// frontmatter / contract validation.
pub fn builtin_script() -> Array[@spi.ModelResponse] {
  [
    model_resp(
      fixture_page_json(
        "src",
        "src",
        [
          "定位与职责", "文件与符号", "依赖与被依赖", "关键流程",
          "常见改动点", "排障",
        ],
        "src/a.mbt#L1-L3",
        4400,
      ),
    ),
    model_resp(
      fixture_page_json(
        "docs",
        "Architecture",
        ["架构概览", "组件边界", "依赖方向", "关键流程"],
        "docs/b.md#L1-L1",
        8400,
      ),
    ),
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
          Ok(
            @usecases.GenerateOptions::default(
              run_id, source, policy, fixture_model_name, fixture_provider, fixture_language,
              fixture_now,
            ),
          )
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
