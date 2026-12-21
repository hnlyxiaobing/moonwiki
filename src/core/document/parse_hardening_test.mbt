// Blackbox L0 regressions for the M1-core-document-001 G3 minor findings.
//
// These tests lock the four signed-off fixes:
//   1. block-level schema errors carry their block/field path;
//   2. `InvalidEvidenceId` distinguishes "empty" from "control characters";
//   3. the JSON reader accepts exactly 64 containers and rejects the 65th;
//   4. `page_id` is validated as a repository-relative path shape.

///|
/// Build `n` nested empty array pairs (`[[...]]`).
fn nested_array_pairs(n : Int32) -> String {
  let mut out = ""
  for _ in 0..<n {
    out = out + "["
  }
  for _ in 0..<n {
    out = out + "]"
  }
  out
}

///|
test "block schema errors carry the block and field path" {
  let bad_kind = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"paragraph\",\"text\":\"ok\"}," +
    "{\"type\":\"claim\",\"kind\":\"guess\",\"text\":\"x\",\"evidence_ids\":[]}]}"
  let kind_error = expect_parse_error(bad_kind)
  assert_true(
    kind_error.message().contains("claim kind"),
    msg=kind_error.message(),
  )
  assert_true(
    kind_error.message().contains("blocks[1].kind"),
    msg=kind_error.message(),
  )
  let bad_type = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"html\",\"text\":\"x\"}]}"
  let type_error = expect_parse_error(bad_type)
  assert_true(
    type_error.message().contains("unknown block type"),
    msg=type_error.message(),
  )
  assert_true(
    type_error.message().contains("blocks[0]"),
    msg=type_error.message(),
  )
}

///|
test "invalid evidence id distinguishes empty from control characters" {
  let empty = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"x\",\"evidence_ids\":[\"\"]}]}"
  let empty_error = expect_parse_error(empty)
  assert_true(
    empty_error.message().contains("evidence id"),
    msg=empty_error.message(),
  )
  assert_true(
    empty_error.message().contains("is empty"),
    msg=empty_error.message(),
  )
  assert_true(
    !empty_error.message().contains("control characters"),
    msg=empty_error.message(),
  )
  let control = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"x\",\"evidence_ids\":[\"ev\\u0001\"]}]}"
  let control_error = expect_parse_error(control)
  assert_true(
    control_error.message().contains("evidence id"),
    msg=control_error.message(),
  )
  assert_true(
    control_error.message().contains("control characters"),
    msg=control_error.message(),
  )
  assert_true(
    !control_error.message().contains("is empty"),
    msg=control_error.message(),
  )
}

///|
test "json reader accepts exactly 64 containers and rejects the 65th" {
  // root object plus 63 arrays (the `blocks` value is the outermost array) = 64.
  let at_limit = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":" +
    nested_array_pairs(63) +
    "}"
  let at_limit_error = expect_parse_error(at_limit)
  assert_true(
    !at_limit_error.message().contains("nesting depth"),
    msg=at_limit_error.message(),
  )
  assert_true(
    at_limit_error.message().contains("must be a JSON object"),
    msg=at_limit_error.message(),
  )
  // One more array pushes the total to 65 containers.
  let over_limit = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":" +
    nested_array_pairs(64) +
    "}"
  let over_limit_error = expect_parse_error(over_limit)
  assert_true(
    over_limit_error.message().contains("nesting depth"),
    msg=over_limit_error.message(),
  )
}

///|
test "page_id must have a repository-relative path shape" {
  let bad_ids : Array[String] = [
    "../escape", "a\\\\b", "/absolute", "a//b", "C:/drive",
  ]
  for bad in bad_ids {
    let json = "{\"schema_version\":1,\"page_id\":\"" +
      bad +
      "\",\"confidence\":\"high\",\"blocks\":[]}"
    let error = expect_parse_error(json)
    assert_true(
      error.message().contains("page_id"),
      msg=bad + " => " + error.message(),
    )
    assert_true(
      error.message().contains("path shape"),
      msg=bad + " => " + error.message(),
    )
  }
  let good = "{\"schema_version\":1,\"page_id\":\"modules/auth\",\"confidence\":\"high\",\"blocks\":[]}"
  match @document.PageIr::parse_json(good) {
    Ok(page) =>
      assert_true(page.page_id() == "modules/auth", msg="legal page id")
    Err(e) => assert_true(false, msg=e.message())
  }
}

