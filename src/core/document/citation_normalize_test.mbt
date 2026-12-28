///|
fn cn_t_parse_json(json : String) -> @document.PageIr {
  match @document.PageIr::parse_json(json) {
    Ok(page) => page
    Err(e) => abort("test fixture: page rejected: " + e.message())
  }
}

///|
fn cn_t_page(blocks_json : String) -> @document.PageIr {
  cn_t_parse_json(
    "{\"schema_version\":1,\"page_id\":\"modules/auth\",\"confidence\":\"medium\",\"blocks\":[" +
    blocks_json +
    "]}",
  )
}

///|
fn cn_t_repo_path(path : String) -> @model.RepoPath {
  match @model.RepoPath::parse(path) {
    Ok(p) => p
    Err(e) => abort("test fixture: invalid repo path: " + e.message())
  }
}

///|
fn cn_t_evidence(
  id : String,
  path : String,
  start : Int32,
  end : Int32,
) -> @model.Evidence {
  match
    @model.Evidence::make(
      id,
      cn_t_repo_path(path),
      start,
      end,
      "hash-" + id,
      "ex-" + id,
    ) {
    Ok(evidence) => evidence
    Err(e) => abort("test fixture: invalid evidence: " + e.message())
  }
}

///|
fn cn_t_pool() -> Array[@model.Evidence] {
  [
    cn_t_evidence("src/a.mbt#L1-L5", "src/a.mbt", 1, 5),
    cn_t_evidence("src/b.mbt#L3-L6", "src/b.mbt", 3, 6),
  ]
}

///|
fn cn_t_resolver() -> @document.LinkResolver {
  match @document.LinkResolver::make(@document.SourceLinkMode::Relative) {
    Ok(resolver) => resolver
    Err(e) => abort("test fixture: relative resolver failed: " + e.message())
  }
}

///|
fn cn_t_render_cited(
  page : @document.PageIr,
  pool : Array[@model.Evidence],
) -> String {
  match page.render_body_with_citations(cn_t_resolver(), pool) {
    Ok(body) => body
    Err(e) => abort("test fixture: cited render failed: " + e.message())
  }
}

///|
fn cn_t_leak_count(report : @document.ValidationReport) -> Int32 {
  let mut count = 0
  for issue in report.errors() {
    if issue.code() == @document.ValidationCode::CitationIdLeaked {
      count = count + 1
    }
  }
  count
}

///|
fn cn_t_ids(view : ArrayView[String]) -> Array[String] {
  let out : Array[String] = []
  for id in view {
    out.push(id)
  }
  out
}

///|
test "citation normalize: whitelisted bare id in paragraph becomes Fact claim and clears audit leak" {
  let page = cn_t_page(
    "{\"type\":\"heading\",\"level\":2,\"text\":\"职责\"}," +
    "{\"type\":\"paragraph\",\"text\":\"职责由登录发起，见 src/a.mbt#L1-L5。\"}," +
    "{\"type\":\"paragraph\",\"text\":\"见(src/a.mbt#L1-L5)。\"}",
  )
  let wl = ["src/a.mbt#L1-L5", "src/b.mbt#L3-L6"]
  let pool = cn_t_pool()
  let before_body = cn_t_render_cited(page, pool)
  let before_report = @document.validate_rendered_citations(
    page,
    before_body,
    pool,
    cn_t_resolver(),
  )
  assert_true(
    cn_t_leak_count(before_report) > 0,
    msg="bare id in paragraph leaks before normalization: " +
      before_report.render(),
  )
  let normalized = @document.normalize_whitelisted_bare_citations(page, wl)
  assert_true(normalized.blocks().length() == 3, msg="block count preserved")
  match normalized.blocks()[1] {
    @document.Block::Claim(c) => {
      assert_eq(c.kind(), @document.ClaimKind::Fact)
      assert_eq(c.text(), "职责由登录发起，见。")
      assert_eq(cn_t_ids(c.evidence_ids()), ["src/a.mbt#L1-L5"])
    }
    _ => abort("blocks[1] must become a claim")
  }
  match normalized.blocks()[2] {
    @document.Block::Claim(c) => {
      assert_eq(c.kind(), @document.ClaimKind::Fact)
      assert_eq(c.text(), "见()。")
      assert_eq(cn_t_ids(c.evidence_ids()), ["src/a.mbt#L1-L5"])
    }
    _ => abort("blocks[2] must become a claim")
  }
  let after_body = cn_t_render_cited(normalized, pool)
  let after_report = @document.validate_rendered_citations(
    normalized,
    after_body,
    pool,
    cn_t_resolver(),
  )
  assert_eq(
    cn_t_leak_count(after_report),
    0,
    msg="normalized page has no bare id leaks: " + after_report.render(),
  )
  assert_true(after_report.is_ok(), msg=after_report.render())
}

