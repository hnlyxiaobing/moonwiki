// Blackbox L0 tests for the citation-hardened renderer and the rendered
// citation audit (ADR-010 §C/§D).

///|
/// Build a validated evidence item for citation audit tests.
fn rc_evidence(
  id : String,
  path : String,
  start_line : Int32,
  end_line : Int32,
) -> @model.Evidence {
  match
    @model.Evidence::make(
      id,
      fixture_path(path),
      start_line,
      end_line,
      "hash-" + id,
      "ex-" + id,
    ) {
    Ok(evidence) => evidence
    Err(e) => abort("test fixture: invalid evidence: " + e.message())
  }
}

///|
/// Default relative resolver (../ prefix).
fn rc_relative() -> @document.LinkResolver {
  match @document.LinkResolver::make(@document.SourceLinkMode::Relative) {
    Ok(resolver) => resolver
    Err(e) => abort("test fixture: relative resolver: " + e.message())
  }
}

///|
/// Remote resolver bound to a fixed commit and base.
fn rc_remote() -> @document.LinkResolver {
  match
    @document.LinkResolver::make(
      @document.SourceLinkMode::Remote,
      commit="abc123",
      remote_base="https://github.com/example/repo",
    ) {
    Ok(resolver) => resolver
    Err(e) => abort("test fixture: remote resolver: " + e.message())
  }
}

///|
/// No-links resolver (none mode).
fn rc_none() -> @document.LinkResolver {
  match @document.LinkResolver::make(@document.SourceLinkMode::NoLinks) {
    Ok(resolver) => resolver
    Err(e) => abort("test fixture: none resolver: " + e.message())
  }
}

///|
/// The standard two-evidence pool.
fn rc_pool() -> Array[@model.Evidence] {
  [
    rc_evidence("ev_1", "src/a.mbt", 1, 2),
    rc_evidence("ev_2", "src/b.mbt", 3, 4),
  ]
}

///|
/// The standard pool plus one evidence the IR never cites.
fn rc_pool_with_extra() -> Array[@model.Evidence] {
  [
    rc_evidence("ev_1", "src/a.mbt", 1, 2),
    rc_evidence("ev_2", "src/b.mbt", 3, 4),
    rc_evidence("ev_3", "src/c.mbt", 5, 6),
  ]
}

///|
/// Parse a page from a blocks-array JSON fragment.
fn rc_page(blocks : String) -> @document.PageIr {
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
    blocks +
    "]}"
  match @document.PageIr::parse_json(json) {
    Ok(page) => page
    Err(e) => abort("test fixture: legal page rejected: " + e.message())
  }
}

///|
/// Render a body with citations, aborting on an unreachable fixture failure.
fn rc_render_body(
  page : @document.PageIr,
  resolver : @document.LinkResolver,
  pool : Array[@model.Evidence],
) -> String {
  match page.render_body_with_citations(resolver, pool) {
    Ok(body) => body
    Err(e) => abort("test fixture: cited render failed: " + e.message())
  }
}

///|
/// Render a complete page (frontmatter plus cited body).
fn rc_render_page(
  page : @document.PageIr,
  resolver : @document.LinkResolver,
  pool : Array[@model.Evidence],
) -> String {
  let context = fixture_context(
    "示例页",
    "modules/p",
    @document.Confidence::High,
    [fixture_path("src/a.mbt"), fixture_path("src/b.mbt")],
  )
  match context.render_page_with_citations(page, resolver, pool) {
    Ok(markdown) => markdown
    Err(e) => abort("test fixture: cited page render failed: " + e.message())
  }
}

///|
/// Run the frozen rendered-citation audit.
fn rc_audit(
  page : @document.PageIr,
  markdown : String,
  pool : Array[@model.Evidence],
  resolver : @document.LinkResolver,
) -> @document.ValidationReport {
  @document.validate_rendered_citations(page, markdown, pool, resolver)
}

///|
/// Count blocking errors with the given validation code.
fn rc_count(
  report : @document.ValidationReport,
  code : @document.ValidationCode,
) -> Int32 {
  let mut count = 0
  for issue in report.errors() {
    if issue.code() == code {
      count = count + 1
    }
  }
  count
}

///|
/// Assert a report is completely clean (no errors, warnings or exemption).
fn rc_expect_ok(
  report : @document.ValidationReport,
  label : String,
) -> Unit raise {
  assert_true(report.is_ok(), msg=label + ": " + report.render())
  assert_true(
    report.warnings().length() == 0,
    msg=label + " has warnings: " + report.render(),
  )
  assert_true(
    report.source_exemption() is None,
    msg=label + " has an exemption",
  )
}

///|
/// Canonical relative citation string for ev_1.
fn rc_relative_a() -> String {
  "[src/a.mbt:L1-L2](../src/a.mbt#L1-L2)"
}

///|
/// Canonical relative citation string for ev_2.
fn rc_relative_b() -> String {
  "[src/b.mbt:L3-L4](../src/b.mbt#L3-L4)"
}