// ---------------------------------------------------------------------------
// Malicious / malformed provider output (task-1 L4 fixtures)
//
// A provider response is untrusted data. These fixtures assert the document
// layer rejects malformed JSON, raw HTML bodies, unknown block types,
// restricted Mermaid directives and forged evidence ids before any of it can
// be rendered or published.
// ---------------------------------------------------------------------------

///|
test "malformed provider JSON is rejected before it can become a page" {
  let cases : Array[String] = [
    "{\"schema_version\":1,\"page_id\":", "not json at all", "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[]} trailing",
    "",
  ]
  for body in cases {
    let err = expect_parse_error(body)
    assert_true(
      err.message().length() > 0,
      msg="a rejected body always carries a diagnostic",
    )
  }
}

///|
test "raw HTML provider bodies are not accepted as page IR" {
  let html = "<!DOCTYPE html><html><body><script>alert(1)</script></body></html>"
  let err = expect_parse_error(html)
  assert_true(err.message().contains("JSON"), msg=err.message())
  // A structured HTML/script block type is not part of the strict IR schema.
  let html_block = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"html\",\"text\":\"<script>alert(1)</script>\"}]}"
  let block_err = expect_parse_error(html_block)
  assert_true(
    block_err.message().contains("unknown block type"),
    msg=block_err.message(),
  )
}

///|
test "control characters and empty ids in a provider IR are rejected" {
  let control_text = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"paragraph\",\"text\":\"ok\\u0001\"}]}"
  let text_err = expect_parse_error(control_text)
  assert_true(
    text_err.message().contains("single printable line"),
    msg=text_err.message(),
  )
  let control_id = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"x\",\"evidence_ids\":[\"ev\\u0001\"]}]}"
  let id_err = expect_parse_error(control_id)
  assert_true(
    id_err.message().contains("control characters"),
    msg=id_err.message(),
  )
}

