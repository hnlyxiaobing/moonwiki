// Blackbox L0 tests for the deterministic page block compiler (ADR-033
// Phase 2): golden structure, contract, render, citation audit and repeatability
// for every converged DocKind, plus honest advisory-layer behavior.

///|
/// Build one item with an id derived from its path and line count.
fn dt_item(
  path : String,
  lang : String,
  text : String,
) -> @context.EvidenceItem {
  let lines = text.split("\n").count()
  let end_line = if lines > 0 { lines } else { 1 }
  let id = path + "#L1-L" + end_line.to_string()
  ft_item(id, path, lang, 1, end_line, text)
}

///|
/// Build one coverage evidence item with a repository path so the shared
/// pipeline evidence pool can resolve its citations.
fn dt_coverage_item(path : String, text : String) -> @context.EvidenceItem {
  let repo_path = match @model.RepoPath::parse(path) {
    Ok(p) => Some(p)
    Err(_) => abort("dt fixture: coverage path: " + path)
  }
  let lines = text.split("\n").count()
  let end_line = if lines > 0 { lines } else { 1 }
  let meta : Array[String] = [
    "kind=coverage",
    "language=text",
    "lines=1-" + end_line.to_string(),
  ]
  match
    @context.EvidenceItem::make(
      path + "#L1-L" + end_line.to_string(),
      @context.EvidenceKind::Coverage,
      repo_path,
      0.0,
      text,
      meta,
    ) {
    Ok(item) => item
    Err(_) => abort("dt fixture: coverage item")
  }
}

///|
/// Build a rich deterministic evidence set covering code, docs, config, tests
/// and coverage with more than five distinct source files.
fn dt_rich_items() -> Array[@context.EvidenceItem] {
  let items : Array[@context.EvidenceItem] = []
  items.push(
    dt_item("packages/alpha/moon.pkg", "toml", "import {\n  \"demo/beta\"\n}\n"),
  )
  let mut i = 1
  while i <= 6 {
    let n = i.to_string()
    let mut comment = ""
    let mut k = 1
    while k <= 8 {
      comment = comment +
        "// alpha file " +
        n +
        " explanatory note " +
        k.to_string() +
        " describing the deterministic data flow, module boundary, configuration surface, test coverage and common maintenance changes for maintainers of the alpha package.\n"
      k = k + 1
    }
    let import_block = if i == 1 {
      "import {\n  \"demo/beta\"\n}\n\n"
    } else {
      ""
    }
    items.push(
      dt_item(
        "packages/alpha/src/a" + n + ".mbt",
        "moonbit",
        comment +
        "\n" +
        import_block +
        "pub fn alpha_fn_" +
        n +
        "(input : Int32) -> Int32 {\n  input + " +
        n +
        "\n}\n\npub struct AlphaStruct" +
        n +
        " {\n  value : Int32\n}\n\npub fn alpha_helper_" +
        n +
        "(text : String) -> String {\n  text\n}\n",
      ),
    )
    i = i + 1
  }
  items.push(
    dt_item(
      "packages/alpha/README.md", "markdown", "# Alpha Package\n\nAlpha package documentation explains the deterministic module guide, the evidence binding contract and the quick start workflow for local contributors.\n\n## Quick Start\n\nmoon build\nmoon run src/main\nmoon test\n\n## Configuration\n\nThe alpha package reads its trusted configuration from the user-level config file and keeps repository configuration restricted to safe repository settings. Never place credentials, access tokens or private keys inside repository files. Security constraints keep secret redaction enabled and exclude generated metadata from evidence. This documentation paragraph continues with deterministic repository facts only and avoids narrative speculation.\n",
    ),
  )
  let mut guide = "# Alpha Maintainer Guide\n\n"
  let mut g = 1
  while g <= 12 {
    guide = guide +
      "Section " +
      g.to_string() +
      " describes deterministic module layout, file ownership, symbol naming, dependency direction between packages, configuration keys and their defaults, troubleshooting steps and common change points for maintainers. Each sentence is repository evidence used by the deterministic compiler excerpt mechanism and contains no model-authored claims.\n\n"
    g = g + 1
  }
  items.push(dt_item("packages/alpha/docs/guide.md", "markdown", guide))
  items.push(
    dt_item(
      "packages/alpha/config.toml", "toml", "default_mode = \"strict\"\nmax_items = 42\nsecret_redact = true\ntoken_env = \"ALPHA_TOKEN\"\n",
    ),
  )
  items.push(
    dt_item(
      "packages/alpha/src/a_test.mbt", "moonbit", "test \"alpha works\" {\n  assert_eq(alpha_fn_1(1), 2)\n}\n\ntest \"alpha helper works\" {\n  assert_eq(alpha_helper_1(\"x\"), \"x\")\n}\n",
    ),
  )
  items.push(
    dt_coverage_item(
      "coverage/report.txt", "analyzed=12 skipped=1 coverage=92%",
    ),
  )
  items
}