///|
/// Page with a heading, a cited fact claim, an empty inference, a callout, a
/// mermaid diagram, a table, a code block, two lists, a citation block, a
/// paragraph, a second section and a trailing cited claim.
fn rc_all_blocks() -> String {
  "{\"type\":\"heading\",\"level\":1,\"text\":\"示例页\"}," +
  "{\"type\":\"toc\"}," +
  "{\"type\":\"heading\",\"level\":2,\"text\":\"核心\"}," +
  "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"事实\",\"evidence_ids\":[\"ev_1\"]}," +
  "{\"type\":\"claim\",\"kind\":\"inference\",\"text\":\"推断\",\"evidence_ids\":[]}," +
  "{\"type\":\"callout\",\"kind\":\"note\",\"text\":\"注意\",\"evidence_ids\":[\"ev_2\"]}," +
  "{\"type\":\"mermaid\",\"source\":\"flowchart TD\",\"evidence_ids\":[\"ev_1\"]}," +
  "{\"type\":\"table\",\"headers\":[\"组件\",\"职责\"],\"rows\":[[\"渲染器\",\"输出\"]],\"evidence_ids\":[\"ev_1\",\"ev_2\"]}," +
  "{\"type\":\"code\",\"language\":\"moonbit\",\"text\":\"fn f() -> Int { 1 }\",\"evidence_ids\":[\"ev_2\"]}," +
  "{\"type\":\"list\",\"ordered\":true,\"items\":[\"甲\",\"乙\"],\"evidence_ids\":[\"ev_1\"]}," +
  "{\"type\":\"list\",\"ordered\":false,\"items\":[\"丙\"],\"evidence_ids\":[]}," +
  "{\"type\":\"citation\",\"evidence_ids\":[\"ev_2\",\"ev_1\"]}," +
  "{\"type\":\"paragraph\",\"text\":\"段落\"}," +
  "{\"type\":\"heading\",\"level\":2,\"text\":\"收尾\"}," +
  "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"收尾事实\",\"evidence_ids\":[\"ev_2\"]}"
}

///|
/// Page with one heading and one cited claim.
fn rc_claim_blocks() -> String {
  "{\"type\":\"heading\",\"level\":2,\"text\":\"职责\"}," +
  "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"事实\",\"evidence_ids\":[\"ev_1\"]}"
}

///|
test "cited renderer emits visible sources for every evidence-bearing block type" {
  let page = rc_page(rc_all_blocks())
  let pool = rc_pool()
  let resolver = rc_relative()
  let body = rc_render_body(page, resolver, pool)
  let a = rc_relative_a()
  let b = rc_relative_b()
  assert_true(
    body.contains("> **本文引用的文件**：" + a + "、" + b),
    msg="page header must list cited files de-duplicated by path: " + body,
  )
  assert_true(
    body.contains("事实" + a),
    msg="fact claim inline citation: " + body,
  )
  assert_true(
    body.contains("> 推断：推断\n\n"),
    msg="evidence-free inference keeps its plain marker: " + body,
  )
  assert_true(
    body.contains("> 注意：注意" + b),
    msg="callout inline citation: " + body,
  )
  assert_true(
    body.contains("**图表来源**：" + a),
    msg="mermaid source line: " + body,
  )
  assert_true(
    body.contains("**表格来源**：" + a + "、" + b),
    msg="table source line: " + body,
  )
  assert_true(
    body.contains("**代码来源**：" + b),
    msg="code source line (ADR-010 §C): " + body,
  )
  assert_true(
    body.contains("**列表来源**：" + a),
    msg="list source line (ADR-010 §C): " + body,
  )
  assert_true(
    body.contains("**来源**：" + b + "、" + a),
    msg="standalone citation block source line: " + body,
  )
  let sections = body.split("**本节来源**：").collect().length() - 1
  assert_true(
    sections == 2,
    msg="two H2 sections flush two section-end lines: " + body,
  )
  assert_true(
    body.contains("**本节来源**：" + a + "、" + b),
    msg="section source line lists section ids in first-use order: " + body,
  )
  assert_true(!body.contains("ev_1"), msg="no raw evidence id ev_1: " + body)
  assert_true(!body.contains("ev_2"), msg="no raw evidence id ev_2: " + body)
  rc_expect_ok(rc_audit(page, body, pool, resolver), "cited body audit")
  let page_markdown = rc_render_page(page, resolver, pool)
  assert_true(page_markdown.has_prefix("---\n"), msg=page_markdown)
  assert_true(
    page_markdown.contains("> **本文引用的文件**："),
    msg="full page carries the cited-files header: " + page_markdown,
  )
  rc_expect_ok(
    rc_audit(page, page_markdown, pool, resolver),
    "cited page audit",
  )
}

///|
test "cited renderer keeps none mode as plain text with visible code and list sources" {
  let page = rc_page(rc_all_blocks())
  let pool = rc_pool()
  let resolver = rc_none()
  let body = rc_render_body(page, resolver, pool)
  assert_true(
    !body.contains("]("),
    msg="none mode emits no Markdown links: " + body,
  )
  assert_true(body.contains("事实src/a.mbt:L1-L2"), msg=body)
  assert_true(body.contains("> 注意：注意src/b.mbt:L3-L4"), msg=body)
  assert_true(body.contains("**图表来源**：src/a.mbt:L1-L2"), msg=body)
  assert_true(
    body.contains("**表格来源**：src/a.mbt:L1-L2、src/b.mbt:L3-L4"),
    msg=body,
  )
  assert_true(body.contains("**代码来源**：src/b.mbt:L3-L4"), msg=body)
  assert_true(body.contains("**列表来源**：src/a.mbt:L1-L2"), msg=body)
  assert_true(
    body.contains("**来源**：src/b.mbt:L3-L4、src/a.mbt:L1-L2"),
    msg=body,
  )
  assert_true(
    body.contains("**本节来源**：src/a.mbt:L1-L2、src/b.mbt:L3-L4"),
    msg=body,
  )
  assert_true(!body.contains("ev_1"), msg=body)
  assert_true(!body.contains("ev_2"), msg=body)
  rc_expect_ok(rc_audit(page, body, pool, resolver), "none body audit")
  let page_markdown = rc_render_page(page, resolver, pool)
  rc_expect_ok(rc_audit(page, page_markdown, pool, resolver), "none page audit")
}

