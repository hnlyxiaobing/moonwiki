// Extended L0 tests: template-applied pages, degraded Mermaid output and
// wrong-anchor block positions for the rendered-citation audit (ADR-010 §D).

///|
test "audit passes template-applied pages for every DocKind" {
  let kinds : Array[@document.DocKind] = [
    @document.DocKind::Overview,
    @document.DocKind::Architecture,
    @document.DocKind::Layer,
    @document.DocKind::Module,
    @document.DocKind::Flow,
    @document.DocKind::Api,
    @document.DocKind::Config,
    @document.DocKind::Ops,
    @document.DocKind::Testing,
    @document.DocKind::Glossary,
    @document.DocKind::Faq,
    @document.DocKind::Coverage,
    @document.DocKind::Index,
  ]
  let models : Array[@document.PageIr] = [
    rc_page(rc_all_blocks()),
    rc_page(
      "{\"type\":\"heading\",\"level\":2,\"text\":\"自定义\"}," +
      "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"事实\",\"evidence_ids\":[\"ev_1\"]}",
    ),
  ]
  let pool = rc_pool()
  let resolver = rc_relative()
  let mut mi = 0
  while mi < models.length() {
    for kind in kinds {
      let templated = match
        @document.apply_page_template(models[mi], kind, evidence_id="ev_1") {
        Ok(page) => page
        Err(e) => abort("template failed: " + e.message())
      }
      let label = "model " + mi.to_string() + " kind " + kind.to_string()
      let body = rc_render_body(templated, resolver, pool)
      rc_expect_ok(rc_audit(templated, body, pool, resolver), label + " body")
      rc_expect_ok(
        rc_audit(
          templated,
          rc_render_page(templated, resolver, pool),
          pool,
          resolver,
        ),
        label + " page",
      )
    }
    mi = mi + 1
  }
}

///|
test "audit passes pages with a recovered degraded Mermaid literal" {
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"节\"}," +
    "{\"type\":\"mermaid\",\"source\":\"pie title X\",\"evidence_ids\":[\"ev_1\"]}," +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"事实\",\"evidence_ids\":[\"ev_2\"]}]}"
  let recovery = match @document.PageIr::parse_json_recovering(json) {
    Ok(value) => value
    Err(e) => abort("recovering parse failed: " + e.message())
  }
  assert_true(recovery.degraded_diagrams() == 1, msg="one degraded diagram")
  let page = recovery.page()
  let pool = rc_pool()
  let resolver = rc_relative()
  let body = rc_render_body(page, resolver, pool)
  assert_true(
    body.contains("> 警告："),
    msg="degraded callout present: " + body,
  )
  assert_true(
    body.contains("**代码来源**："),
    msg="literal source line: " + body,
  )
  rc_expect_ok(rc_audit(page, body, pool, resolver), "degraded body")
  rc_expect_ok(
    rc_audit(page, rc_render_page(page, resolver, pool), pool, resolver),
    "degraded page",
  )
}

///|
test "audit accepts an evidence-free page without source lines" {
  let page = rc_page(
    "{\"type\":\"heading\",\"level\":1,\"text\":\"标题\"}," +
    "{\"type\":\"toc\"}," +
    "{\"type\":\"paragraph\",\"text\":\"说明\"}," +
    "{\"type\":\"list\",\"ordered\":false,\"items\":[\"项\"],\"evidence_ids\":[]}," +
    "{\"type\":\"claim\",\"kind\":\"inference\",\"text\":\"推断\",\"evidence_ids\":[]}",
  )
  let pool = rc_pool()
  let resolver = rc_relative()
  let body = rc_render_body(page, resolver, pool)
  assert_true(
    !body.contains("**来源**："),
    msg="no source lines without evidence: " + body,
  )
  rc_expect_ok(rc_audit(page, body, pool, resolver), "evidence-free page")
  rc_expect_ok(
    rc_audit(page, rc_render_page(page, resolver, pool), pool, resolver),
    "evidence-free full page",
  )
}

///|
test "audit locates blocks whose Mermaid fence was degraded while the source line remains" {
  let fence = "\u{60}\u{60}\u{60}"
  let pool = rc_pool()
  let resolver = rc_relative()
  let mermaid_page = rc_page(
    "{\"type\":\"heading\",\"level\":2,\"text\":\"节\"}," +
    "{\"type\":\"mermaid\",\"source\":\"flowchart TD\",\"evidence_ids\":[\"ev_1\"]}",
  )
  let mermaid_body = rc_render_body(mermaid_page, resolver, pool)
  let mermaid_fence = fence + "mermaid\nflowchart TD\n" + fence
  let degraded_mermaid = mermaid_body.replace_all(
    old=mermaid_fence,
    new="> [Mermaid diagram omitted: unsupported diagram kind]",
  )
  assert_true(degraded_mermaid != mermaid_body, msg="mermaid fence replaced")
  assert_true(
    degraded_mermaid.contains("**图表来源**："),
    msg="mermaid source line kept: " + degraded_mermaid,
  )
  rc_expect_ok(
    rc_audit(mermaid_page, degraded_mermaid, pool, resolver),
    "degraded mermaid fence keeps block visible",
  )
  let code_page = rc_page(
    "{\"type\":\"heading\",\"level\":2,\"text\":\"节\"}," +
    "{\"type\":\"code\",\"language\":\"mermaid\",\"text\":\"pie title X\",\"evidence_ids\":[\"ev_1\"]}",
  )
  let code_body = rc_render_body(code_page, resolver, pool)
  let code_fence = fence + "mermaid\npie title X\n" + fence
  let degraded_code = code_body.replace_all(
    old=code_fence,
    new="> [Mermaid diagram omitted: unsupported diagram kind]",
  )
  assert_true(degraded_code != code_body, msg="code fence replaced")
  rc_expect_ok(
    rc_audit(code_page, degraded_code, pool, resolver),
    "degraded mermaid-language code fence keeps block visible",
  )
}