///|
/// Graph matching the rich evidence paths (alpha package manifest + sources).
fn dt_rich_graph() -> @graph.PackageGraph {
  ft_graph(
    [
      "packages/alpha/moon.pkg", "packages/alpha/src/a1.mbt", "packages/alpha/src/a2.mbt",
      "packages/alpha/src/a3.mbt", "packages/alpha/src/a4.mbt", "packages/alpha/src/a5.mbt",
      "packages/alpha/src/a6.mbt", "packages/alpha/README.md", "packages/alpha/docs/guide.md",
      "packages/alpha/config.toml", "packages/alpha/src/a_test.mbt", "coverage/report.txt",
    ],
    [ft_manifest("packages/alpha/moon.pkg", "import {\n  \"demo/beta\"\n}\n")],
  )
}

///|
/// Build the model evidence list matching the rich evidence items.
fn dt_evidence(items : Array[@context.EvidenceItem]) -> Array[@model.Evidence] {
  let out : Array[@model.Evidence] = []
  let mut i = 0
  while i < items.length() {
    let item = items[i]
    match item.path() {
      Some(path) => {
        let lines = item.metadata()
        let mut range = "1-1"
        let mut m = 0
        while m < lines.length() {
          if lines[m].has_prefix("lines=") {
            range = lines[m][6:lines[m].length()].to_owned()
          }
          m = m + 1
        }
        let mut start = 1
        let mut end = 1
        match range.split_once("-") {
          Some((a, b)) =>
            match (dt_uint(a.to_owned()), dt_uint(b.to_owned())) {
              (Some(s), Some(e)) => {
                start = s
                end = e
              }
              _ => ()
            }
          None => ()
        }
        match
          @model.Evidence::make(
            item.evidence_id(),
            path,
            start,
            end,
            "hash",
            "ex-" + item.evidence_id(),
          ) {
          Ok(ev) => out.push(ev)
          Err(e) => abort("dt fixture: invalid evidence: " + e.message())
        }
      }
      None => ()
    }
    i = i + 1
  }
  out
}

///|
/// Parse a small non-negative integer.
fn dt_uint(text : String) -> Int32? {
  if text.length() == 0 {
    return None
  }
  let mut value = 0
  let mut i = 0
  while i < text.length() {
    let code = text.at(i).to_int()
    if code < 48 || code > 57 {
      return None
    }
    value = value * 10 + (code - 48)
    i = i + 1
  }
  Some(value)
}

///|
/// Snapshot matching the rich evidence paths with hash `hash`.
fn dt_snapshot(paths : Array[String]) -> @model.Snapshot {
  let entries : Array[@model.FileEntry] = []
  let mut i = 0
  while i < paths.length() {
    let path = paths[i]
    let repo_path = match @model.RepoPath::parse(path) {
      Ok(p) => p
      Err(_) => abort("dt fixture: path: " + path)
    }
    match
      @model.FileEntry::make(
        repo_path,
        10,
        "moonbit",
        @model.FileKind::Source,
        "hash",
        true,
        None,
        @model.Sensitivity::Normal,
      ) {
      Ok(entry) => entries.push(entry)
      Err(_) => abort("dt fixture: file entry: " + path)
    }
    i = i + 1
  }
  match
    @model.Snapshot::make(
      "snap",
      Some("abc123"),
      @model.SourceKind::Git,
      "",
      "pol",
      "man",
      entries,
    ) {
    Ok(snapshot) => snapshot
    Err(_) => abort("dt fixture: snapshot")
  }
}