///|
test "cited renderer binds remote hrefs to commit and passes the audit" {
  let page = rc_page(rc_all_blocks())
  let pool = rc_pool()
  let resolver = rc_remote()
  let body = rc_render_body(page, resolver, pool)
  assert_true(
    body.contains(
      "[src/a.mbt:L1-L2](https://github.com/example/repo/abc123/src/a.mbt#L1-L2)",
    ),
    msg=body,
  )
  assert_true(
    body.contains(
      "**代码来源**：[src/b.mbt:L3-L4](https://github.com/example/repo/abc123/src/b.mbt#L3-L4)",
    ),
    msg=body,
  )
  assert_true(!body.contains("](../"), msg=body)
  rc_expect_ok(rc_audit(page, body, pool, resolver), "remote body audit")
  let page_markdown = rc_render_page(page, resolver, pool)
  rc_expect_ok(
    rc_audit(page, page_markdown, pool, resolver),
    "remote page audit",
  )
}

///|
test "audit accepts production-style evidence ids of the form path#Lstart-Lend" {
  let pool = [
    rc_evidence("src/a.mbt#L1-L2", "src/a.mbt", 1, 2),
    rc_evidence("src/b.mbt#L3-L4", "src/b.mbt", 3, 4),
  ]
  let page = rc_page(
    "{\"type\":\"heading\",\"level\":2,\"text\":\"职责\"}," +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"事实\",\"evidence_ids\":[\"src/a.mbt#L1-L2\"]}," +
    "{\"type\":\"citation\",\"evidence_ids\":[\"src/b.mbt#L3-L4\",\"src/a.mbt#L1-L2\"]}",
  )
  let relative = rc_relative()
  let body = rc_render_body(page, relative, pool)
  assert_true(
    body.contains("事实[src/a.mbt:L1-L2](../src/a.mbt#L1-L2)"),
    msg=body,
  )
  assert_true(
    body.contains(
      "**来源**：[src/b.mbt:L3-L4](../src/b.mbt#L3-L4)、[src/a.mbt:L1-L2](../src/a.mbt#L1-L2)",
    ),
    msg=body,
  )
  rc_expect_ok(
    rc_audit(page, body, pool, relative),
    "relative production-id body",
  )
  rc_expect_ok(
    rc_audit(page, rc_render_page(page, relative, pool), pool, relative),
    "relative production-id page",
  )
  let none = rc_none()
  let none_body = rc_render_body(page, none, pool)
  assert_true(!none_body.contains("]("), msg=none_body)
  assert_true(none_body.contains("事实src/a.mbt:L1-L2"), msg=none_body)
  assert_true(
    none_body.contains("**来源**：src/b.mbt:L3-L4、src/a.mbt:L1-L2"),
    msg=none_body,
  )
  rc_expect_ok(rc_audit(page, none_body, pool, none), "none production-id body")
  rc_expect_ok(
    rc_audit(page, rc_render_page(page, none, pool), pool, none),
    "none production-id page",
  )
}

///|
test "audit ignores fenced code, frontmatter, navigation links and pool-only links" {
  let pool = rc_pool_with_extra()
  let page = rc_page(
    "{\"type\":\"heading\",\"level\":2,\"text\":\"节\"}," +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"示例\",\"evidence_ids\":[\"ev_1\"]}," +
    "{\"type\":\"code\",\"language\":\"moonbit\",\"text\":\"let ev_1 = src/a.mbt#L1-L2; [src/a.mbt:L9-L9](../src/a.mbt#L9-L9) src/a.mbt:L9-L9\",\"evidence_ids\":[\"ev_2\"]}",
  )
  let relative = rc_relative()
  let body = rc_render_body(page, relative, pool)
  rc_expect_ok(
    rc_audit(page, body, pool, relative),
    "render with literal code content",
  )
  let appended = body +
    "\n\n[Overview](overview/overview.md) [README.md](README.md) [src/c.mbt](src/c.mbt)\n\n" +
    "重复引用 " +
    rc_relative_a() +
    "\n"
  rc_expect_ok(
    rc_audit(page, appended, pool, relative),
    "navigation links and repeated citations are ignored",
  )
  let full = rc_render_page(page, relative, pool)
  rc_expect_ok(
    rc_audit(page, full, pool, relative),
    "frontmatter and fenced code ignored",
  )
  let none = rc_none()
  let none_body = rc_render_body(page, none, pool) +
    "\n\n[Overview](overview/overview.md)\n"
  rc_expect_ok(
    rc_audit(page, none_body, pool, none),
    "none-mode navigation link is not a citation",
  )
}

