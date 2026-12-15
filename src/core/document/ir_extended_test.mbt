// Blackbox L0 tests for the extended PageIr blocks (L2-2) and the
// resolver-generated citation renderer (L2-3).

///|
/// Parse a page JSON fixture, aborting on an unreachable fixture failure.
fn ext_page(json : String) -> @document.PageIr {
  match @document.PageIr::parse_json(json) {
    Ok(page) => page
    Err(e) =>
      abort("test fixture: legal extended page rejected: " + e.message())
  }
}

///|
/// Wrap one block JSON in a minimal page.
fn ext_page_with(block : String) -> String {
  "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
  block +
  "]}"
}

///|
/// Parse a single-block page that must fail and return the diagnostic.
fn ext_block_error(block : String) -> @document.DocumentError {
  expect_parse_error(ext_page_with(block))
}

///|
/// Build a validated evidence item for citation rendering tests.
fn ext_evidence(
  id : String,
  path : String,
  start_line : Int32,
  end_line : Int32,
) -> @model.Evidence {
  let repo_path = match @model.RepoPath::parse(path) {
    Ok(p) => p
    Err(e) => abort("test fixture: invalid path: " + e.message())
  }
  match
    @model.Evidence::make(
      id,
      repo_path,
      start_line,
      end_line,
      "hash-" + id,
      "ex",
    ) {
    Ok(ev) => ev
    Err(e) => abort("test fixture: invalid evidence: " + e.message())
  }
}

///|
/// A resolver with the default relative prefix (`../`).
fn ext_relative_resolver() -> @document.LinkResolver {
  match @document.LinkResolver::make(@document.SourceLinkMode::Relative) {
    Ok(r) => r
    Err(e) => abort("test fixture: relative resolver: " + e.message())
  }
}

///|
/// Build the extended-blocks fixture document.
fn ext_blocks_json() -> String {
  "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
  "{\"type\":\"heading\",\"level\":2,\"text\":\"概述\"}," +
  "{\"type\":\"toc\"}," +
  "{\"type\":\"mermaid\",\"source\":\"flowchart TD\\n  A --> B\",\"evidence_ids\":[\"ev_1\"]}," +
  "{\"type\":\"table\",\"headers\":[\"组件\",\"职责\"],\"rows\":[[\"渲染器\",\"输出 Markdown\"],[\"解析器\",\"\"]],\"evidence_ids\":[\"ev_1\",\"ev_2\"]}," +
  "{\"type\":\"code\",\"language\":\"moonbit\",\"text\":\"fn f() -> Int {\\n  1\\n}\\n\",\"evidence_ids\":[\"ev_2\"]}," +
  "{\"type\":\"list\",\"ordered\":true,\"items\":[\"一\",\"二\"],\"evidence_ids\":[\"ev_1\"]}," +
  "{\"type\":\"list\",\"ordered\":false,\"items\":[\"甲\"],\"evidence_ids\":[]}," +
  "{\"type\":\"callout\",\"kind\":\"warning\",\"text\":\"注意风险\",\"evidence_ids\":[\"ev_2\"]}," +
  "{\"type\":\"citation\",\"evidence_ids\":[\"ev_1\",\"ev_2\"]}," +
  "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"事实\",\"evidence_ids\":[\"ev_1\"]}]}"
}