///|
/// Distinct sorted source paths from the evidence list.
fn dt_sources(evidence : Array[@model.Evidence]) -> Array[@model.RepoPath] {
  let paths : Array[String] = []
  let mut i = 0
  while i < evidence.length() {
    let p = evidence[i].path().to_string()
    let mut seen = false
    for existing in paths {
      if existing == p {
        seen = true
        break
      }
    }
    if !seen {
      paths.push(p)
    }
    i = i + 1
  }
  paths.sort_by(fn(a, b) { a.compare(b) })
  let out : Array[@model.RepoPath] = []
  for p in paths {
    match @model.RepoPath::parse(p) {
      Ok(rp) => out.push(rp)
      Err(_) => ()
    }
  }
  out
}

///|
/// No-links resolver.
fn dt_resolver() -> @document.LinkResolver {
  match @document.LinkResolver::make(@document.SourceLinkMode::NoLinks) {
    Ok(r) => r
    Err(e) => abort("dt fixture: resolver: " + e.message())
  }
}

///|
/// Compile one DocKind's deterministic page from the rich fact set.
fn dt_compile(
  doc_kind : @document.DocKind,
  page_id : String,
  language : String,
) -> @facts.DeterministicPage {
  let items = dt_rich_items()
  let facts = @facts.build_page_facts(
    @facts.PageFactsInput::make(
      page_id,
      "packages/alpha",
      doc_kind,
      language,
      items,
      dt_rich_graph(),
    ),
  )
  match
    @facts.compile_deterministic_page(
      @facts.DeterministicInput::make(facts, language),
    ) {
    Ok(page) => page
    Err(reason) =>
      abort("compile failed for " + doc_kind.to_string() + ": " + reason)
  }
}

///|
/// Count blocks of the given predicate over a PageIr.
fn dt_count_headings(page : @document.PageIr) -> Array[String] {
  let out : Array[String] = []
  for block in page.blocks() {
    match block {
      @document.Block::Heading(h) => if h.level() == 2 { out.push(h.text()) }
      _ => ()
    }
  }
  out
}