///|
test "audit flags a missing block source for every evidence-bearing block kind" {
  let cases : Array[(String, String)] = [
    (
      "{\"type\":\"heading\",\"level\":2,\"text\":\"节\"},{\"type\":\"mermaid\",\"source\":\"flowchart TD\",\"evidence_ids\":[\"ev_1\"]}",
      "**图表来源**：",
    ),
    (
      "{\"type\":\"heading\",\"level\":2,\"text\":\"节\"},{\"type\":\"table\",\"headers\":[\"组件\"],\"rows\":[[\"A\"]],\"evidence_ids\":[\"ev_1\"]}",
      "**表格来源**：",
    ),
    (
      "{\"type\":\"heading\",\"level\":2,\"text\":\"节\"},{\"type\":\"code\",\"language\":\"moonbit\",\"text\":\"fn f() -> Int { 1 }\",\"evidence_ids\":[\"ev_1\"]}",
      "**代码来源**：",
    ),
    (
      "{\"type\":\"heading\",\"level\":2,\"text\":\"节\"},{\"type\":\"list\",\"ordered\":true,\"items\":[\"甲\"],\"evidence_ids\":[\"ev_1\"]}",
      "**列表来源**：",
    ),
    (
      "{\"type\":\"heading\",\"level\":2,\"text\":\"节\"},{\"type\":\"citation\",\"evidence_ids\":[\"ev_1\"]}",
      "**来源**：",
    ),
  ]
  let pool = rc_pool()
  let resolver = rc_relative()
  let a = rc_relative_a()
  for case in cases {
    let page = rc_page(case.0)
    let body = rc_render_body(page, resolver, pool)
    rc_expect_ok(rc_audit(page, body, pool, resolver), "clean " + case.1)
    let tampered = body.replace_all(old=case.1 + a, new="")
    assert_true(tampered != body, msg="tamper applied for " + case.1)
    let report = rc_audit(page, tampered, pool, resolver)
    assert_true(!report.is_ok(), msg=case.1 + " must fail: " + report.render())
    assert_true(
      rc_count(report, @document.ValidationCode::CitationMissing) == 1,
      msg=case.1 + " => " + report.render(),
    )
    assert_true(
      report.errors().length() == 1,
      msg=case.1 + " => " + report.render(),
    )
    assert_true(
      report.errors()[0].location() == "blocks[1].evidence_ids[0]",
      msg=case.1 + " => " + report.errors()[0].location(),
    )
  }
}

///|
test "audit flags missing inline claim and callout citations" {
  let pool = rc_pool()
  let resolver = rc_relative()
  let a = rc_relative_a()
  let claim_page = rc_page(rc_claim_blocks())
  let claim_body = rc_render_body(claim_page, resolver, pool)
  let tampered_claim = claim_body.replace_all(old="事实" + a, new="事实")
  assert_true(tampered_claim != claim_body, msg="claim tamper applied")
  let claim_report = rc_audit(claim_page, tampered_claim, pool, resolver)
  assert_true(
    rc_count(claim_report, @document.ValidationCode::CitationMissing) == 1,
    msg=claim_report.render(),
  )
  assert_true(claim_report.errors().length() == 1, msg=claim_report.render())
  assert_true(
    claim_report.errors()[0].location() == "blocks[1].evidence_ids[0]",
    msg=claim_report.errors()[0].location(),
  )
  let callout_page = rc_page(
    "{\"type\":\"heading\",\"level\":2,\"text\":\"节\"}," +
    "{\"type\":\"callout\",\"kind\":\"warning\",\"text\":\"风险\",\"evidence_ids\":[\"ev_1\"]}",
  )
  let callout_body = rc_render_body(callout_page, resolver, pool)
  rc_expect_ok(
    rc_audit(callout_page, callout_body, pool, resolver),
    "clean callout",
  )
  let tampered_callout = callout_body.replace_all(
    old="> 警告：风险" + a,
    new="> 警告：风险",
  )
  assert_true(tampered_callout != callout_body, msg="callout tamper applied")
  let callout_report = rc_audit(callout_page, tampered_callout, pool, resolver)
  assert_true(
    rc_count(callout_report, @document.ValidationCode::CitationMissing) == 1,
    msg=callout_report.render(),
  )
  assert_true(
    callout_report.errors().length() == 1,
    msg=callout_report.render(),
  )
  assert_true(
    callout_report.errors()[0].location() == "blocks[1].evidence_ids[0]",
    msg=callout_report.errors()[0].location(),
  )
}