///|
test "parse accepts every extended block and preserves evidence ids" {
  let page = ext_page(ext_blocks_json())
  assert_true(page.blocks().length() == 10, msg="ten blocks")
  match page.blocks()[0] {
    @document.Block::Heading(h) => {
      assert_true(h.level() == 2, msg="heading level")
      assert_true(h.text() == "概述", msg="heading text")
    }
    _ => abort("blocks[0] must be heading")
  }
  match page.blocks()[1] {
    @document.Block::Toc => ()
    _ => abort("blocks[1] must be toc")
  }
  match page.blocks()[2] {
    @document.Block::Mermaid(m) => {
      assert_true(
        m.diagram().kind() == @document.MermaidKind::Flowchart,
        msg="mermaid kind",
      )
      assert_true(m.evidence_ids().length() == 1, msg="mermaid evidence")
      assert_true(m.evidence_ids()[0] == "ev_1", msg="mermaid id")
    }
    _ => abort("blocks[2] must be mermaid")
  }
  match page.blocks()[3] {
    @document.Block::Table(t) => {
      assert_true(t.headers().length() == 2, msg="two headers")
      assert_true(t.headers()[0] == "组件", msg="first header")
      assert_true(t.rows().length() == 2, msg="two rows")
      assert_true(t.rows()[1][1] == "", msg="empty cell allowed")
      assert_true(t.evidence_ids().length() == 2, msg="table evidence")
    }
    _ => abort("blocks[3] must be table")
  }
  match page.blocks()[4] {
    @document.Block::Code(c) => {
      assert_true(c.language() == "moonbit", msg="code language")
      assert_true(c.text().contains("fn f() -> Int {"), msg="code text")
      assert_true(c.text().contains("\n"), msg="code text keeps newlines")
    }
    _ => abort("blocks[4] must be code")
  }
  match page.blocks()[5] {
    @document.Block::List(l) => {
      assert_true(l.ordered(), msg="ordered list")
      assert_true(l.items().length() == 2, msg="two items")
      assert_true(l.items()[1] == "二", msg="second item")
    }
    _ => abort("blocks[5] must be list")
  }
  match page.blocks()[6] {
    @document.Block::List(l) => assert_true(!l.ordered(), msg="unordered list")
    _ => abort("blocks[6] must be list")
  }
  match page.blocks()[7] {
    @document.Block::Callout(c) => {
      assert_true(
        c.kind() == @document.CalloutKind::Warning,
        msg="callout kind",
      )
      assert_true(c.text() == "注意风险", msg="callout text")
    }
    _ => abort("blocks[7] must be callout")
  }
  match page.blocks()[8] {
    @document.Block::Citation(c) =>
      assert_true(c.evidence_ids().length() == 2, msg="citation ids")
    _ => abort("blocks[8] must be citation")
  }
  assert_true(page.blocks()[9].evidence_ids().length() == 1, msg="claim ids")
  assert_true(
    page.blocks()[1].evidence_ids().length() == 0,
    msg="toc has no ids",
  )
  let cited = page.cited_evidence_ids()
  assert_true(cited.length() == 9, msg="all evidence-carrying blocks counted")
  assert_true(cited[0] == "ev_1", msg="first cited id")
  assert_true(cited[2] == "ev_2", msg="third cited id")
  assert_true(cited[8] == "ev_1", msg="last cited id")
}

///|
test "parse rejects unknown fields on every extended block" {
  let blocks : Array[String] = [
    "{\"type\":\"toc\",\"extra\":1}", "{\"type\":\"mermaid\",\"source\":\"flowchart TD\\n  A --> B\",\"evidence_ids\":[],\"extra\":1}",
    "{\"type\":\"table\",\"headers\":[\"A\"],\"rows\":[],\"evidence_ids\":[],\"extra\":1}",
    "{\"type\":\"code\",\"language\":\"moonbit\",\"text\":\"x\",\"evidence_ids\":[],\"extra\":1}",
    "{\"type\":\"list\",\"ordered\":true,\"items\":[\"a\"],\"evidence_ids\":[],\"extra\":1}",
    "{\"type\":\"callout\",\"kind\":\"note\",\"text\":\"x\",\"evidence_ids\":[],\"extra\":1}",
    "{\"type\":\"citation\",\"evidence_ids\":[\"ev_1\"],\"extra\":1}",
  ]
  for block in blocks {
    let error = ext_block_error(block)
    assert_true(error.message().contains("unknown field"), msg=error.message())
  }
}

///|
test "parse rejects missing required fields on extended blocks" {
  let cases : Array[(String, String)] = [
    (
      "{\"type\":\"mermaid\",\"evidence_ids\":[]}", "missing required field: blocks[0].source",
    ),
    (
      "{\"type\":\"mermaid\",\"source\":\"flowchart TD\\n  A --> B\"}", "missing required field: blocks[0].evidence_ids",
    ),
    (
      "{\"type\":\"table\",\"headers\":[\"A\"],\"evidence_ids\":[]}", "missing required field: blocks[0].rows",
    ),
    (
      "{\"type\":\"table\",\"headers\":[\"A\"],\"rows\":[]}", "missing required field: blocks[0].evidence_ids",
    ),
    (
      "{\"type\":\"code\",\"language\":\"moonbit\",\"evidence_ids\":[]}", "missing required field: blocks[0].text",
    ),
    (
      "{\"type\":\"code\",\"text\":\"x\",\"evidence_ids\":[]}", "missing required field: blocks[0].language",
    ),
    (
      "{\"type\":\"list\",\"ordered\":true,\"evidence_ids\":[]}", "missing required field: blocks[0].items",
    ),
    (
      "{\"type\":\"list\",\"items\":[\"a\"],\"evidence_ids\":[]}", "missing required field: blocks[0].ordered",
    ),
    (
      "{\"type\":\"callout\",\"kind\":\"note\",\"evidence_ids\":[]}", "missing required field: blocks[0].text",
    ),
    (
      "{\"type\":\"callout\",\"text\":\"x\",\"evidence_ids\":[]}", "missing required field: blocks[0].kind",
    ),
    (
      "{\"type\":\"citation\"}", "missing required field: blocks[0].evidence_ids",
    ),
  ]
  for case in cases {
    let error = ext_block_error(case.0)
    assert_true(error.message().contains(case.1), msg=error.message())
  }
}