///|
/// Assert the compiled page passes template-free render + every document gate
/// and the contract without advisory findings.
fn dt_assert_gate(
  doc_kind : @document.DocKind,
  page : @facts.DeterministicPage,
  page_id : String,
) -> Unit raise {
  let json = page.ir_json()
  let parsed = match @document.PageIr::parse_json(json) {
    Ok(p) => p
    Err(e) => abort("compiled JSON rejected by strict parser: " + e.message())
  }
  assert_true(parsed == page.ir(), msg="parse round-trip equals PageIr")
  // Required sections appear in exact order; no placeholder content anywhere.
  let headers = dt_count_headings(parsed)
  let required = doc_kind.required_sections()
  assert_true(headers.length() == required.length(), msg="exact H2 count")
  let mut hi = 0
  while hi < required.length() {
    assert_true(headers[hi] == required[hi], msg=headers[hi])
    hi = hi + 1
  }
  assert_true(!json.contains("待补充"), msg="no placeholder paragraphs")
  // No narrative claim blocks in deterministic output.
  for block in parsed.blocks() {
    match block {
      @document.Block::Claim(_) =>
        abort("deterministic page must not emit claim blocks")
      _ => ()
    }
  }
  // Diagram requirements.
  let mut diagrams = 0
  let mut arch_anchor_diagram = false
  let mut in_arch_anchor = false
  for block in parsed.blocks() {
    match block {
      @document.Block::Heading(h) =>
        in_arch_anchor = h.level() == 2 && h.text() == "架构概览"
      @document.Block::Mermaid(m) => {
        diagrams = diagrams + 1
        assert_true(
          m.evidence_ids().length() > 0,
          msg="diagram must carry evidence ids",
        )
        if in_arch_anchor {
          arch_anchor_diagram = true
        }
      }
      _ => ()
    }
  }
  assert_true(
    diagrams >= doc_kind.min_diagrams(),
    msg="diagram count for " + doc_kind.to_string(),
  )
  if doc_kind == @document.DocKind::Architecture {
    assert_true(arch_anchor_diagram, msg="architecture anchor diagram")
  }
  let items = dt_rich_items()
  let evidence = dt_evidence(items)
  let resolver = dt_resolver()
  let sources = dt_sources(evidence)
  let context = match
    @document.RenderContext::make(
      page_id + " title",
      page_id,
      10,
      "2026-01-01T00:00:00Z",
      "abc123",
      "deterministic",
      "zh",
      @document.Confidence::High,
      sources,
    ) {
    Ok(c) => c
    Err(e) => abort("render context: " + e.message())
  }
  let markdown = match
    context.render_page_with_citations(parsed, resolver, evidence) {
    Ok(m) => m
    Err(e) => abort("render failed: " + e.message())
  }
  let link_report = @document.validate_markdown_links(markdown, [])
  assert_true(link_report.is_ok(), msg=link_report.render())
  let mermaid_report = @document.validate_markdown_mermaid(markdown)
  assert_true(mermaid_report.is_ok(), msg=mermaid_report.render())
  let frontmatter_report = @document.validate_rendered_frontmatter(
    markdown, context,
  )
  assert_true(frontmatter_report.is_ok(), msg=frontmatter_report.render())
  let audit = @document.validate_rendered_citations(
    parsed, markdown, evidence, resolver,
  )
  assert_true(audit.is_ok(), msg=audit.render())
  let snapshot = dt_snapshot(sources.map(fn(p) { p.to_string() }))
  let refs = @document.validate_references_with_available_sources(
    parsed,
    snapshot,
    evidence,
    evidence.length(),
  )
  assert_true(refs.is_ok(), msg=refs.render())
  let contract = @document.validate_page_contract(
    parsed,
    doc_kind,
    markdown~,
    context~,
    evidence~,
    available_sources=evidence.length(),
  )
  assert_true(contract.is_ok(), msg=contract.render())
  assert_true(contract.warnings().length() == 0, msg=contract.render())
}

///|
test "deterministic compiler passes hard gates for every converged DocKind" {
  let cases : Array[(@document.DocKind, String)] = [
    (@document.DocKind::Module, "packages/alpha"),
    (@document.DocKind::Architecture, "architecture/architecture"),
    (@document.DocKind::Overview, "overview/overview"),
    (@document.DocKind::Flow, "flows/alpha"),
    (@document.DocKind::Config, "config/alpha"),
    (@document.DocKind::Ops, "ops/alpha"),
    (@document.DocKind::Index, "index/alpha"),
  ]
  let mut i = 0
  while i < cases.length() {
    let kind = cases[i].0
    let page_id = cases[i].1
    let page = dt_compile(kind, page_id, "zh")
    assert_true(
      page.warnings().length() == 0,
      msg="compiler warnings for " + kind.to_string(),
    )
    dt_assert_gate(kind, page, page_id)
    // Repeated compile is byte-identical.
    let again = dt_compile(kind, page_id, "zh")
    assert_true(
      page.ir_json() == again.ir_json(),
      msg="repeatable output for " + kind.to_string(),
    )
    i = i + 1
  }
}

