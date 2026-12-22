// Offline deterministic-shadow evaluation mode (ADR-033 Phase 2).
//
// Runs the zero-model deterministic block compiler over a local repository
// fixture through the same template/render/validation/citation-audit/contract
// gate as model pages and prints one JSON summary line. It never calls a model,
// never publishes artifacts and never touches workspace state. Measured page
// markdown stays in the use-case report (in memory); this mode only emits the
// deterministic summary fields.

///|
/// Escape one string for a JSON double-quoted value.
fn shadow_json_string(text : String) -> String {
  let buf = StringBuilder()
  buf.write_char('"')
  for c in text {
    let code = c.to_int()
    if c == '"' {
      buf.write_string("\\\"")
    } else if c == '\\' {
      buf.write_string("\\\\")
    } else if code == 10 {
      buf.write_string("\\n")
    } else if code == 13 {
      buf.write_string("\\r")
    } else if code == 9 {
      buf.write_string("\\t")
    } else if code < 32 {
      buf.write_char(' ')
    } else {
      buf.write_char(c)
    }
  }
  buf.write_char('"')
  buf.to_string()
}

///|
/// Serialize a string array as a JSON array.
fn shadow_json_array(items : Array[String]) -> String {
  let mut out = "["
  let mut i = 0
  while i < items.length() {
    if i > 0 {
      out = out + ","
    }
    out = out + shadow_json_string(items[i])
    i = i + 1
  }
  out + "]"
}

///|
/// Run the deterministic shadow evaluation for one local repository path and
/// return one JSON summary line.
pub fn run_deterministic_shadow(target : String) -> Result[String, EvalError] {
  let source = match @session.make_local_source(target, "") {
    Ok(s) => s
    Err(e) => return Err(InvalidFixture("shadow source: " + e.kind()))
  }
  let policy = match
    @spi.InventoryPolicy::make([], [".qoder/**"], 50_000, 1_073_741_824) {
    Ok(p) => p
    Err(e) => return Err(InvalidFixture("shadow policy: " + e.message()))
  }
  let base = @session.GenerateOptions::default(
    "eval-shadow", source, policy, "deterministic", "none", "zh", "1970-01-01T00:00:00Z",
  )
  let options = @session.GenerateOptions::{
    ..base,
    tool_version: "moonwiki eval shadow",
  }
  let git = @git.GitCliAccess::system()
  let model = @spi.RecordingModelProvider::make(model_caps(), [])
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let cancel = @spi.FakeCancellationToken::make()
  let report = match @usecases.deterministic_shadow(services, options, cancel) {
    Ok(r) => r
    Err(e) => return Err(InvalidFixture("shadow run failed: " + e.kind()))
  }
  let mut pages_json = "["
  let mut i = 0
  while i < report.pages.length() {
    let page = report.pages[i]
    if i > 0 {
      pages_json = pages_json + ","
    }
    let reason = match page.reason {
      Some(r) => shadow_json_string(r)
      None => "null"
    }
    pages_json = pages_json +
      "{" +
      "\"page_id\":" +
      shadow_json_string(page.page_id) +
      ",\"package_root\":" +
      shadow_json_string(page.package_root) +
      ",\"doc_kind\":" +
      shadow_json_string(page.doc_kind) +
      ",\"source\":" +
      shadow_json_string(page.source) +
      ",\"compiled\":" +
      (if page.compiled { "true" } else { "false" }) +
      ",\"reason\":" +
      reason +
      ",\"validation_ok\":" +
      (if page.validation_ok { "true" } else { "false" }) +
      ",\"advisory_codes\":" +
      shadow_json_array(page.advisory_codes) +
      ",\"error_codes\":" +
      shadow_json_array(page.error_codes) +
      ",\"facts_files\":" +
      page.facts_files.to_string() +
      ",\"facts_symbols\":" +
      page.facts_symbols.to_string() +
      ",\"facts_dependencies\":" +
      page.facts_dependencies.to_string() +
      ",\"facts_config_keys\":" +
      page.facts_config_keys.to_string() +
      ",\"facts_tests\":" +
      page.facts_tests.to_string() +
      ",\"facts_excerpts\":" +
      page.facts_excerpts.to_string() +
      ",\"unsupported_languages\":" +
      shadow_json_array(page.unsupported_languages) +
      "}"
    i = i + 1
  }
  pages_json = pages_json + "]"
  Ok(
    "{" +
    "\"mode\":\"deterministic-shadow\"" +
    ",\"run_id\":" +
    shadow_json_string(report.run_id) +
    ",\"pages_compiled\":" +
    report.pages_compiled.to_string() +
    ",\"pages_passed\":" +
    report.pages_passed.to_string() +
    ",\"pages_advisory\":" +
    report.pages_advisory.to_string() +
    ",\"warnings\":" +
    shadow_json_array(report.warnings) +
    ",\"pages\":" +
    pages_json +
    "}",
  )
}