///|
test "citation normalize: claim and callout merge ids in deterministic dedup order" {
  let page = cn_t_page(
    "{\"type\":\"claim\",\"kind\":\"inference\",\"text\":\"甲 src/b.mbt#L3-L6 乙 src/a.mbt#L1-L5 丙 src/b.mbt#L3-L6 丁\",\"evidence_ids\":[\"src/c.mbt#L5-L8\",\"src/b.mbt#L3-L6\"]}," +
    "{\"type\":\"callout\",\"kind\":\"warning\",\"text\":\"注意 src/a.mbt#L1-L5 风险\",\"evidence_ids\":[\"src/a.mbt#L1-L5\"]}",
  )
  let wl = [
    "src/a.mbt#L1-L5", "src/b.mbt#L3-L6", "src/c.mbt#L5-L8", "src/a.mbt#L1-L5",
  ]
  let out = @document.normalize_whitelisted_bare_citations(page, wl)
  match out.blocks()[0] {
    @document.Block::Claim(c) => {
      assert_eq(c.kind(), @document.ClaimKind::Inference)
      assert_eq(c.text(), "甲 乙 丙 丁")
      assert_eq(cn_t_ids(c.evidence_ids()), [
        "src/c.mbt#L5-L8", "src/b.mbt#L3-L6", "src/a.mbt#L1-L5",
      ])
    }
    _ => abort("blocks[0] must remain a claim")
  }
  match out.blocks()[1] {
    @document.Block::Callout(c) => {
      assert_eq(c.kind(), @document.CalloutKind::Warning)
      assert_eq(c.text(), "注意 风险")
      assert_eq(cn_t_ids(c.evidence_ids()), ["src/a.mbt#L1-L5"])
    }
    _ => abort("blocks[1] must remain a callout")
  }
}

///|
test "citation normalize preserves non-BMP characters (emoji, CJK Ext-B) while erasing ids" {
  let page = cn_t_page(
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"功能很棒 🎉 详见 src/a.mbt#L1-L5 结束 𠮷\",\"evidence_ids\":[\"src/a.mbt#L1-L5\"]}",
  )
  let out = @document.normalize_whitelisted_bare_citations(page, [
    "src/a.mbt#L1-L5",
  ])
  match out.blocks()[0] {
    @document.Block::Claim(c) => {
      assert_true(
        c.text().contains("🎉"),
        msg="emoji surrogate pair must be preserved: " + c.text(),
      )
      assert_true(
        c.text().contains("𠮷"),
        msg="CJK Extension-B surrogate pair must be preserved: " + c.text(),
      )
      assert_true(
        !c.text().contains("src/a.mbt"),
        msg="bare evidence id erased from prose: " + c.text(),
      )
      assert_eq(cn_t_ids(c.evidence_ids()), ["src/a.mbt#L1-L5"])
    }
    _ => abort("block must remain a claim")
  }
}

///|
test "citation normalize: repeated bare id erased everywhere and counted once" {
  let page = cn_t_page(
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"重复 src/a.mbt#L1-L5 再次出现 src/a.mbt#L1-L5 结束\",\"evidence_ids\":[\"src/a.mbt#L1-L5\"]}," +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"只见 src/b.mbt#L3-L6。\",\"evidence_ids\":[]}",
  )
  let out = @document.normalize_whitelisted_bare_citations(page, [
    "src/a.mbt#L1-L5", "src/b.mbt#L3-L6",
  ])
  match out.blocks()[0] {
    @document.Block::Claim(c) => {
      assert_eq(c.text(), "重复 再次出现 结束")
      assert_true(!c.text().contains("#L"), msg=c.text())
      assert_eq(cn_t_ids(c.evidence_ids()), ["src/a.mbt#L1-L5"])
    }
    _ => abort("blocks[0] must remain a claim")
  }
  match out.blocks()[1] {
    @document.Block::Claim(c) => {
      assert_eq(c.text(), "只见。")
      assert_eq(cn_t_ids(c.evidence_ids()), ["src/b.mbt#L3-L6"])
    }
    _ => abort("blocks[1] must remain a claim")
  }
}

