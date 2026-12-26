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

///|
fn model_resp(text : String) -> @spi.ModelResponse {
  match @spi.Usage::make(120, 60, 180) {
    Ok(usage) =>
      @spi.ModelResponse::make(text, @spi.FinishReason::Stop, usage, false)
    Err(_) => abort("eval: Usage::make rejected fixture usage")
  }
}

///|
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
pub fn make_git() -> Result[@spi.FakeGitAccess, EvalError] {
  match @spi.FakeGitAccess::default() {
    Ok(git) => Ok(git)
    Err(e) => Err(InvalidFixture("fake git: " + e.message()))
  }
}

///|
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
