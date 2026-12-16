// L0 tests for same-path evidence ids, duplicate ids and template pages in
// every source-link mode (ADR-010 §C/§D).

///|
test "audit handles multiple evidence ids on the same source path" {
  let pool = [
    rc_evidence("ev_1", "src/a.mbt", 1, 2),
    rc_evidence("ev_2", "src/a.mbt", 5, 6),
  ]
  let page = rc_page(
    "{\"type\":\"heading\",\"level\":2,\"text\":\"节\"}," +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"事实\",\"evidence_ids\":[\"ev_1\",\"ev_2\"]}",
  )
  let resolver = rc_relative()
  let a1 = "[src/a.mbt:L1-L2](../src/a.mbt#L1-L2)"
  let a2 = "[src/a.mbt:L5-L6](../src/a.mbt#L5-L6)"
  let body = rc_render_body(page, resolver, pool)
  assert_true(body.contains("事实" + a1 + " " + a2), msg=body)
  assert_true(
    body.contains("> **本文引用的文件**：" + a1 + "\n"),
    msg="header dedupes by source path: " + body,
  )
  rc_expect_ok(rc_audit(page, body, pool, resolver), "same-path relative body")
  let none = rc_none()
  let none_body = rc_render_body(page, none, pool)
  assert_true(
    none_body.contains("事实src/a.mbt:L1-L2 src/a.mbt:L5-L6"),
    msg=none_body,
  )
  rc_expect_ok(rc_audit(page, none_body, pool, none), "same-path none body")
  // Removing only the second inline citation leaves the first one (same path)
  // and the section-end citation; the second evidence id is still missing at
  // the block position.
  let removed = body.replace_all(old=" " + a2, new="")
  assert_true(removed != body, msg="inline removal applied")
  let removed_report = rc_audit(page, removed, pool, resolver)
  assert_true(
    rc_count(removed_report, @document.ValidationCode::CitationMissing) == 1,
    msg=removed_report.render(),
  )
  assert_true(
    removed_report.errors().length() == 1,
    msg=removed_report.render(),
  )
  assert_true(
    removed_report.errors()[0].location() == "blocks[1].evidence_ids[1]",
    msg=removed_report.errors()[0].location(),
  )
  // Changing only the second inline citation to wrong lines is a mismatch,
  // not a missing source: the malformed token still belongs to that block.
  let wrong = body.replace_all(
    old=" " + a2,
    new=" [src/a.mbt:L9-L9](../src/a.mbt#L9-L9)",
  )
  let wrong_report = rc_audit(page, wrong, pool, resolver)
  assert_true(
    rc_count(wrong_report, @document.ValidationCode::CitationMismatch) == 1,
    msg=wrong_report.render(),
  )
  assert_true(wrong_report.errors().length() == 1, msg=wrong_report.render())
  assert_true(
    rc_count(wrong_report, @document.ValidationCode::CitationMissing) == 0,
    msg=wrong_report.render(),
  )
}

///|
test "audit handles duplicate evidence ids inside one block" {
  let pool = rc_pool()
  let page = rc_page(
    "{\"type\":\"heading\",\"level\":2,\"text\":\"节\"}," +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"事实\",\"evidence_ids\":[\"ev_1\",\"ev_1\"]}," +
    "{\"type\":\"code\",\"language\":\"moonbit\",\"text\":\"fn f() -> Int { 1 }\",\"evidence_ids\":[\"ev_1\",\"ev_1\"]}",
  )
  let resolver = rc_relative()
  let a = rc_relative_a()
  let body = rc_render_body(page, resolver, pool)
  assert_true(body.contains("事实" + a + " " + a), msg=body)
  assert_true(body.contains("**代码来源**：" + a + "\n"), msg=body)
  rc_expect_ok(rc_audit(page, body, pool, resolver), "duplicate ids relative")
  let none = rc_none()
  let none_body = rc_render_body(page, none, pool)
  assert_true(
    none_body.contains("事实src/a.mbt:L1-L2 src/a.mbt:L1-L2"),
    msg=none_body,
  )
  assert_true(
    none_body.contains("**代码来源**：src/a.mbt:L1-L2\n"),
    msg=none_body,
  )
  rc_expect_ok(rc_audit(page, none_body, pool, none), "duplicate ids none")
}

///|
test "audit passes template-applied pages in relative, none and remote modes" {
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
  let resolvers : Array[@document.LinkResolver] = [
    rc_relative(),
    rc_none(),
    rc_remote(),
  ]
  let pool = rc_pool()
  let mut mi = 0
  while mi < models.length() {
    for kind in kinds {
      let templated = match
        @document.apply_page_template(models[mi], kind, evidence_id="ev_1") {
        Ok(page) => page
        Err(e) => abort("template failed: " + e.message())
      }
      for resolver in resolvers {
        let label = "model " +
          mi.to_string() +
          " kind " +
          kind.to_string() +
          " mode " +
          resolver.mode().to_string()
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
    }
    mi = mi + 1
  }
}