///|
test "citation normalize: non-whitelist ids and non-matching anchors untouched" {
  let page = cn_t_page(
    "{\"type\":\"paragraph\",\"text\":\"非白名单 evil.mbt#L1-L5 与 src/other.mbt#L1-L2 不动\"}," +
    "{\"type\":\"paragraph\",\"text\":\"未知锚点 #L9-L9 不动\"}," +
    "{\"type\":\"paragraph\",\"text\":\"短锚点 #L1 不匹配长区间\"}," +
    "{\"type\":\"paragraph\",\"text\":\"边界前缀 #L1-L5x 不动\"}",
  )
  let out = @document.normalize_whitelisted_bare_citations(page, [
    "src/a.mbt#L1-L5", "src/b.mbt#L3-L6",
  ])
  assert_true(out == page, msg="non-whitelist tokens must leave page unchanged")
  assert_eq(
    out.blocks()[0].evidence_ids(),
    [],
    msg="paragraph never gains evidence_ids when untouched",
  )
}

///|
test "citation normalize: bare anchor unique suffix resolved, ambiguous left untouched" {
  let ambiguous = cn_t_page(
    "{\"type\":\"paragraph\",\"text\":\"见 #L5-L8 说明\"}",
  )
  let amb_out = @document.normalize_whitelisted_bare_citations(ambiguous, [
    "src/a.mbt#L5-L8", "src/b.mbt#L5-L8",
  ])
  assert_true(amb_out == ambiguous, msg="ambiguous #L5-L8 must not be guessed")

  let unique = cn_t_page(
    "{\"type\":\"paragraph\",\"text\":\"见 #L5-L8 说明\"}",
  )
  let uniq_out = @document.normalize_whitelisted_bare_citations(unique, [
    "src/a.mbt#L5-L8", "src/b.mbt#L9-L12",
  ])
  match uniq_out.blocks()[0] {
    @document.Block::Claim(c) => {
      assert_eq(c.kind(), @document.ClaimKind::Fact)
      assert_eq(c.text(), "见 说明")
      assert_eq(cn_t_ids(c.evidence_ids()), ["src/a.mbt#L5-L8"])
    }
    _ => abort("unique bare anchor paragraph must become claim")
  }

  let single = cn_t_page("{\"type\":\"paragraph\",\"text\":\"见 #L5 说明\"}")
  let single_out = @document.normalize_whitelisted_bare_citations(single, [
    "src/a.mbt#L5", "src/b.mbt#L5-L8",
  ])
  match single_out.blocks()[0] {
    @document.Block::Claim(c) => {
      assert_eq(c.text(), "见 说明")
      assert_eq(cn_t_ids(c.evidence_ids()), ["src/a.mbt#L5"])
    }
    _ => abort("exact #L5 suffix match must resolve uniquely")
  }
}

///|
test "citation normalize: boundary, code, heading, citation and list blocks untouched" {
  let page = cn_t_page(
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"长区间 src/a.mbt#L1-L50 保留\",\"evidence_ids\":[]}," +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"前缀 xsrc/a.mbt#L1-L5 不动\",\"evidence_ids\":[]}," +
    "{\"type\":\"code\",\"language\":\"moonbit\",\"text\":\"src/a.mbt#L1-L5\",\"evidence_ids\":[]}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"标题 src/a.mbt#L1-L5\"}," +
    "{\"type\":\"list\",\"ordered\":false,\"items\":[\"列表 src/a.mbt#L1-L5\"],\"evidence_ids\":[]}," +
    "{\"type\":\"citation\",\"evidence_ids\":[\"src/a.mbt#L1-L5\"]}",
  )
  let out = @document.normalize_whitelisted_bare_citations(page, [
    "src/a.mbt#L1-L5",
  ])
  assert_true(
    out == page,
    msg="partial-prefix ids and non-prose block types must stay unchanged",
  )
  match out.blocks()[2] {
    @document.Block::Code(c) => assert_eq(c.text(), "src/a.mbt#L1-L5")
    _ => abort("code block must stay code")
  }
}