///|
test "parse rejects malformed table, callout, list and citation shapes" {
  let empty_headers = ext_block_error(
    "{\"type\":\"table\",\"headers\":[],\"rows\":[],\"evidence_ids\":[]}",
  )
  assert_true(
    empty_headers.message().contains("non-empty header"),
    msg=empty_headers.message(),
  )
  let ragged = ext_block_error(
    "{\"type\":\"table\",\"headers\":[\"A\",\"B\"],\"rows\":[[\"1\",\"2\"],[\"only\"]],\"evidence_ids\":[]}",
  )
  assert_true(
    ragged.message().contains("rectangular rows") &&
    ragged.message().contains("rows[1]"),
    msg=ragged.message(),
  )
  let bad_callout = ext_block_error(
    "{\"type\":\"callout\",\"kind\":\"danger\",\"text\":\"x\",\"evidence_ids\":[]}",
  )
  assert_true(
    bad_callout.message().contains("callout kind"),
    msg=bad_callout.message(),
  )
  let bad_ordered = ext_block_error(
    "{\"type\":\"list\",\"ordered\":\"yes\",\"items\":[\"a\"],\"evidence_ids\":[]}",
  )
  assert_true(
    bad_ordered.message().contains("must be a boolean"),
    msg=bad_ordered.message(),
  )
  let empty_items = ext_block_error(
    "{\"type\":\"list\",\"ordered\":false,\"items\":[],\"evidence_ids\":[]}",
  )
  assert_true(
    empty_items.message().contains("must not be empty"),
    msg=empty_items.message(),
  )
  let empty_citation = ext_block_error(
    "{\"type\":\"citation\",\"evidence_ids\":[]}",
  )
  assert_true(
    empty_citation.message().contains("at least one id"),
    msg=empty_citation.message(),
  )
  let newline_cell = ext_block_error(
    "{\"type\":\"table\",\"headers\":[\"A\"],\"rows\":[[\"a\\nb\"]],\"evidence_ids\":[]}",
  )
  assert_true(
    newline_cell.message().contains("single printable line"),
    msg=newline_cell.message(),
  )
}

///|
test "parse rejects unsafe mermaid and malformed code blocks" {
  let click = ext_block_error(
    "{\"type\":\"mermaid\",\"source\":\"flowchart TD\\n  A --> B\\n  click A callback\",\"evidence_ids\":[]}",
  )
  assert_true(click.message().contains("click"), msg=click.message())
  let unsupported = ext_block_error(
    "{\"type\":\"mermaid\",\"source\":\"pie title X\",\"evidence_ids\":[]}",
  )
  assert_true(
    unsupported.message().contains("not supported"),
    msg=unsupported.message(),
  )
  let bad_language = ext_block_error(
    "{\"type\":\"code\",\"language\":\"moon bit\",\"text\":\"x\",\"evidence_ids\":[]}",
  )
  assert_true(
    bad_language.message().contains("single printable line"),
    msg=bad_language.message(),
  )
  let empty_code = ext_block_error(
    "{\"type\":\"code\",\"language\":\"moonbit\",\"text\":\"\",\"evidence_ids\":[]}",
  )
  assert_true(
    empty_code.message().contains("must not be empty"),
    msg=empty_code.message(),
  )
  let control_code = ext_block_error(
    "{\"type\":\"code\",\"language\":\"moonbit\",\"text\":\"a\\u0001b\",\"evidence_ids\":[]}",
  )
  assert_true(
    control_code.message().contains("single printable line"),
    msg=control_code.message(),
  )
}