///|
test "audit flags every missing-line-range shape as citation_line_missing" {
  let page = rc_page(rc_claim_blocks())
  let pool = rc_pool()
  let resolver = rc_relative()
  let body = rc_render_body(page, resolver, pool)
  let a = rc_relative_a()
  let variants : Array[String] = [
    "[src/a.mbt](../src/a.mbt)", "[src/a.mbt:L1-L2](../src/a.mbt)", "[src/a.mbt](../src/a.mbt#L1-L2)",
    "src/a.mbt:L1-L2",
  ]
  for variant in variants {
    let tampered = body.replace_all(old=a, new=variant)
    assert_true(tampered != body, msg="tamper applied: " + variant)
    let report = rc_audit(page, tampered, pool, resolver)
    assert_true(
      rc_count(report, @document.ValidationCode::CitationLineMissing) == 3,
      msg=variant + " => " + report.render(),
    )
    assert_true(
      report.errors().length() == 3,
      msg=variant + " => " + report.render(),
    )
    assert_true(
      rc_count(report, @document.ValidationCode::CitationMissing) == 0,
      msg="present-but-malformed tokens are not missing: " +
        variant +
        " => " +
        report.render(),
    )
    assert_true(
      rc_count(report, @document.ValidationCode::CitationMismatch) == 0,
      msg=variant + " => " + report.render(),
    )
    assert_true(
      rc_count(report, @document.ValidationCode::CitationIdLeaked) == 0,
      msg=variant + " => " + report.render(),
    )
  }
  let claim_only = body.replace_all(old="事实" + a, new="事实src/a.mbt")
  let claim_report = rc_audit(page, claim_only, pool, resolver)
  assert_true(
    rc_count(claim_report, @document.ValidationCode::CitationLineMissing) == 1,
    msg=claim_report.render(),
  )
  assert_true(claim_report.errors().length() == 1, msg=claim_report.render())
  let none = rc_none()
  let none_body = rc_render_body(page, none, pool)
  rc_expect_ok(rc_audit(page, none_body, pool, none), "clean none claim")
  let none_claim = none_body.replace_all(
    old="事实src/a.mbt:L1-L2",
    new="事实src/a.mbt",
  )
  let none_report = rc_audit(page, none_claim, pool, none)
  assert_true(
    rc_count(none_report, @document.ValidationCode::CitationLineMissing) == 1,
    msg=none_report.render(),
  )
  assert_true(none_report.errors().length() == 1, msg=none_report.render())
}

///|
test "audit flags wrong line ranges, wrong anchors and label/anchor inconsistency as mismatches" {
  let page = rc_page(rc_claim_blocks())
  let pool = rc_pool()
  let resolver = rc_relative()
  let body = rc_render_body(page, resolver, pool)
  let a = rc_relative_a()
  let bad_variants : Array[String] = [
    "[src/a.mbt:L9-L9](../src/a.mbt#L9-L9)", "[src/a.mbt:L1-L2](../src/a.mbt#L9-L9)",
    "[src/a.mbt:L1-L2](../src/b.mbt#L3-L4)",
  ]
  for variant in bad_variants {
    let tampered = body.replace_all(old=a, new=variant)
    let report = rc_audit(page, tampered, pool, resolver)
    assert_true(
      rc_count(report, @document.ValidationCode::CitationMismatch) == 3,
      msg=variant + " => " + report.render(),
    )
    assert_true(
      report.errors().length() == 3,
      msg=variant + " => " + report.render(),
    )
    assert_true(
      rc_count(report, @document.ValidationCode::CitationMissing) == 0,
      msg="block tokens with wrong lines/anchors are not missing: " +
        variant +
        " => " +
        report.render(),
    )
  }
  let wrong_lines = "[src/a.mbt:L9-L9](../src/a.mbt#L9-L9)"
  let claim_only = body.replace_all(
    old="事实" + a,
    new="事实" + wrong_lines,
  )
  let claim_report = rc_audit(page, claim_only, pool, resolver)
  assert_true(
    rc_count(claim_report, @document.ValidationCode::CitationMismatch) == 1,
    msg=claim_report.render(),
  )
  assert_true(claim_report.errors().length() == 1, msg=claim_report.render())
  assert_true(
    rc_count(claim_report, @document.ValidationCode::CitationMissing) == 0,
    msg="one wrong inline token must not be reported as missing: " +
      claim_report.render(),
  )
  let code_page = rc_page(
    "{\"type\":\"heading\",\"level\":2,\"text\":\"节\"}," +
    "{\"type\":\"code\",\"language\":\"moonbit\",\"text\":\"fn f() -> Int { 1 }\",\"evidence_ids\":[\"ev_2\"]}",
  )
  let b = rc_relative_b()
  let code_body = rc_render_body(code_page, resolver, pool)
  rc_expect_ok(
    rc_audit(code_page, code_body, pool, resolver),
    "clean code page",
  )
  let tampered_code = code_body.replace_all(
    old="**代码来源**：" + b,
    new="**代码来源**：[src/b.mbt:L9-L9](../src/b.mbt#L9-L9)",
  )
  let code_report = rc_audit(code_page, tampered_code, pool, resolver)
  assert_true(
    rc_count(code_report, @document.ValidationCode::CitationMismatch) == 1,
    msg=code_report.render(),
  )
  assert_true(code_report.errors().length() == 1, msg=code_report.render())
  assert_true(
    rc_count(code_report, @document.ValidationCode::CitationMissing) == 0,
    msg="wrong block source line is a mismatch, not missing: " +
      code_report.render(),
  )
}