///|
test "restricted Mermaid directives from a model are rejected" {
  let cases : Array[String] = [
    "pie ...", "gantt\n  title x", "flowchart TD\n  A --> B\n  click A \"javascript:alert(1)\"",
    "flowchart TD\n  A --> B\n  %%{init: {theme: dark}}%%", "flowchart TD\n  A[<script>alert(1)</script>]",
    "sequenceDiagram\n  A->>B: hi\n  href http://evil.example",
  ]
  for body in cases {
    match @document.parse_mermaid(body) {
      Ok(_) => assert_true(false, msg="must reject: " + body)
      Err(e) => assert_true(e.message().length() > 0, msg=e.message())
    }
  }
  // Contrast: the supported subset still parses.
  match @document.parse_mermaid("flowchart TD\n  A --> B") {
    Ok(_) => assert_true(true, msg="supported diagram accepted")
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "forged evidence ids are rejected by the evidence whitelist" {
  let page = ref_page([("fact", ["ev-forged"])])
  let report = @document.validate_references(page, ref_snapshot(5), [])
  assert_true(!report.is_ok(), msg="forged evidence id blocks the page")
  assert_true(
    ref_has_error(report, @document.UnknownEvidenceId),
    msg=report.render(),
  )
  // An evidence entry anchored on a path outside the snapshot is rejected too.
  let outside = match
    @model.Evidence::make(
      "ev-forged",
      fixture_path("src/not-in-snapshot.mbt"),
      1,
      2,
      "h-f0",
      "ex",
    ) {
    Ok(e) => e
    Err(e) => abort("fixture evidence: " + e.message())
  }
  let report2 = @document.validate_references(page, ref_snapshot(5), [outside])
  assert_true(!report2.is_ok(), msg="out-of-snapshot evidence blocks")
  assert_true(
    ref_has_error(report2, @document.EvidenceRejected),
    msg=report2.render(),
  )
}

///|
/// A strict PageIr body whose only defect is one Mermaid source the restricted
/// parser rejects (unsupported kind).
fn recovering_mermaid_json() -> String {
  "{\"schema_version\":1,\"page_id\":\"modules/p\",\"confidence\":\"high\",\"blocks\":[" +
  "{\"type\":\"heading\",\"level\":1,\"text\":\"P\"}," +
  "{\"type\":\"paragraph\",\"text\":\"正文\"}," +
  "{\"type\":\"mermaid\",\"source\":\"html TD\\n  A --> B\",\"evidence_ids\":[\"ev-1\"]}," +
  "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"事实\",\"evidence_ids\":[\"ev-1\"]}]}"
}

///|
test "recovering parse degrades one invalid Mermaid block and keeps its source" {
  // The strict entry point is unchanged: the same body stays rejected.
  let strict_error = expect_parse_error(recovering_mermaid_json())
  assert_true(
    strict_error.message().contains("mermaid"),
    msg=strict_error.message(),
  )
  let recovery = match
    @document.PageIr::parse_json_recovering(recovering_mermaid_json()) {
    Ok(value) => value
    Err(e) => abort("recovering parse failed: " + e.message())
  }
  assert_true(
    recovery.degraded_diagrams() == 1,
    msg="exactly one degraded diagram: " +
      recovery.degraded_diagrams().to_string(),
  )
  let page = recovery.page()
  assert_true(page.blocks().length() == 5, msg="callout + literal kept")
  let callout_text = match page.blocks()[2] {
    @document.Block::Callout(callout) => callout.text()
    _ => abort("degraded block must be a callout")
  }
  assert_true(
    callout_text.contains("Mermaid diagram omitted"),
    msg="callout explains the omission: " + callout_text,
  )
  assert_true(
    callout_text.contains("unsupported diagram kind"),
    msg="callout names the reason: " + callout_text,
  )
  let literal = match page.blocks()[3] {
    @document.Block::Code(code) => code
    _ => abort("degraded source must be preserved as a text block")
  }
  assert_true(literal.language() == "text", msg="literal block is plain text")
  assert_true(
    literal.text() == "html TD\n  A --> B",
    msg="original source preserved: " + literal.text(),
  )
  assert_true(
    literal.evidence_ids().length() == 1 && literal.evidence_ids()[0] == "ev-1",
    msg="original evidence ids preserved, nothing fabricated",
  )
  // The recovered page is still a strictly parseable IR with no Mermaid block.
  let serialized = page.to_json()
  let reparsed = match @document.PageIr::parse_json(serialized) {
    Ok(p) => p
    Err(e) => abort("recovered page must re-parse strictly: " + e.message())
  }
  assert_true(reparsed == page, msg="recovered page round-trips")
  for block in page.blocks() {
    match block {
      @document.Block::Mermaid(_) =>
        abort("no invalid Mermaid block may survive recovery")
      _ => ()
    }
  }
}

///|
test "recovering parse does not relax any other strictness rule" {
  let unknown_field = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"paragraph\",\"text\":\"ok\",\"extra\":true}]}"
  match @document.PageIr::parse_json_recovering(unknown_field) {
    Ok(_) => abort("unknown block fields must stay rejected")
    Err(e) =>
      assert_true(e.message().contains("unknown field"), msg=e.message())
  }
  let bad_level = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"heading\",\"level\":7,\"text\":\"x\"}]}"
  match @document.PageIr::parse_json_recovering(bad_level) {
    Ok(_) => abort("out-of-range heading levels must stay rejected")
    Err(e) => assert_true(e.message().contains("1..=6"), msg=e.message())
  }
  // A legal page parses identically through both entry points.
  let legal = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"mermaid\",\"source\":\"flowchart TD\\n  A --> B\",\"evidence_ids\":[\"ev-1\"]}]}"
  let recovery = match @document.PageIr::parse_json_recovering(legal) {
    Ok(value) => value
    Err(e) => abort("legal page must recover cleanly: " + e.message())
  }
  assert_true(recovery.degraded_diagrams() == 0, msg="no degradation")
  match @document.PageIr::parse_json(legal) {
    Ok(strict) => assert_true(strict == recovery.page(), msg="same page")
    Err(e) => abort("strict parse failed on a legal page: " + e.message())
  }
}

///|
/// ADR-024: strict parse still rejects paragraph with evidence_ids, while the
/// recovering parse normalizes exactly that shape into a fact claim.
test "recovering parse normalizes paragraph evidence_ids to a fact claim" {
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"paragraph\",\"text\":\"正文\",\"evidence_ids\":[\"ev-1\",\"ev-2\"]}," +
    "{\"type\":\"paragraph\",\"text\":\"纯文本\"}]}"
  let strict_error = expect_parse_error(json)
  assert_true(
    strict_error.message().contains("unknown field"),
    msg=strict_error.message(),
  )
  let recovery = match @document.PageIr::parse_json_recovering(json) {
    Ok(value) => value
    Err(e) => abort("recovering parse must normalize: " + e.message())
  }
  assert_true(
    recovery.normalized_paragraphs() == 1,
    msg="one normalized paragraph: " +
      recovery.normalized_paragraphs().to_string(),
  )
  assert_true(recovery.degraded_diagrams() == 0, msg="no degraded diagram")
  let page = recovery.page()
  assert_true(page.blocks().length() == 2, msg="block count preserved")
  match page.blocks()[0] {
    @document.Block::Claim(claim) => {
      assert_true(
        claim.kind() == @document.ClaimKind::Fact,
        msg="normalized paragraph becomes a fact claim",
      )
      assert_true(claim.text() == "正文", msg="text preserved")
      assert_true(
        claim.evidence_ids().length() == 2 &&
        claim.evidence_ids()[0] == "ev-1" &&
        claim.evidence_ids()[1] == "ev-2",
        msg="evidence ids preserved in order",
      )
    }
    _ => abort("normalized paragraph must be a claim")
  }
  match page.blocks()[1] {
    @document.Block::Paragraph(paragraph) =>
      assert_true(paragraph.text() == "纯文本", msg="plain paragraph kept")
    _ => abort("second block remains a paragraph")
  }
  let serialized = page.to_json()
  let reparsed = match @document.PageIr::parse_json(serialized) {
    Ok(value) => value
    Err(e) => abort("normalized page must re-parse strictly: " + e.message())
  }
  assert_true(reparsed == page, msg="normalized page round-trips strictly")
}

///|
/// ADR-024: only the exact valid non-empty evidence_ids shape is normalized;
/// empty/malformed ids, other extra fields, other blocks and non-empty other
/// unknowns stay rejected.
test "recovering paragraph normalization is bounded" {
  let rejected : Array[String] = [
    "{\"type\":\"paragraph\",\"text\":\"x\",\"evidence_ids\":[]}", "{\"type\":\"paragraph\",\"text\":\"x\",\"evidence_ids\":[1]}",
    "{\"type\":\"paragraph\",\"text\":\"x\",\"evidence_ids\":[\"\"]}", "{\"type\":\"paragraph\",\"text\":\"x\",\"evidence_ids\":[\"ev-1\"],\"raw\":true}",
    "{\"type\":\"heading\",\"level\":1,\"text\":\"H\",\"evidence_ids\":[\"ev-1\"]}",
    "{\"type\":\"toc\",\"evidence_ids\":[\"ev-1\"]}",
  ]
  for block in rejected {
    let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
      block +
      "]}"
    match @document.PageIr::parse_json_recovering(json) {
      Ok(_) => abort("must stay rejected: " + block)
      Err(_) => ()
    }
  }
  // A legal paragraph passes through both entry points without normalization.
  let plain = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"paragraph\",\"text\":\"ok\"}]}"
  let recovery = match @document.PageIr::parse_json_recovering(plain) {
    Ok(value) => value
    Err(e) => abort("legal paragraph must pass: " + e.message())
  }
  assert_true(
    recovery.normalized_paragraphs() == 0 && recovery.degraded_diagrams() == 0,
    msg="no recovery needed for a legal paragraph",
  )
  // Degraded Mermaid and normalized paragraph counters are independent.
  let both = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"paragraph\",\"text\":\"正文\",\"evidence_ids\":[\"ev-1\"]}," +
    "{\"type\":\"mermaid\",\"source\":\"html TD\\n  A --> B\",\"evidence_ids\":[\"ev-1\"]}]}"
  let mixed = match @document.PageIr::parse_json_recovering(both) {
    Ok(value) => value
    Err(e) => abort("mixed recovery must succeed: " + e.message())
  }
  assert_true(mixed.normalized_paragraphs() == 1, msg="one normalized")
  assert_true(mixed.degraded_diagrams() == 1, msg="one degraded diagram")
}

///|
/// ADR-024: parse diagnostics are stable and never echo model-supplied text.
test "DocumentError diagnostic_code is safe and field-scoped" {
  let paragraph_ids = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"paragraph\",\"text\":\"x\",\"evidence_ids\":[\"ev-1\"]}]}"
  let e = expect_parse_error(paragraph_ids)
  assert_true(
    e.diagnostic_code() == "unknown-field:evidence_ids",
    msg="diagnostic names the known schema field: " + e.diagnostic_code(),
  )
  let arbitrary = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"paragraph\",\"text\":\"x\",\"model-arbitrary-key-123\":true}]}"
  let unknown = expect_parse_error(arbitrary)
  let code = unknown.diagnostic_code()
  assert_true(
    code == "unknown-field",
    msg="unknown field stays generic: " + code,
  )
  assert_true(
    !code.contains("model-arbitrary-key-123"),
    msg="diagnostic never echoes arbitrary model keys",
  )
  let missing = "{\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[]}"
  let missing_error = expect_parse_error(missing)
  assert_true(
    missing_error.diagnostic_code() == "missing-field:schema_version",
    msg=missing_error.diagnostic_code(),
  )
}
