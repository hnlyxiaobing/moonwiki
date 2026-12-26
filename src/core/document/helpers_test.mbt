///|
fn fixture_path(path : String) -> @model.RepoPath {
  match @model.RepoPath::parse(path) {
    Ok(p) => p
    Err(e) => abort("test fixture: invalid repo path: " + e.message())
  }
}

///|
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
fn fixture_page_json() -> String {
  "{\"schema_version\":1,\"page_id\":\"modules/auth\",\"confidence\":\"medium\",\"blocks\":[" +
  "{\"type\":\"heading\",\"level\":2,\"text\":\"职责\"}," +
  "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"登录由 AuthService.login 发起。\",\"evidence_ids\":[\"ev_0001\"]}," +
  "{\"type\":\"claim\",\"kind\":\"inference\",\"text\":\"可能用于内部部署。\",\"evidence_ids\":[]}," +
  "{\"type\":\"paragraph\",\"text\":\"纯文本段落\"}]}"
}

///|
fn fixture_page() -> @document.PageIr {
  match @document.PageIr::parse_json(fixture_page_json()) {
    Ok(page) => page
    Err(e) => abort("test fixture: legal page IR rejected: " + e.message())
  }
}

///|
fn expect_parse_error(json : String) -> @document.DocumentError {
  match @document.PageIr::parse_json(json) {
    Ok(_) => abort("test fixture: expected a parse error")
    Err(e) => e
  }
}
