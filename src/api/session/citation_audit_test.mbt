// L0 tests for the ADR-010 §B Markdown refusal and §F rendered-citation
// audit accessors (additive api:session surface). Offline and deterministic.

///|
fn ca_base_options() -> @session.GenerateOptions {
  let source = match @spi.Source::make_local("/tmp/repo", "") {
    Ok(s) => s
    Err(e) => abort("ca source: " + e.message())
  }
  let policy = match @spi.InventoryPolicy::make([], [], 100, 1_000_000) {
    Ok(p) => p
    Err(e) => abort("ca policy: " + e.message())
  }
  @session.GenerateOptions::default(
    "run-ca", source, policy, "model-x", "openai-compatible", "en", "2026-01-01T00:00:00Z",
  )
}

///|
fn ca_dump(lines : Array[String]) -> String {
  let mut out = ""
  for line in lines {
    out = out + line + " | "
  }
  out
}

///|
fn ca_evidence(
  id : String,
  path : String,
  start : Int32,
  end : Int32,
) -> @model.Evidence {
  let repo_path = match @model.RepoPath::parse(path) {
    Ok(p) => p
    Err(e) => abort("ca path: " + e.message())
  }
  match
    @model.Evidence::make(id, repo_path, start, end, "hash-" + id, "ex-" + id) {
    Ok(e) => e
    Err(e) => abort("ca evidence: " + e.message())
  }
}

///|
/// Five cited evidence items in page scope; `include_extra` adds a sixth pool
/// source the IR never cites (forged-citation fixture).
fn ca_pool(include_extra : Bool) -> Array[@model.Evidence] {
  let pool : Array[@model.Evidence] = [
    ca_evidence("packages/a/a1.mbt#L1-L1", "packages/a/a1.mbt", 1, 1),
    ca_evidence("packages/a/a2.mbt#L1-L1", "packages/a/a2.mbt", 1, 1),
    ca_evidence("packages/a/a3.mbt#L1-L1", "packages/a/a3.mbt", 1, 1),
    ca_evidence("packages/a/a4.mbt#L1-L1", "packages/a/a4.mbt", 1, 1),
    ca_evidence("packages/a/a5.mbt#L1-L1", "packages/a/a5.mbt", 1, 1),
  ]
  if include_extra {
    pool.push(ca_evidence("packages/a/a6.mbt#L1-L1", "packages/a/a6.mbt", 1, 1))
  }
  pool
}

///|
/// A page IR citing every evidence-bearing block kind the audit locates.
fn ca_page_json() -> String {
  "{\"schema_version\":1,\"page_id\":\"packages/a\",\"confidence\":\"high\",\"blocks\":[" +
  "{\"type\":\"heading\",\"level\":1,\"text\":\"Module A\"}," +
  "{\"type\":\"heading\",\"level\":2,\"text\":\"定位与职责\"}," +
  "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"事实一\",\"evidence_ids\":[\"packages/a/a1.mbt#L1-L1\"]}," +
  "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"事实二\",\"evidence_ids\":[\"packages/a/a2.mbt#L1-L1\"]}," +
  "{\"type\":\"code\",\"language\":\"moonbit\",\"text\":\"pub fn a() -> Int { 1 }\",\"evidence_ids\":[\"packages/a/a3.mbt#L1-L1\"]}," +
  "{\"type\":\"table\",\"headers\":[\"列\"],\"rows\":[[\"值\"]],\"evidence_ids\":[\"packages/a/a4.mbt#L1-L1\"]}," +
  "{\"type\":\"list\",\"ordered\":false,\"items\":[\"项\"],\"evidence_ids\":[\"packages/a/a5.mbt#L1-L1\"]}" +
  "]}"
}

///|
/// Rendered frontmatter block; the audit ignores it but resolver inference has
/// to skip it exactly like the audit does.
fn ca_frontmatter() -> String {
  "---\n" +
  "title: \"Module A\"\n" +
  "slug: \"modules/packages/a\"\n" +
  "order: 1\n" +
  "generated_at: \"2026-01-01T00:00:00Z\"\n" +
  "commit: \"local\"\n" +
  "model: \"model-x\"\n" +
  "language: \"en\"\n" +
  "confidence: \"high\"\n" +
  "sources:\n" +
  "  - \"packages/a/a1.mbt\"\n" +
  "---\n"
}

///|
fn ca_parse_page() -> @document.PageIr {
  match @document.PageIr::parse_json(ca_page_json()) {
    Ok(p) => p
    Err(e) => abort("ca page: " + e.message())
  }
}