///|
test "citation normalize: empty-text protection returns original block unchanged" {
  let page = cn_t_page(
    "{\"type\":\"paragraph\",\"text\":\"src/a.mbt#L1-L5\"}," +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\" #L1-L5 \",\"evidence_ids\":[\"src/b.mbt#L3-L6\"]}",
  )
  let out = @document.normalize_whitelisted_bare_citations(page, [
    "src/a.mbt#L1-L5", "src/b.mbt#L3-L6",
  ])
  assert_true(
    out == page,
    msg="blocks that would become empty must be returned verbatim",
  )
  match out.blocks()[0] {
    @document.Block::Paragraph(p) => assert_eq(p.text(), "src/a.mbt#L1-L5")
    _ => abort("empty-result paragraph must stay paragraph")
  }
  match out.blocks()[1] {
    @document.Block::Claim(c) =>
      assert_eq(cn_t_ids(c.evidence_ids()), ["src/b.mbt#L3-L6"])
    _ => abort("empty-result claim must stay original claim")
  }
}

///|
test "citation normalize: PageIr metadata, other fields, determinism and purity" {
  let page = cn_t_parse_json(
    "{\"schema_version\":1,\"page_id\":\"modules/auth\",\"confidence\":\"low\",\"blocks\":[" +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"概览\"}," +
    "{\"type\":\"toc\"}," +
    "{\"type\":\"paragraph\",\"text\":\"甲 src/a.mbt#L1-L5 乙\"}," +
    "{\"type\":\"code\",\"language\":\"\",\"text\":\"let a = 1\",\"evidence_ids\":[]}," +
    "{\"type\":\"citation\",\"evidence_ids\":[\"src/b.mbt#L3-L6\"]}]}",
  )
  let wl1 = ["src/a.mbt#L1-L5", "src/b.mbt#L3-L6"]
  let wl2 = ["src/b.mbt#L3-L6", "src/a.mbt#L1-L5", "src/a.mbt#L1-L5"]
  let n1 = @document.normalize_whitelisted_bare_citations(page, wl1)
  let n2 = @document.normalize_whitelisted_bare_citations(page, wl2)
  assert_true(n1 == n2, msg="whitelist dedup/order must not affect output")
  assert_true(
    @document.normalize_whitelisted_bare_citations(n1, wl1) == n1,
    msg="normalization is idempotent",
  )
  assert_eq(n1.schema_version(), page.schema_version())
  assert_eq(n1.page_id(), "modules/auth")
  assert_eq(n1.confidence(), @document.Confidence::Low)
  assert_true(n1.blocks()[0] == page.blocks()[0], msg="heading unchanged")
  assert_true(n1.blocks()[1] == page.blocks()[1], msg="toc unchanged")
  assert_true(n1.blocks()[3] == page.blocks()[3], msg="code unchanged")
  assert_true(n1.blocks()[4] == page.blocks()[4], msg="citation unchanged")
  match n1.blocks()[2] {
    @document.Block::Claim(c) => {
      assert_eq(c.text(), "甲 乙")
      assert_eq(cn_t_ids(c.evidence_ids()), ["src/a.mbt#L1-L5"])
    }
    _ => abort("blocks[2] must be normalized to claim")
  }
  match page.blocks()[2] {
    @document.Block::Paragraph(p) =>
      assert_eq(p.text(), "甲 src/a.mbt#L1-L5 乙")
    _ => abort("input page must stay unchanged")
  }
}