///|
test "render body emits extended blocks deterministically" {
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"heading\",\"level\":1,\"text\":\"标题\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"子节\"}," +
    "{\"type\":\"heading\",\"level\":3,\"text\":\"细节\"}," +
    "{\"type\":\"toc\"}," +
    "{\"type\":\"mermaid\",\"source\":\"flowchart TD\\n  A --> B\",\"evidence_ids\":[]}," +
    "{\"type\":\"table\",\"headers\":[\"名称\",\"|\"],\"rows\":[[\"a`b\",\"\"]],\"evidence_ids\":[]}," +
    "{\"type\":\"code\",\"language\":\"moonbit\",\"text\":\"```\\ncode\\n\",\"evidence_ids\":[]}," +
    "{\"type\":\"list\",\"ordered\":true,\"items\":[\"甲\",\"乙\"],\"evidence_ids\":[]}," +
    "{\"type\":\"list\",\"ordered\":false,\"items\":[\"丙\"],\"evidence_ids\":[]}," +
    "{\"type\":\"callout\",\"kind\":\"note\",\"text\":\"说明\",\"evidence_ids\":[]}," +
    "{\"type\":\"callout\",\"kind\":\"inference\",\"text\":\"推断\",\"evidence_ids\":[]}," +
    "{\"type\":\"citation\",\"evidence_ids\":[\"ev_1\",\"ev_2\"]}]}"
  let page = ext_page(json)
  let body = page.render_body()
  assert_true(body.contains("```mermaid\nflowchart TD\nA --> B\n```"), msg=body)
  assert_true(
    body.contains("**目录**\n\n- 标题\n  - 子节\n    - 细节"),
    msg=body,
  )
  assert_true(
    body.contains("| 名称 | \\| |\n| --- | --- |\n| a\\`b |  |"),
    msg=body,
  )
  assert_true(body.contains("````moonbit\n```\ncode\n````"), msg=body)
  assert_true(body.contains("1. 甲\n2. 乙"), msg=body)
  assert_true(body.contains("- 丙"), msg=body)
  assert_true(body.contains("> 注意：说明"), msg=body)
  assert_true(body.contains("> 推断：推断"), msg=body)
  assert_true(body.contains("**来源**：ev_1、ev_2"), msg=body)
  assert_true(page.render_body() == body, msg="byte-stable render")
}

///|
test "render toc handles pages without headings" {
  let page = ext_page(ext_page_with("{\"type\":\"toc\"}"))
  assert_true(
    page.render_body() == "**目录**\n\n_（本页暂无标题）_\n",
    msg=page.render_body(),
  )
}

///|
test "render citations resolves header, section, inline and figure sources" {
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"toc\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"架构\"}," +
    "{\"type\":\"mermaid\",\"source\":\"flowchart TD\\n  A --> B\",\"evidence_ids\":[\"ev_1\"]}," +
    "{\"type\":\"table\",\"headers\":[\"组件\"],\"rows\":[[\"A\"]],\"evidence_ids\":[\"ev_1\",\"ev_2\"]}," +
    "{\"type\":\"callout\",\"kind\":\"warning\",\"text\":\"风险\",\"evidence_ids\":[\"ev_2\"]}," +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"事实。\",\"evidence_ids\":[\"ev_1\",\"ev_2\"]}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"实现\"}," +
    "{\"type\":\"code\",\"language\":\"moonbit\",\"text\":\"fn f() -> Int { 1 }\",\"evidence_ids\":[\"ev_2\"]}," +
    "{\"type\":\"citation\",\"evidence_ids\":[\"ev_2\",\"ev_1\"]}]}"
  let page = ext_page(json)
  let resolver = ext_relative_resolver()
  let pool = [
    ext_evidence("ev_1", "src/a.mbt", 1, 2),
    ext_evidence("ev_2", "src/b.mbt", 3, 4),
  ]
  let body = match page.render_body_with_citations(resolver, pool) {
    Ok(b) => b
    Err(e) => abort("render with citations failed: " + e.message())
  }
  assert_true(
    body.contains(
      "> **本文引用的文件**：[src/a.mbt:L1-L2](../src/a.mbt#L1-L2)、[src/b.mbt:L3-L4](../src/b.mbt#L3-L4)",
    ),
    msg=body,
  )
  assert_true(body.contains("**图表来源**："), msg=body)
  assert_true(body.contains("[src/a.mbt:L1-L2](../src/a.mbt#L1-L2)"), msg=body)
  assert_true(body.contains("**表格来源**："), msg=body)
  assert_true(
    body.contains("> 警告：风险[src/b.mbt:L3-L4](../src/b.mbt#L3-L4)"),
    msg=body,
  )
  assert_true(
    body.contains(
      "事实。[src/a.mbt:L1-L2](../src/a.mbt#L1-L2) [src/b.mbt:L3-L4](../src/b.mbt#L3-L4)",
    ),
    msg=body,
  )
  assert_true(body.contains("**本节来源**："), msg=body)
  // Two H2 sections -> one flush before "实现" and one at the page end.
  let sections = body.split("**本节来源**：").collect().length() - 1
  assert_true(
    sections == 2,
    msg="expected two section source lines: " + sections.to_string(),
  )
  assert_true(
    body.contains(
      "**来源**：[src/b.mbt:L3-L4](../src/b.mbt#L3-L4)、[src/a.mbt:L1-L2](../src/a.mbt#L1-L2)",
    ),
    msg=body,
  )
  // Relative hrefs are the only Markdown link targets generated.
  assert_true(!body.contains("](http"), msg=body)
}

