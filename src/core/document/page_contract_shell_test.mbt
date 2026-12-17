// L0 tests for ADR-012 §C (small-scope length scaling) and §D (shell-page
// placeholder ratio and per-section minimum).

///|
fn shell_pad(n : Int32) -> String {
  let mut out = ""
  let mut i = 0
  while i < n {
    out = out + "文"
    i = i + 1
  }
  out
}

///|
fn shell_module_json(per_section : Int32, placeholder : Bool) -> String {
  let sections : Array[String] = [
    "定位与职责", "文件与符号", "依赖与被依赖", "关键流程", "常见改动点",
    "排障",
  ]
  let mut blocks = "{\"type\":\"heading\",\"level\":1,\"text\":\"模块 P\"},{\"type\":\"toc\"}"
  for section in sections {
    blocks = blocks +
      ",{\"type\":\"heading\",\"level\":2,\"text\":\"" +
      section +
      "\"}"
    if placeholder {
      blocks = blocks +
        ",{\"type\":\"paragraph\",\"text\":\"" +
        @document.placeholder_paragraph_prefix() +
        section +
        "。\"}"
    } else if per_section > 0 {
      blocks = blocks +
        ",{\"type\":\"paragraph\",\"text\":\"" +
        shell_pad(per_section) +
        "\"}"
    }
  }
  blocks = blocks +
    ",{\"type\":\"mermaid\",\"source\":\"flowchart TD\\n  A --> B\",\"evidence_ids\":[\"ev_1\"]}"
  let mut index = 0
  while index < 5 {
    blocks = blocks +
      ",{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"来源说明 " +
      index.to_string() +
      "。\",\"evidence_ids\":[\"ev_" +
      (index + 1).to_string() +
      "\"]}"
    index = index + 1
  }
  "{\"schema_version\":1,\"page_id\":\"modules/p\",\"confidence\":\"high\",\"blocks\":[" +
  blocks +
  "]}"
}

///|
fn shell_evidence() -> Array[@model.Evidence] {
  let out : Array[@model.Evidence] = []
  let paths : Array[String] = [
    "src/a.mbt", "src/b.mbt", "src/c.mbt", "src/d.mbt", "src/e.mbt",
  ]
  let mut i = 0
  while i < paths.length() {
    let repo_path = fixture_path(paths[i])
    let ev = match
      @model.Evidence::make(
        "ev_" + (i + 1).to_string(),
        repo_path,
        1,
        2,
        "hash-" + i.to_string(),
        "ex",
      ) {
      Ok(value) => value
      Err(e) => abort("fixture evidence: " + e.message())
    }
    out.push(ev)
    i = i + 1
  }
  out
}

///|
fn shell_page(json : String) -> @document.PageIr {
  match @document.PageIr::parse_json(json) {
    Ok(page) => page
    Err(e) => abort("fixture page: " + e.message())
  }
}

///|
fn shell_has_error(
  report : @document.ValidationReport,
  code : @document.ValidationCode,
) -> Bool {
  for issue in report.errors() {
    if issue.code() == code {
      return true
    }
  }
  false
}

///|
test "small scope scales the length minimum while normal scope keeps it" {
  let page = shell_page(shell_module_json(200, false))
  let small = @document.validate_page_contract(
    page,
    @document.DocKind::Module,
    evidence=shell_evidence(),
    available_sources=1,
  )
  assert_true(
    small.is_ok(),
    msg="a one-source scope may satisfy the scaled minimum: " + small.render(),
  )
  assert_true(
    @document.DocKind::Module.min_chars_for_available_sources(1) == 800,
    msg="one available source scales module to 800",
  )
  assert_true(
    @document.DocKind::Module.min_chars_for_available_sources(5) == 4_000,
    msg="five available sources keep 4000",
  )
  assert_true(
    @document.DocKind::Module.min_chars_for_available_sources(-1) == 4_000,
    msg="unknown source count keeps the nominal minimum",
  )
  let normal = @document.validate_page_contract(
    page,
    @document.DocKind::Module,
    evidence=shell_evidence(),
    available_sources=5,
  )
  assert_true(
    shell_has_error(normal, @document.ValidationCode::ContractTooShort),
    msg="normal scope still blocks the short page: " + normal.render(),
  )
}

///|
test "placeholder-only sections are blocked by ratio and per-section minimum" {
  let page = shell_page(shell_module_json(0, true))
  let report = @document.validate_page_contract(
    page,
    @document.DocKind::Module,
    evidence=shell_evidence(),
  )
  assert_true(
    shell_has_error(report, @document.ValidationCode::ContractSectionTooShort),
    msg="per-section minimum blocks placeholders: " + report.render(),
  )
  assert_true(
    shell_has_error(report, @document.ValidationCode::ContractPlaceholderRatio),
    msg="placeholder ratio blocks an all-placeholder page: " + report.render(),
  )
  let mut legacy_warning = false
  for issue in report.warnings() {
    if issue.code() == @document.ValidationCode::ContractPlaceholderSections {
      legacy_warning = true
    }
  }
  assert_true(legacy_warning, msg="legacy warning remains: " + report.render())
}

///|
test "new tree roots map to their document kinds" {
  let cases : Array[(String, @document.DocKind)] = [
    ("layers/core/core.md", @document.DocKind::Layer),
    ("flows/main/main.md", @document.DocKind::Flow),
    ("api/sdk/sdk.md", @document.DocKind::Api),
    ("config/config.md", @document.DocKind::Config),
    ("ops/ops.md", @document.DocKind::Ops),
    ("testing/tests.md", @document.DocKind::Testing),
    ("glossary/glossary.md", @document.DocKind::Glossary),
    ("faq/faq.md", @document.DocKind::Faq),
    ("coverage/coverage.md", @document.DocKind::Coverage),
    ("index/index.md", @document.DocKind::Index),
  ]
  for pair in cases {
    let (path, kind) = pair
    assert_true(
      @document.doc_kind_for_tree_path(path) == Some(kind),
      msg="tree root for " + path,
    )
  }
}