///|
test "audit rejects forged citations with no IR basis" {
  let page = rc_page(rc_claim_blocks())
  let pool = rc_pool_with_extra()
  let resolver = rc_relative()
  let body = rc_render_body(page, resolver, pool)
  rc_expect_ok(rc_audit(page, body, pool, resolver), "clean claim")
  let forged : Array[(String, String)] = [
    ("[src/c.mbt:L5-L6](../src/c.mbt#L5-L6)", "evidence pool but not cited"),
    (
      "[src/forged.mbt:L1-L2](../src/forged.mbt#L1-L2)", "does not match any evidence cited",
    ),
    ("[src/a.mbt:L9-L9](../src/a.mbt#L9-L9)", "does not match"),
    ("[src/a.mbt:L1-L2](https://evil.example/src/a.mbt#L1-L2)", "href"),
  ]
  for case in forged {
    let tampered = body + "\n\n" + case.0 + "\n"
    let report = rc_audit(page, tampered, pool, resolver)
    assert_true(!report.is_ok(), msg=case.0 + " must fail: " + report.render())
    assert_true(
      rc_count(report, @document.ValidationCode::CitationMismatch) == 1,
      msg=case.0 + " => " + report.render(),
    )
    assert_true(
      report.errors().length() == 1,
      msg=case.0 + " => " + report.render(),
    )
    assert_true(
      rc_count(report, @document.ValidationCode::CitationMissing) == 0,
      msg=case.0 + " => " + report.render(),
    )
    assert_true(
      report.render().contains(case.1),
      msg=case.0 + " detail: " + report.render(),
    )
  }
  let none = rc_none()
  let none_body = rc_render_body(page, none, pool)
  let none_forged = rc_audit(
    page,
    none_body + "\n\nsrc/c.mbt:L5-L6\n",
    pool,
    none,
  )
  assert_true(
    rc_count(none_forged, @document.ValidationCode::CitationMismatch) == 1,
    msg=none_forged.render(),
  )
  assert_true(none_forged.errors().length() == 1, msg=none_forged.render())
  assert_true(
    none_forged.render().contains("evidence pool but not cited"),
    msg=none_forged.render(),
  )
}

///|
test "audit flags leaked evidence ids and anchors outside fences and link targets" {
  let page = rc_page(rc_claim_blocks())
  let pool = rc_pool()
  let resolver = rc_relative()
  let body = rc_render_body(page, resolver, pool)
  let a = rc_relative_a()
  let leaked = body + "\n\n泄漏 ev_1 与 src/a.mbt#L9-L9\n"
  let leak_report = rc_audit(page, leaked, pool, resolver)
  assert_true(
    rc_count(leak_report, @document.ValidationCode::CitationIdLeaked) == 2,
    msg=leak_report.render(),
  )
  assert_true(leak_report.errors().length() == 2, msg=leak_report.render())
  assert_true(
    leak_report.errors()[0].location() == "markdown:leak[ev_1]",
    msg=leak_report.render(),
  )
  assert_true(
    leak_report.errors()[1].location() == "markdown:leak[#L9-L9]",
    msg=leak_report.render(),
  )
  let raw_anchor = body.replace_all(
    old="事实" + a,
    new="事实src/a.mbt#L1-L2",
  )
  let raw_anchor_report = rc_audit(page, raw_anchor, pool, resolver)
  assert_true(
    rc_count(raw_anchor_report, @document.ValidationCode::CitationIdLeaked) == 1,
    msg=raw_anchor_report.render(),
  )
  assert_true(
    raw_anchor_report.errors().length() == 1,
    msg="raw anchor in a citation position is only a leak: " +
      raw_anchor_report.render(),
  )
  let old_page = rc_page("{\"type\":\"citation\",\"evidence_ids\":[\"ev_1\"]}")
  let old_markdown = old_page.render_body()
  assert_true(old_markdown.contains("**来源**：ev_1"), msg=old_markdown)
  let old_report = rc_audit(old_page, old_markdown, pool, resolver)
  assert_true(
    rc_count(old_report, @document.ValidationCode::CitationMissing) == 1,
    msg=old_report.render(),
  )
  assert_true(
    rc_count(old_report, @document.ValidationCode::CitationIdLeaked) == 1,
    msg=old_report.render(),
  )
  let see_link = body.replace_all(old=a, new="[see](../src/a.mbt#L1-L2)")
  let see_report = rc_audit(page, see_link, pool, resolver)
  assert_true(
    rc_count(see_report, @document.ValidationCode::CitationLineMissing) == 3,
    msg=see_report.render(),
  )
  assert_true(
    rc_count(see_report, @document.ValidationCode::CitationIdLeaked) == 0,
    msg="a link target anchor is not a leak: " + see_report.render(),
  )
  assert_true(see_report.errors().length() == 3, msg=see_report.render())
  let prod_pool = [rc_evidence("src/a.mbt#L1-L2", "src/a.mbt", 1, 2)]
  let prod_page = rc_page(
    "{\"type\":\"heading\",\"level\":2,\"text\":\"节\"}," +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"事实\",\"evidence_ids\":[\"src/a.mbt#L1-L2\"]}",
  )
  let prod_body = rc_render_body(prod_page, resolver, prod_pool)
  rc_expect_ok(
    rc_audit(prod_page, prod_body, prod_pool, resolver),
    "clean production id",
  )
  let prod_leak = rc_audit(
    prod_page,
    prod_body + "\n\n裸 src/a.mbt#L1-L2。\n",
    prod_pool,
    resolver,
  )
  assert_true(
    rc_count(prod_leak, @document.ValidationCode::CitationIdLeaked) == 1,
    msg=prod_leak.render(),
  )
  assert_true(prod_leak.errors().length() == 1, msg=prod_leak.render())
  assert_true(
    prod_leak.errors()[0].location() == "markdown:leak[src/a.mbt#L1-L2]",
    msg=prod_leak.render(),
  )
}