///|
test "render citations honours none and remote source-link modes" {
  let json = ext_blocks_json()
  let page = ext_page(json)
  let pool = [
    ext_evidence("ev_1", "src/a.mbt", 1, 2),
    ext_evidence("ev_2", "src/b.mbt", 3, 4),
  ]
  let none = match
    @document.LinkResolver::make(@document.SourceLinkMode::NoLinks) {
    Ok(r) => r
    Err(e) => abort("none resolver: " + e.message())
  }
  let bare = match page.render_body_with_citations(none, pool) {
    Ok(b) => b
    Err(e) => abort("none render failed: " + e.message())
  }
  assert_true(!bare.contains("]("), msg="none mode emits no Markdown links")
  assert_true(bare.contains("src/a.mbt:L1-L2"), msg=bare)
  assert_true(
    bare.contains("**来源**：src/a.mbt:L1-L2、src/b.mbt:L3-L4"),
    msg=bare,
  )
  let remote = match
    @document.LinkResolver::make(
      @document.SourceLinkMode::Remote,
      commit="abc123",
      remote_base="https://github.com/example/repo",
    ) {
    Ok(r) => r
    Err(e) => abort("remote resolver: " + e.message())
  }
  let linked = match page.render_body_with_citations(remote, pool) {
    Ok(b) => b
    Err(e) => abort("remote render failed: " + e.message())
  }
  assert_true(
    linked.contains(
      "[src/a.mbt:L1-L2](https://github.com/example/repo/abc123/src/a.mbt#L1-L2)",
    ),
    msg=linked,
  )
  assert_true(!linked.contains("](../"), msg=linked)
}

///|
test "render citations rejects an evidence id missing from the pool" {
  let page = ext_page(
    ext_page_with(
      "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"x\",\"evidence_ids\":[\"ev_missing\"]}",
    ),
  )
  let resolver = ext_relative_resolver()
  match page.render_body_with_citations(resolver, []) {
    Ok(_) => abort("unknown evidence id must fail rendering")
    Err(e) =>
      assert_true(
        e.message().contains("not in the supplied evidence pool"),
        msg=e.message(),
      )
  }
}

///|
test "render page with citations keeps system frontmatter and adds links" {
  let page = ext_page(ext_blocks_json())
  let resolver = ext_relative_resolver()
  let pool = [
    ext_evidence("ev_1", "src/a.mbt", 1, 2),
    ext_evidence("ev_2", "src/b.mbt", 3, 4),
  ]
  let context = fixture_context(
    "扩展页",
    "modules/p",
    @document.Confidence::High,
    [fixture_path("src/a.mbt"), fixture_path("src/b.mbt")],
  )
  let markdown = match
    context.render_page_with_citations(page, resolver, pool) {
    Ok(m) => m
    Err(e) => abort("render page failed: " + e.message())
  }
  assert_true(markdown.has_prefix("---\n"), msg=markdown)
  assert_true(markdown.contains("> **本文引用的文件**："), msg=markdown)
  assert_true(markdown.contains("](../src/a.mbt#L1-L2)"), msg=markdown)
  assert_true(markdown.contains("](../src/b.mbt#L3-L4)"), msg=markdown)
}