///|
test "citation normalize: bare #L anchor resolved, non-whitelist and ambiguous still audited" {
  let pool = cn_t_pool()
  let anchor_page = cn_t_page(
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"入口见 #L3-L6。\",\"evidence_ids\":[\"src/a.mbt#L1-L5\"]}",
  )
  let before_anchor_report = @document.validate_rendered_citations(
    anchor_page,
    cn_t_render_cited(anchor_page, pool),
    pool,
    cn_t_resolver(),
  )
  assert_true(cn_t_leak_count(before_anchor_report) > 0)
  let anchor_out = @document.normalize_whitelisted_bare_citations(anchor_page, [
    "src/a.mbt#L1-L5", "src/b.mbt#L3-L6",
  ])
  match anchor_out.blocks()[0] {
    @document.Block::Claim(c) => {
      assert_eq(c.text(), "入口见。")
      assert_eq(cn_t_ids(c.evidence_ids()), [
        "src/a.mbt#L1-L5", "src/b.mbt#L3-L6",
      ])
    }
    _ => abort("claim block must stay claim")
  }
  let after_anchor_report = @document.validate_rendered_citations(
    anchor_out,
    cn_t_render_cited(anchor_out, pool),
    pool,
    cn_t_resolver(),
  )
  assert_eq(cn_t_leak_count(after_anchor_report), 0)
  assert_true(after_anchor_report.is_ok(), msg=after_anchor_report.render())

  let evil_page = cn_t_page(
    "{\"type\":\"paragraph\",\"text\":\"非白名单 evil.mbt#L1-L5 与未知锚点 #L77-L88 保留\"}",
  )
  let evil_out = @document.normalize_whitelisted_bare_citations(evil_page, [
    "src/a.mbt#L1-L5",
  ])
  assert_true(evil_out == evil_page, msg="non-whitelist tokens not erased")
  let evil_report = @document.validate_rendered_citations(
    evil_out,
    cn_t_render_cited(evil_out, pool),
    pool,
    cn_t_resolver(),
  )
  assert_true(
    cn_t_leak_count(evil_report) > 0,
    msg="non-whitelist leak must still be caught by audit",
  )

  let amb_pool = [
    cn_t_evidence("src/a.mbt#L5-L8", "src/a.mbt", 5, 8),
    cn_t_evidence("src/b.mbt#L5-L8", "src/b.mbt", 5, 8),
  ]
  let amb_page = cn_t_page(
    "{\"type\":\"paragraph\",\"text\":\"见 #L5-L8。\"}",
  )
  let amb_out = @document.normalize_whitelisted_bare_citations(amb_page, [
    "src/a.mbt#L5-L8", "src/b.mbt#L5-L8",
  ])
  assert_true(amb_out == amb_page, msg="ambiguous anchor untouched")
  let amb_report = @document.validate_rendered_citations(
    amb_out,
    cn_t_render_cited(amb_out, amb_pool),
    amb_pool,
    cn_t_resolver(),
  )
  assert_true(
    cn_t_leak_count(amb_report) > 0,
    msg="ambiguous bare anchor still caught by audit",
  )
}

///|
test "citation normalize: callout bare id normalized passes full citation audit" {
  let page = cn_t_page(
    "{\"type\":\"callout\",\"kind\":\"note\",\"text\":\"风险提示见 src/b.mbt#L3-L6。\",\"evidence_ids\":[\"src/a.mbt#L1-L5\"]}",
  )
  let pool = cn_t_pool()
  let before = @document.validate_rendered_citations(
    page,
    cn_t_render_cited(page, pool),
    pool,
    cn_t_resolver(),
  )
  assert_true(cn_t_leak_count(before) > 0, msg=before.render())
  let out = @document.normalize_whitelisted_bare_citations(page, [
    "src/a.mbt#L1-L5", "src/b.mbt#L3-L6",
  ])
  match out.blocks()[0] {
    @document.Block::Callout(c) => {
      assert_eq(c.text(), "风险提示见。")
      assert_eq(cn_t_ids(c.evidence_ids()), [
        "src/a.mbt#L1-L5", "src/b.mbt#L3-L6",
      ])
    }
    _ => abort("callout block must stay callout")
  }
  let after = @document.validate_rendered_citations(
    out,
    cn_t_render_cited(out, pool),
    pool,
    cn_t_resolver(),
  )
  assert_eq(cn_t_leak_count(after), 0, msg=after.render())
  assert_true(after.is_ok(), msg=after.render())
}