///|
test "audit treats wrong anchors and wrong lines on block source positions as mismatches" {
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
    (
      "{\"type\":\"heading\",\"level\":2,\"text\":\"节\"},{\"type\":\"callout\",\"kind\":\"warning\",\"text\":\"风险\",\"evidence_ids\":[\"ev_1\"]}",
      "> 警告：风险",
    ),
  ]
  let pool = rc_pool()
  let resolver = rc_relative()
  let a = rc_relative_a()
  let wrong_anchor = "[src/a.mbt:L1-L2](../src/a.mbt#L9-L9)"
  let wrong_lines = "[src/a.mbt:L9-L9](../src/a.mbt#L9-L9)"
  let variants : Array[String] = [wrong_anchor, wrong_lines]
  for case in cases {
    let page = rc_page(case.0)
    let body = rc_render_body(page, resolver, pool)
    rc_expect_ok(rc_audit(page, body, pool, resolver), "clean " + case.1)
    for variant in variants {
      let tampered = body.replace_all(old=case.1 + a, new=case.1 + variant)
      assert_true(tampered != body, msg="tamper applied for " + case.1)
      let report = rc_audit(page, tampered, pool, resolver)
      assert_true(
        rc_count(report, @document.ValidationCode::CitationMismatch) == 1,
        msg=case.1 + " " + variant + " => " + report.render(),
      )
      assert_true(
        report.errors().length() == 1,
        msg=case.1 + " => " + report.render(),
      )
      assert_true(
        rc_count(report, @document.ValidationCode::CitationMissing) == 0,
        msg="malformed block source token is not missing: " +
          case.1 +
          " => " +
          report.render(),
      )
    }
  }
  let claim_page = rc_page(rc_claim_blocks())
  let claim_body = rc_render_body(claim_page, resolver, pool)
  let claim_tampered = claim_body.replace_all(
    old="事实" + a,
    new="事实" + wrong_anchor,
  )
  let claim_report = rc_audit(claim_page, claim_tampered, pool, resolver)
  assert_true(
    rc_count(claim_report, @document.ValidationCode::CitationMismatch) == 1,
    msg=claim_report.render(),
  )
  assert_true(claim_report.errors().length() == 1, msg=claim_report.render())
  assert_true(
    rc_count(claim_report, @document.ValidationCode::CitationMissing) == 0,
    msg=claim_report.render(),
  )
}

///|
test "none mode accepts inline citations right after escaped model punctuation" {
  let pool = rc_pool()
  let resolver = rc_none()
  let page = rc_page(
    "{\"type\":\"heading\",\"level\":2,\"text\":\"节\"}," +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"Done.\",\"evidence_ids\":[\"ev_1\"]}," +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"Why?\",\"evidence_ids\":[\"ev_1\"]}," +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"Path/\",\"evidence_ids\":[\"ev_1\"]}," +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"a_b_\",\"evidence_ids\":[\"ev_1\"]}," +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"alpha\",\"evidence_ids\":[\"ev_1\"]}," +
    "{\"type\":\"callout\",\"kind\":\"note\",\"text\":\"Note.\",\"evidence_ids\":[\"ev_1\"]}",
  )
  let body = rc_render_body(page, resolver, pool)
  assert_true(body.contains("Done\\.src/a.mbt:L1-L2"), msg=body)
  assert_true(body.contains("Why\\?src/a.mbt:L1-L2"), msg=body)
  assert_true(body.contains("Path\\/src/a.mbt:L1-L2"), msg=body)
  assert_true(body.contains("a\\_b\\_src/a.mbt:L1-L2"), msg=body)
  assert_true(body.contains("alphasrc/a.mbt:L1-L2"), msg=body)
  assert_true(body.contains("> 注意：Note\\.src/a.mbt:L1-L2"), msg=body)
  rc_expect_ok(
    rc_audit(page, body, pool, resolver),
    "none abutment after escaped punctuation",
  )
  let relative = rc_relative()
  let relative_page = rc_page(
    "{\"type\":\"heading\",\"level\":2,\"text\":\"节\"}," +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"Done.\",\"evidence_ids\":[\"ev_1\"]}",
  )
  let relative_body = rc_render_body(relative_page, relative, pool)
  rc_expect_ok(
    rc_audit(relative_page, relative_body, pool, relative),
    "relative claim ending with period",
  )
}

///|
test "audit does not treat path-like prose as a citation without a line range" {
  let pool = [rc_evidence("ev_make", "Makefile", 1, 2)]
  let page = rc_page(
    "{\"type\":\"heading\",\"level\":2,\"text\":\"节\"}," +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"The Makefile defines targets.\",\"evidence_ids\":[\"ev_make\"]}," +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"Makefile\",\"evidence_ids\":[\"ev_make\"]}",
  )
  let relative = rc_relative()
  let relative_body = rc_render_body(page, relative, pool)
  rc_expect_ok(
    rc_audit(page, relative_body, pool, relative),
    "prose mentioning Makefile",
  )
  let none = rc_none()
  let none_body = rc_render_body(page, none, pool)
  assert_true(none_body.contains("MakefileMakefile:L1-L2"), msg=none_body)
  rc_expect_ok(
    rc_audit(page, none_body, pool, none),
    "none-mode prose mentioning Makefile",
  )
}