///|
test "audit flags IR evidence ids missing from the pool as unverifiable" {
  let page = rc_page(
    "{\"type\":\"heading\",\"level\":2,\"text\":\"节\"}," +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"事实\",\"evidence_ids\":[\"ev_missing\"]}",
  )
  let markdown = "## 节\n\n事实\n"
  let report = rc_audit(page, markdown, [], rc_relative())
  assert_true(!report.is_ok(), msg="unknown evidence id must fail")
  assert_true(
    rc_count(report, @document.ValidationCode::CitationMissing) == 1,
    msg=report.render(),
  )
  assert_true(report.errors().length() == 1, msg=report.render())
  assert_true(
    report.errors()[0].location() == "blocks[1].evidence_ids[0]",
    msg=report.errors()[0].location(),
  )
  assert_true(
    report.render().contains("supplied evidence pool"),
    msg=report.render(),
  )
}

///|
test "none mode rejects links and wrong line ranges as mismatches" {
  let page = rc_page(rc_claim_blocks())
  let pool = rc_pool_with_extra()
  let resolver = rc_none()
  let body = rc_render_body(page, resolver, pool)
  rc_expect_ok(rc_audit(page, body, pool, resolver), "clean none body")
  let linked = body.replace_all(
    old="src/a.mbt:L1-L2",
    new="[src/a.mbt:L1-L2](../src/a.mbt#L1-L2)",
  )
  let linked_report = rc_audit(page, linked, pool, resolver)
  assert_true(
    rc_count(linked_report, @document.ValidationCode::CitationMismatch) == 3,
    msg=linked_report.render(),
  )
  assert_true(linked_report.errors().length() == 3, msg=linked_report.render())
  assert_true(
    rc_count(linked_report, @document.ValidationCode::CitationMissing) == 0,
    msg=linked_report.render(),
  )
  assert_true(
    rc_count(linked_report, @document.ValidationCode::CitationIdLeaked) == 0,
    msg=linked_report.render(),
  )
  let wrong_lines = body.replace_all(
    old="src/a.mbt:L1-L2",
    new="src/a.mbt:L9-L9",
  )
  let wrong_report = rc_audit(page, wrong_lines, pool, resolver)
  assert_true(
    rc_count(wrong_report, @document.ValidationCode::CitationMismatch) == 3,
    msg=wrong_report.render(),
  )
  assert_true(wrong_report.errors().length() == 3, msg=wrong_report.render())
  assert_true(
    rc_count(wrong_report, @document.ValidationCode::CitationMissing) == 0,
    msg=wrong_report.render(),
  )
  let forged = rc_audit(page, body + "\n\nsrc/c.mbt:L5-L6\n", pool, resolver)
  assert_true(
    rc_count(forged, @document.ValidationCode::CitationMismatch) == 1,
    msg=forged.render(),
  )
  assert_true(forged.errors().length() == 1, msg=forged.render())
  assert_true(
    forged.render().contains("evidence pool but not cited"),
    msg=forged.render(),
  )
}

///|
test "audit is deterministic, stably ordered and does not mutate inputs" {
  let page = rc_page(
    "{\"type\":\"heading\",\"level\":2,\"text\":\"节\"}," +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"事实\",\"evidence_ids\":[\"ev_1\"]}," +
    "{\"type\":\"code\",\"language\":\"moonbit\",\"text\":\"fn f() -> Int { 1 }\",\"evidence_ids\":[\"ev_2\"]}",
  )
  let pool = rc_pool_with_extra()
  let resolver = rc_relative()
  let body = rc_render_body(page, resolver, pool)
  let a = rc_relative_a()
  let b = rc_relative_b()
  let tampered = body
    .replace_all(
      old="事实" + a,
      new="事实[src/a.mbt:L9-L9](../src/a.mbt#L9-L9)",
    )
    .replace_all(old="**代码来源**：" + b, new="")
  let ids_before = page.cited_evidence_ids()
  let pool_before : Array[String] = []
  for ev in pool {
    pool_before.push(ev.evidence_id())
  }
  let resolver_before = resolver
  let report = rc_audit(page, tampered, pool, resolver)
  let again = rc_audit(page, tampered, pool, resolver)
  assert_true(report == again, msg="same inputs yield an Eq report")
  assert_true(
    report.render() == again.render(),
    msg="report render is deterministic",
  )
  assert_true(report.warnings().length() == 0, msg="audit warnings are empty")
  assert_true(report.source_exemption() is None, msg="no source exemption")
  assert_true(report.errors().length() == 2, msg=report.render())
  assert_true(
    report.errors()[0].code() == @document.ValidationCode::CitationMismatch,
    msg="token scan issue comes before block issues: " + report.render(),
  )
  assert_true(
    report.errors()[0].location() == "markdown:citation[src/a.mbt:L9-L9]",
    msg=report.errors()[0].location(),
  )
  assert_true(
    report.errors()[1].code() == @document.ValidationCode::CitationMissing,
    msg="block issue follows in block order: " + report.render(),
  )
  assert_true(
    report.errors()[1].location() == "blocks[2].evidence_ids[0]",
    msg=report.errors()[1].location(),
  )
  assert_true(
    page.cited_evidence_ids() == ids_before,
    msg="page IR is not mutated",
  )
  let pool_after : Array[String] = []
  for ev in pool {
    pool_after.push(ev.evidence_id())
  }
  assert_true(pool_after == pool_before, msg="evidence pool is not mutated")
  assert_true(resolver == resolver_before, msg="resolver is not mutated")
}