///|
fn ca_resolver(mode : @document.SourceLinkMode) -> @document.LinkResolver {
  match @document.LinkResolver::make(mode, relative_prefix="../../../../") {
    Ok(r) => r
    Err(e) => abort("ca resolver: " + e.message())
  }
}

///|
/// Render the fixture page (frontmatter + cited body) with `mode`.
fn ca_render(
  pool : Array[@model.Evidence],
  mode : @document.SourceLinkMode,
) -> String {
  let page = ca_parse_page()
  let resolver = ca_resolver(mode)
  let body = match page.render_body_with_citations(resolver, pool) {
    Ok(b) => b
    Err(e) => abort("ca render: " + e.message())
  }
  ca_frontmatter() + "\n" + body
}

///|
/// Run the accessor for the nested module page `modules/packages/a/a.md` under
/// a one-segment `--out` root (`../../../../` relative prefix).
fn ca_errors(
  markdown : String,
  ir_json : String,
  pool : Array[@model.Evidence],
) -> Array[String] {
  @session.rendered_citation_errors_for_page(
    "modules/packages/a/a.md", markdown, ir_json, pool, 1, 3,
  )
}

///|
fn ca_cite_1() -> String {
  "[packages/a/a1.mbt:L1-L1](../../../../packages/a/a1.mbt#L1-L1)"
}

///|
/// Every canonical relative citation token the fixture page renders.
fn ca_citation_tokens() -> Array[String] {
  [
    "[packages/a/a1.mbt:L1-L1](../../../../packages/a/a1.mbt#L1-L1)", "[packages/a/a2.mbt:L1-L1](../../../../packages/a/a2.mbt#L1-L1)",
    "[packages/a/a3.mbt:L1-L1](../../../../packages/a/a3.mbt#L1-L1)", "[packages/a/a4.mbt:L1-L1](../../../../packages/a/a4.mbt#L1-L1)",
    "[packages/a/a5.mbt:L1-L1](../../../../packages/a/a5.mbt#L1-L1)",
  ]
}

///|
fn ca_all_prefix(errors : Array[String], prefix : String) -> Bool {
  if errors.length() == 0 {
    return false
  }
  for error in errors {
    if !error.has_prefix(prefix) {
      return false
    }
  }
  true
}

///|
test "ADR-010 B: with_output_format rejects markdown and keeps json" {
  let base = ca_base_options()
  assert_true(
    base.output_format == @session.OutputFormat::PageJson,
    msg="default is PageJson",
  )
  let json = match @session.with_output_format(base, "json") {
    Ok(o) => o
    Err(e) => abort("json: " + e.message())
  }
  assert_true(
    json.output_format == @session.OutputFormat::PageJson,
    msg="json parses to PageJson",
  )
  match @session.with_output_format(base, "markdown") {
    Err(@session.SessionError::InvalidInput(msg)) => {
      assert_true(
        msg.contains("Markdown 仅作为 PageJson 的渲染产物存在"),
        msg="refusal states Markdown is only a PageJson rendering product: " +
          msg,
      )
      assert_true(
        msg.contains("--output-format json"),
        msg="refusal points at the default json flag: " + msg,
      )
    }
    Ok(_) => abort("markdown must be rejected")
    Err(other) => abort("expected InvalidInput, got " + other.kind())
  }
  match @session.with_output_format(base, "yaml") {
    Err(@session.SessionError::InvalidInput(msg)) =>
      assert_true(
        msg.contains("output format must be json or markdown"),
        msg="unknown format keeps the core diagnostic: " + msg,
      )
    Ok(_) => abort("unknown format must be rejected")
    Err(other) => abort("expected InvalidInput, got " + other.kind())
  }
}

///|
test "ADR-010 F: citation validation codes map to the citation category" {
  let codes : Array[(@document.ValidationCode, String)] = [
    (@document.ValidationCode::CitationMissing, "citation_missing"),
    (@document.ValidationCode::CitationLineMissing, "citation_line_missing"),
    (@document.ValidationCode::CitationMismatch, "citation_mismatch"),
    (@document.ValidationCode::CitationIdLeaked, "citation_id_leaked"),
  ]
  for (code, spelling) in codes {
    let issue = @document.ValidationIssue::make(
      code,
      "markdown:test",
      "detail for " + spelling,
    )
    let merged = @document.ValidationReport::make([issue], [])
    let report : @session.ValidateReport = {
      run_id: "run-category",
      merged,
      page_results: [],
      is_ok: false,
      unverified: false,
    }
    let messages = @session.validation_error_messages(report)
    assert_true(
      messages.length() == 1,
      msg=spelling + " yields one diagnostic: " + ca_dump(messages),
    )
    assert_true(
      messages[0] == "citation: detail for " + spelling,
      msg=spelling + " maps to the citation category: " + messages[0],
    )
  }
}