///|
test "deterministic compiler emits lookup tables, commands, config and citations by kind" {
  // Module: file/symbol/signature tables and citations.
  let module_page = dt_compile(
    @document.DocKind::Module,
    "packages/alpha",
    "zh",
  )
  let module_json = module_page.ir_json()
  assert_true(
    module_json.contains(
      "\"headers\":[\"路径\",\"语言\",\"角色\",\"起始行\",\"结束行\"]",
    ),
    msg="file table",
  )
  assert_true(
    module_json.contains(
      "\"headers\":[\"名称\",\"类型\",\"容器\",\"起始行\",\"结束行\"]",
    ),
    msg="symbol table",
  )
  assert_true(
    module_json.contains("\"headers\":[\"名称\",\"签名\",\"起始行\"]"),
    msg="signature table",
  )
  assert_true(
    module_json.contains("pub fn alpha_fn_1"),
    msg="signature content",
  )
  assert_true(module_json.contains("demo/beta"), msg="import dependency")
  assert_true(
    module_json.contains("\"type\":\"citation\""),
    msg="citation block",
  )
  // Config: config/default/security tables.
  let config_page = dt_compile(@document.DocKind::Config, "config/alpha", "zh")
  let config_json = config_page.ir_json()
  assert_true(config_json.contains("default_mode"), msg="config key")
  assert_true(config_json.contains("42"), msg="config value")
  assert_true(config_json.contains("secret_redact"), msg="security config key")
  // Ops: build/run command extraction.
  let ops_page = dt_compile(@document.DocKind::Ops, "ops/alpha", "zh")
  let ops_json = ops_page.ir_json()
  assert_true(ops_json.contains("moon build"), msg="build command")
  assert_true(ops_json.contains("moon run src/main"), msg="run command")
  // Flow: ordered steps list with grounded file/entry facts.
  let flow_page = dt_compile(@document.DocKind::Flow, "flows/alpha", "zh")
  assert_true(
    flow_page.ir_json().contains("packages/alpha/src/a1.mbt"),
    msg="flow file step",
  )
  assert_true(
    flow_page.ir_json().contains("\"ordered\":true"),
    msg="ordered steps",
  )
  // Index: file table + citation.
  let index_page = dt_compile(@document.DocKind::Index, "index/alpha", "zh")
  assert_true(
    index_page
    .ir_json()
    .contains(
      "\"headers\":[\"路径\",\"语言\",\"角色\",\"起始行\",\"结束行\"]",
    ),
    msg="index file table",
  )
  assert_true(
    index_page.ir_json().contains("\"type\":\"citation\""),
    msg="index citation",
  )
}

///|
test "deterministic compiler localizes section titles for English output" {
  let page = dt_compile(@document.DocKind::Module, "packages/alpha", "en")
  let headers = dt_count_headings(page.ir())
  assert_true(headers.length() == 6, msg="module sections")
  assert_true(headers[0] == "Responsibilities", msg=headers[0])
  assert_true(headers[1] == "Files and Symbols", msg=headers[1])
  assert_true(
    page
    .ir_json()
    .contains(
      "\"headers\":[\"Path\",\"Language\",\"Role\",\"Start Line\",\"End Line\"]",
    ),
    msg="english file table headers",
  )
}

///|
test "deterministic compiler reports honest absence without placeholder padding" {
  let graph = ft_graph([], [])
  let facts = @facts.build_page_facts(
    @facts.PageFactsInput::make(
      "packages/empty",
      "packages/empty",
      @document.DocKind::Module,
      "zh",
      [],
      graph,
    ),
  )
  assert_true(facts.evidence_coords.length() == 0, msg="no evidence")
  let page = match
    @facts.compile_deterministic_page(
      @facts.DeterministicInput::make(facts, "zh"),
    ) {
    Ok(p) => p
    Err(reason) => abort("compile failed: " + reason)
  }
  let json = page.ir_json()
  assert_true(
    json.contains("未在页面证据中检测到文件级事实"),
    msg="honest absence paragraph",
  )
  assert_true(
    json.contains("未在页面证据中检测到可用证据"),
    msg="honest absence evidence paragraph",
  )
  assert_true(!json.contains("待补充"), msg="never placeholder padding")
  let parsed = match @document.PageIr::parse_json(json) {
    Ok(p) => p
    Err(e) => abort("empty page parse: " + e.message())
  }
  let contract = @document.validate_page_contract(
    parsed,
    @document.DocKind::Module,
    available_sources=0,
  )
  assert_true(
    !contract.is_ok(),
    msg="insufficient evidence stays advisory-grade incomplete",
  )
  let mut has_too_short = false
  for issue in contract.errors() {
    if issue.code() == @document.ValidationCode::ContractTooShort {
      has_too_short = true
    }
  }
  assert_true(has_too_short, msg=contract.render())
  let mut has_placeholder_warning = false
  for issue in contract.warnings() {
    if issue.code() == @document.ValidationCode::ContractPlaceholderSections {
      has_placeholder_warning = true
    }
  }
  assert_true(!has_placeholder_warning, msg="no placeholder shell")
}
