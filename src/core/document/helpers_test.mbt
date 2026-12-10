// Shared fixtures for the document L0 tests.
//
// Helpers abort only on fixture-unreachable branches (a hand-written valid
// fixture that fails to parse); every expected-failure test calls the public
// API directly and inspects the returned `DocumentError`.

///|
/// Build a validated repository path from a known-good fixture string.
fn fixture_path(path : String) -> @model.RepoPath {
  match @model.RepoPath::parse(path) {
    Ok(p) => p
    Err(e) => abort("test fixture: invalid repo path: " + e.message())
  }
}

///|
/// Build the "认证模块" fixture context with two sources, one duplicated.
fn fixture_context(
  title : String,
  slug : String,
  confidence : @document.Confidence,
  sources : Array[@model.RepoPath],
) -> @document.RenderContext {
  match
    @document.RenderContext::make(
      title, slug, 20, "2026-12-09T10:00:00Z", "abc123", "gpt-5-mini", "zh", confidence,
      sources,
    ) {
    Ok(c) => c
    Err(e) => abort("test fixture: invalid render context: " + e.message())
  }
}

///|
/// A legal page IR fixture with heading, fact, inference and paragraph blocks.
fn fixture_page_json() -> String {
  "{\"schema_version\":1,\"page_id\":\"modules/auth\",\"confidence\":\"medium\",\"blocks\":[" +
  "{\"type\":\"heading\",\"level\":2,\"text\":\"职责\"}," +
  "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"登录由 AuthService.login 发起。\",\"evidence_ids\":[\"ev_0001\"]}," +
  "{\"type\":\"claim\",\"kind\":\"inference\",\"text\":\"可能用于内部部署。\",\"evidence_ids\":[]}," +
  "{\"type\":\"paragraph\",\"text\":\"纯文本段落\"}]}"
}

///|
/// Parse the legal fixture, aborting on a fixture-unreachable failure.
fn fixture_page() -> @document.PageIr {
  match @document.PageIr::parse_json(fixture_page_json()) {
    Ok(page) => page
    Err(e) => abort("test fixture: legal page IR rejected: " + e.message())
  }
}

///|
/// Parse a supposedly invalid document and return its diagnostic.
fn expect_parse_error(json : String) -> @document.DocumentError {
  match @document.PageIr::parse_json(json) {
    Ok(_) => abort("test fixture: expected a parse error")
    Err(e) => e
  }
}