///|
test "ADR-010 F: rendered_citation_errors_for_page accepts clean relative and none pages" {
  let pool = ca_pool(false)
  let ir = ca_page_json()
  let relative = ca_render(pool, @document.SourceLinkMode::Relative)
  assert_true(
    relative.contains(ca_cite_1()),
    msg="relative page renders the resolver citation: " + relative,
  )
  let rel_errors = ca_errors(relative, ir, pool)
  assert_true(
    rel_errors.length() == 0,
    msg="clean relative page is accepted: " + ca_dump(rel_errors),
  )
  let none = ca_render(pool, @document.SourceLinkMode::NoLinks)
  assert_true(!none.contains("]("), msg="none page has no markdown links")
  assert_true(
    none.contains("packages/a/a1.mbt:L1-L1"),
    msg="none page keeps the bare path:Lx-Ly label: " + none,
  )
  let none_errors = ca_errors(none, ir, pool)
  assert_true(
    none_errors.length() == 0,
    msg="clean none page is accepted (resolver inferred as none): " +
      ca_dump(none_errors),
  )
}

///|
/// A page whose code block carries a literal triple-backtick line and a
/// citation-shaped link inside that fence. The renderer lengthens the fence to
/// four backticks; resolver inference must skip the whole fence (not toggle on
/// the literal triple-backtick line) and infer `none` from the page's bare
/// labels, otherwise a clean none-mode page would be audited as relative.
fn ca_fence_page_json() -> String {
  "{\"schema_version\":1,\"page_id\":\"packages/a\",\"confidence\":\"high\",\"blocks\":[" +
  "{\"type\":\"heading\",\"level\":1,\"text\":\"Module A\"}," +
  "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"事实一\",\"evidence_ids\":[\"packages/a/a1.mbt#L1-L1\"]}," +
  "{\"type\":\"code\",\"language\":\"moonbit\",\"text\":\"let x = 1\\n```\\n[packages/a/a1.mbt:L1-L1](../../../../packages/a/a1.mbt#L1-L1)\\nquoted\",\"evidence_ids\":[]}" +
  "]}"
}

///|
test "ADR-010 F: resolver inference ignores four-backtick fences containing literal triple backticks" {
  let pool : Array[@model.Evidence] = [
    ca_evidence("packages/a/a1.mbt#L1-L1", "packages/a/a1.mbt", 1, 1),
  ]
  let ir = ca_fence_page_json()
  let page = match @document.PageIr::parse_json(ir) {
    Ok(p) => p
    Err(e) => abort("ca fence page: " + e.message())
  }
  let resolver = ca_resolver(@document.SourceLinkMode::NoLinks)
  let body = match page.render_body_with_citations(resolver, pool) {
    Ok(b) => b
    Err(e) => abort("ca fence render: " + e.message())
  }
  let markdown = ca_frontmatter() + "\n" + body
  // The renderer must have lengthened the fence, and the fenced link must be
  // present literally inside it.
  assert_true(
    markdown.contains("````moonbit"),
    msg="four-backtick fence: " + markdown,
  )
  assert_true(
    markdown.contains(
      "[packages/a/a1.mbt:L1-L1](../../../../packages/a/a1.mbt#L1-L1)",
    ),
    msg="fenced literal citation link: " + markdown,
  )
  let errors = ca_errors(markdown, ir, pool)
  assert_true(
    errors.length() == 0,
    msg="fenced literal link must not flip inference to relative: " +
      ca_dump(errors) +
      " markdown=" +
      markdown,
  )
}