///|
test "citation validation codes are blocking with frozen spellings" {
  let codes : Array[(@document.ValidationCode, String)] = [
    (@document.ValidationCode::CitationMissing, "citation_missing"),
    (@document.ValidationCode::CitationLineMissing, "citation_line_missing"),
    (@document.ValidationCode::CitationMismatch, "citation_mismatch"),
    (@document.ValidationCode::CitationIdLeaked, "citation_id_leaked"),
  ]
  for pair in codes {
    assert_true(pair.0.to_string() == pair.1, msg="frozen spelling: " + pair.1)
    assert_true(
      pair.0.severity() == @document.ValidationSeverity::Blocking,
      msg="citation code is blocking: " + pair.1,
    )
  }
  let issue = @document.ValidationIssue::make(
    @document.ValidationCode::CitationIdLeaked,
    "markdown:leak[ev_1]",
    "bare evidence id",
  )
  assert_true(
    issue.render() ==
    "blocking[citation_id_leaked] markdown:leak[ev_1]: bare evidence id",
    msg=issue.render(),
  )
}

///|
/// Drop every rendered line that starts with `prefix`.
fn rc_drop_prefix_lines(markdown : String, prefix : String) -> String {
  let buf = StringBuilder()
  let mut first = true
  for raw in markdown.split("\n") {
    let line = raw.to_owned()
    if line.has_prefix(prefix) {
      continue
    }
    if !first {
      buf.write_char('\n')
    }
    first = false
    buf.write_string(line)
  }
  buf.to_string()
}

///|
/// ADR-017 audit boundary (first principles): the page header
/// (`> **本文引用的文件**：`) and the section-end line (`**本节来源**：`) are
/// aggregate copies, not the source of truth. Verifiability is guaranteed by
/// every evidence-bearing block carrying its own visible source plus global
/// coverage and the leak scan; removing the aggregate copies does not hide any
/// citation or line range, so the audit must still pass. The renderer keeps
/// emitting them, but their presence is deliberately not enforced.
test "ADR-017 audit boundary: removing aggregate header/section lines still passes" {
  let page = rc_page(rc_all_blocks())
  let pool = rc_pool()
  let resolver = rc_relative()
  let page_markdown = rc_render_page(page, resolver, pool)
  assert_true(
    page_markdown.contains("> **本文引用的文件**："),
    msg="fixture renders the page header",
  )
  assert_true(
    page_markdown.contains("**本节来源**："),
    msg="fixture renders section-end source lines",
  )
  let no_header = rc_drop_prefix_lines(
    page_markdown, "> **本文引用的文件**：",
  )
  let stripped = rc_drop_prefix_lines(no_header, "**本节来源**：")
  assert_true(!stripped.contains("> **本文引用的文件**："))
  assert_true(!stripped.contains("**本节来源**："))
  // Per-block visible sources (claim suffix, **图表来源**, table/code/list
  // sources, **来源**) remain intact and satisfy the audit.
  assert_true(stripped.contains("**图表来源**："), msg=stripped)
  assert_true(stripped.contains("**代码来源**："), msg=stripped)
  assert_true(stripped.contains("**列表来源**："), msg=stripped)
  assert_true(stripped.contains("**表格来源**："), msg=stripped)
  assert_true(stripped.contains("**来源**："), msg=stripped)
  rc_expect_ok(
    rc_audit(page, stripped, pool, resolver),
    "audit passes with aggregate copies removed",
  )
}

///|
/// ADR-017 audit boundary: removing or tampering with a per-block visible
/// source is still blocking. Per-block visibility is the real verifiability
/// guarantee, so dropping the Mermaid block's source line must report
/// `citation_missing`, and pointing it at a wrong line range must report
/// `citation_mismatch`.
test "ADR-017 audit boundary: removing or tampering a per-block source still blocks" {
  let page = rc_page(rc_all_blocks())
  let pool = rc_pool()
  let resolver = rc_relative()
  let page_markdown = rc_render_page(page, resolver, pool)
  let block_line = "**图表来源**：" + rc_relative_a()
  assert_true(
    page_markdown.contains(block_line),
    msg="fixture renders the mermaid block source: " + page_markdown,
  )
  let removed = page_markdown.replace_all(old=block_line, new="")
  let removed_report = rc_audit(page, removed, pool, resolver)
  assert_true(!removed_report.is_ok(), msg=removed_report.render())
  assert_true(
    rc_count(removed_report, @document.ValidationCode::CitationMissing) > 0,
    msg="dropping a block source is citation_missing: " +
      removed_report.render(),
  )
  let forged = "[src/a.mbt:L9-L10](../src/a.mbt#L9-L10)"
  let tampered = page_markdown.replace_all(
    old=block_line,
    new="**图表来源**：" + forged,
  )
  let tampered_report = rc_audit(page, tampered, pool, resolver)
  assert_true(!tampered_report.is_ok(), msg=tampered_report.render())
  assert_true(
    rc_count(tampered_report, @document.ValidationCode::CitationMismatch) > 0,
    msg="tampering a block source is citation_mismatch: " +
      tampered_report.render(),
  )
}