///|
test "ADR-010 F: rendered_citation_errors_for_page reports every tamper shape" {
  let pool = ca_pool(false)
  let ir = ca_page_json()
  let relative = ca_render(pool, @document.SourceLinkMode::Relative)
  // (a) label line range changed, href stays the allowlisted anchor.
  let bad_label = relative.replace_all(
    old=ca_cite_1(),
    new="[packages/a/a1.mbt:L9-L9](../../../../packages/a/a1.mbt#L1-L1)",
  )
  assert_true(bad_label != relative, msg="label tamper applied")
  let label_errors = ca_errors(bad_label, ir, pool)
  assert_true(
    ca_all_prefix(label_errors, "citation_mismatch at "),
    msg="label line-range tamper is a mismatch: " + ca_dump(label_errors),
  )
  // (b) label and href line ranges are inconsistent (wrong anchor).
  let bad_anchor = relative.replace_all(
    old=ca_cite_1(),
    new="[packages/a/a1.mbt:L1-L1](../../../../packages/a/a1.mbt#L9-L9)",
  )
  let anchor_errors = ca_errors(bad_anchor, ir, pool)
  assert_true(
    ca_all_prefix(anchor_errors, "citation_mismatch at "),
    msg="anchor tamper is a mismatch: " + ca_dump(anchor_errors),
  )
  // (b2) href anchor replaced by a remote URL: the CLI cannot rebuild a
  // remote resolver, so the audit fails closed as a mismatch.
  let remote = relative.replace_all(
    old=ca_cite_1(),
    new="[packages/a/a1.mbt:L1-L1](https://github.com/example/repo/abc123/packages/a/a1.mbt#L1-L1)",
  )
  let remote_errors = ca_errors(remote, ir, pool)
  assert_true(
    ca_all_prefix(remote_errors, "citation_mismatch at "),
    msg="remote link fails closed under relative inference: " +
      ca_dump(remote_errors),
  )
  // (c) the claim's inline citation is deleted while header/section/other
  // citations stay valid: per-block visibility reports the missing source.
  let claim_removed = relative.replace_all(
    old="事实一" + ca_cite_1(),
    new="事实一",
  )
  assert_true(claim_removed != relative, msg="claim citation removed")
  let claim_errors = ca_errors(claim_removed, ir, pool)
  assert_true(
    claim_errors.length() == 1 &&
    claim_errors[0].has_prefix("citation_missing at blocks[2].evidence_ids[0]:"),
    msg="deleted claim citation is citation_missing: " + ca_dump(claim_errors),
  )
  // (c2) every citation token is removed: every evidence-bearing block is
  // missing its visible source.
  let mut stripped = relative
  for token in ca_citation_tokens() {
    stripped = stripped.replace_all(old=token, new="")
  }
  let stripped_errors = ca_errors(stripped, ir, pool)
  assert_true(
    stripped_errors.length() == 5 &&
    ca_all_prefix(stripped_errors, "citation_missing at "),
    msg="all citations removed => 5 missing blocks: " + ca_dump(stripped_errors),
  )
  // (d) a bare evidence id leaks into prose outside fences/links.
  let leaked = relative + "\n\nleaked packages/a/a1.mbt#L1-L1 here\n"
  let leak_errors = ca_errors(leaked, ir, pool)
  assert_true(
    leak_errors.length() == 1 &&
    leak_errors[0].has_prefix(
      "citation_id_leaked at markdown:leak[packages/a/a1.mbt#L1-L1]:",
    ),
    msg="bare evidence id is a leak: " + ca_dump(leak_errors),
  )
  // (e) forged citation: pool source not cited by the IR, but href matches
  // the resolver shape.
  let pool_extra = ca_pool(true)
  let forged = relative +
    "\n\n[packages/a/a6.mbt:L1-L1](../../../../packages/a/a6.mbt#L1-L1)\n"
  let forged_errors = ca_errors(forged, ir, pool_extra)
  assert_true(
    forged_errors.length() == 1 &&
    forged_errors[0].has_prefix(
      "citation_mismatch at markdown:citation[packages/a/a6.mbt:L1-L1]:",
    ) &&
    forged_errors[0].contains("not cited by the page IR"),
    msg="forged pool-but-uncited citation is a mismatch: " +
      ca_dump(forged_errors),
  )
  // (f) none-mode page with a tampered line range is still a mismatch.
  let none = ca_render(pool, @document.SourceLinkMode::NoLinks)
  let none_bad = none.replace_all(
    old="packages/a/a1.mbt:L1-L1",
    new="packages/a/a1.mbt:L9-L9",
  )
  let none_errors = ca_errors(none_bad, ir, pool)
  assert_true(
    ca_all_prefix(none_errors, "citation_mismatch at "),
    msg="none-mode line range tamper is a mismatch: " + ca_dump(none_errors),
  )
  // An unparseable IR sidecar is left to the unverified/contract paths.
  assert_true(
    ca_errors(relative, "{ not json", pool).length() == 0,
    msg="unparseable IR returns no citation errors",
  )
  // A page without any citation token infers relative and, with no IR
  // citation, is clean.
  let empty_ir = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"heading\",\"level\":1,\"text\":\"P\"}]}"
  let empty_md = ca_frontmatter() + "\n# P\n\nbody\n"
  assert_true(
    ca_errors(empty_md, empty_ir, pool).length() == 0,
    msg="no citation tokens with no IR citations is clean",
  )
}
