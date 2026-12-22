// Blackbox L0 tests for the hybrid slot registry, strict slot parser and
// PageIr merger (ADR-033 Phase 3).

///|
/// Build one slot response JSON with a single slot value.
fn st_response(slot_id : String, value_json : String) -> String {
  "{\"" + slot_id + "\":" + value_json + "}"
}

///|
/// Parse one response for Module requested slot one and return its fallback
/// reason (`None` when accepted).
fn st_reason(
  response : String,
  whitelist : Array[String],
  paths : Array[String],
) -> String? {
  let result = @facts.parse_slot_response(
    response,
    @document.DocKind::Module,
    "zh",
    "packages/alpha",
    whitelist,
    paths,
    ["module.responsibilities"],
  )
  if result.global_reason is Some(reason) {
    return Some(reason)
  }
  if result.reasons.length() > 0 {
    return Some(result.reasons[0])
  }
  match result.fallback_slot_ids {
    [] => None
    _ => Some("fallback")
  }
}

///|
test "slot registry covers converged DocKinds only with existing block types" {
  let module_slots = @facts.slots_for_doc_kind(@document.DocKind::Module, "zh")
  assert_true(module_slots.length() == 6, msg="module slots")
  let mut i = 0
  while i < module_slots.length() {
    let spec = module_slots[i]
    assert_true(spec.section_index == i, msg="section index order")
    assert_true(spec.token_budget >= 128, msg="budget derived")
    assert_true(spec.max_blocks == 4, msg="max blocks")
    assert_true(spec.requires_evidence, msg="requires evidence")
    let mut bi = 0
    while bi < spec.allowed_block_types.length() {
      let t = spec.allowed_block_types[bi]
      assert_true(
        @document.page_ir_block_allowed_fields(t) is Some(_),
        msg="existing block type only: " + t,
      )
      assert_true(
        t == "claim" || t == "paragraph" || t == "callout" || t == "list",
        msg=t,
      )
      bi = bi + 1
    }
    i = i + 1
  }
  assert_true(
    @facts.slots_for_doc_kind(@document.DocKind::Architecture, "en").length() ==
    4,
    msg="architecture slots",
  )
  assert_true(
    @facts.slots_for_doc_kind(@document.DocKind::Overview, "zh").length() == 3,
    msg="overview slots",
  )
  assert_true(
    @facts.slots_for_doc_kind(@document.DocKind::Flow, "zh").length() == 3,
    msg="flow slots",
  )
  assert_true(
    @facts.slots_for_doc_kind(@document.DocKind::Config, "zh").length() == 3,
    msg="config slots",
  )
  assert_true(
    @facts.slots_for_doc_kind(@document.DocKind::Ops, "zh").length() == 3,
    msg="ops slots",
  )
  assert_true(
    @facts.slots_for_doc_kind(@document.DocKind::Index, "zh").length() == 1,
    msg="index slots",
  )
  assert_true(
    @facts.slots_for_doc_kind(@document.DocKind::Api, "zh").length() == 0,
    msg="api stays llm",
  )
  assert_true(
    @facts.slots_for_doc_kind(@document.DocKind::Layer, "zh").length() == 0,
    msg="layer stays llm",
  )
}

///|
test "slot response accepts valid evidence-backed blocks and ignores unknown keys" {
  let id = "packages/alpha/src/a1.mbt#L1-9"
  let response = "{\"module.responsibilities\":[" +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"该模块提供确定性输入处理。\",\"evidence_ids\":[\"" +
    id +
    "\"]}," +
    "{\"type\":\"paragraph\",\"text\":\"补充说明。\"}," +
    "{\"type\":\"callout\",\"kind\":\"note\",\"text\":\"注意保持证据引用。\",\"evidence_ids\":[\"" +
    id +
    "\"]}," +
    "{\"type\":\"list\",\"ordered\":false,\"items\":[\"条目一\",\"条目二\"],\"evidence_ids\":[\"" +
    id +
    "\"]}" +
    "],\"extra.key\":[]}"
  let result = @facts.parse_slot_response(
    response,
    @document.DocKind::Module,
    "zh",
    "packages/alpha",
    [id],
    ["packages/alpha/src/a1.mbt"],
    ["module.responsibilities"],
  )
  assert_true(result.global_reason is None, msg="no global error")
  assert_true(result.accepted_slot_ids.length() == 1, msg="one accepted slot")
  assert_true(
    result.accepted_slot_ids[0] == "module.responsibilities",
    msg="slot id",
  )
  assert_true(result.accepted_blocks[0].length() == 4, msg="four blocks")
  assert_true(result.fallback_slot_ids.length() == 0, msg="no fallback")
  assert_true(result.unknown_keys.length() == 1, msg="unknown key recorded")
  assert_true(result.unknown_keys[0] == "extra.key", msg="unknown key name")
}

///|
test "slot response rejects forbidden shapes and self-made evidence per slot" {
  let id = "packages/alpha/src/a1.mbt#L1-9"
  let wl = [id]
  let paths = ["packages/alpha/src/a1.mbt"]
  let claim = fn(text : String, ids_json : String) {
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"" +
    text +
    "\",\"evidence_ids\":" +
    ids_json +
    "}"
  }
  let cases : Array[(String, String)] = [
    (
      st_response(
        "module.responsibilities",
        "[" + claim("有效陈述。", "[\"" + id + "\"]") + "]",
      ),
      "",
    ),
    (
      st_response(
        "module.responsibilities",
        "[" + claim("无证据。", "[]") + "]",
      ),
      "missing-evidence",
    ),
    (
      st_response(
        "module.responsibilities",
        "[" + claim("自造证据。", "[\"forged#L1-1\"]") + "]",
      ),
      "invalid-evidence-id",
    ),
    (
      st_response(
        "module.responsibilities", "[{\"type\":\"paragraph\",\"text\":\"含 <b>HTML</b> 标签\"}]",
      ),
      "forbidden-shape",
    ),
    (
      st_response(
        "module.responsibilities", "[{\"type\":\"paragraph\",\"text\":\"见 [链接](https://example.com) 说明\"}]",
      ),
      "forbidden-shape",
    ),
    (
      st_response(
        "module.responsibilities",
        "[" +
        claim("裸路径 src/a.mbt#L1-L2 出现。", "[\"" + id + "\"]") +
        "]",
      ),
      "forbidden-shape",
    ),
    (
      st_response(
        "module.responsibilities", "[{\"type\":\"paragraph\",\"text\":\"页面 packages/alpha 的说明。\"}]",
      ),
      "forbidden-shape",
    ),
    (
      st_response(
        "module.responsibilities", "[{\"type\":\"paragraph\",\"text\":\"待补充：这里没有内容。\"}]",
      ),
      "forbidden-shape",
    ),
    (
      st_response(
        "module.responsibilities", "[{\"type\":\"heading\",\"level\":3,\"text\":\"小标题\"}]",
      ),
      "block-type-not-allowed",
    ),
    (
      st_response(
        "module.responsibilities", "[{\"type\":\"paragraph\",\"text\":\"越界字段\",\"extra\":1}]",
      ),
      "invalid-block",
    ),
    (
      st_response(
        "module.responsibilities", "[{\"type\":\"callout\",\"kind\":\"note\",\"text\":\"无证据提示\",\"evidence_ids\":[]}]",
      ),
      "missing-evidence",
    ),
    ("[{\"type\":\"paragraph\",\"text\":\"顶层不是对象\"}]", "bad-schema"),
    ("not-json", "malformed-json"),
  ]
  let mut i = 0
  while i < cases.length() {
    let response = cases[i].0
    let expected = cases[i].1
    let reason = st_reason(response, wl, paths)
    if expected == "" {
      assert_true(reason is None, msg="valid slot accepted")
    } else {
      match reason {
        Some(actual) =>
          assert_true(
            actual == expected,
            msg="expected " + expected + " got " + actual,
          )
        None => abort("expected rejection " + expected)
      }
    }
    i = i + 1
  }
}

///|
test "slot merger inserts accepted blocks into the mapped section preserving anchor diagram" {
  let items = dt_rich_items()
  let facts = @facts.build_page_facts(
    @facts.PageFactsInput::make(
      "architecture/architecture",
      "packages/alpha",
      @document.DocKind::Architecture,
      "zh",
      items,
      dt_rich_graph(),
    ),
  )
  let id = match items[0].evidence_id() {
    value => value
  }
  let response = "{\"architecture.overview\":[" +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"架构概览叙述槽位内容。\",\"evidence_ids\":[\"" +
    id +
    "\"]}" +
    "]}"
  let parsed = @facts.parse_slot_response(
    response,
    @document.DocKind::Architecture,
    "zh",
    "architecture/architecture",
    [id],
    ["packages/alpha/moon.pkg"],
    ["architecture.overview"],
  )
  assert_true(parsed.accepted_slot_ids.length() == 1, msg="overview accepted")
  let merged = match
    @facts.merge_hybrid_page(
      facts,
      "zh",
      parsed.accepted_slot_ids,
      parsed.accepted_blocks,
    ) {
    Ok(ir) => ir
    Err(reason) => abort("merge failed: " + reason)
  }
  let parsed_back = match @document.PageIr::parse_json(merged.to_json()) {
    Ok(ir) => ir
    Err(e) => abort("merged IR strict parse failed: " + e.message())
  }
  assert_true(parsed_back == merged, msg="merged JSON roundtrip")
  let blocks = merged.blocks()
  let mut in_overview = false
  let mut saw_mermaid = false
  let mut claim_after_mermaid = false
  let mut heading_count = 0
  let mut i = 0
  while i < blocks.length() {
    match blocks[i] {
      @document.Block::Heading(h) =>
        if h.level() == 2 {
          heading_count = heading_count + 1
          in_overview = h.text() == "架构概览"
          if in_overview {
            saw_mermaid = false
          }
        }
      @document.Block::Mermaid(_) =>
        if in_overview {
          assert_true(!claim_after_mermaid, msg="diagram before slots")
          saw_mermaid = true
        }
      @document.Block::Claim(c) =>
        if in_overview && c.text() == "架构概览叙述槽位内容。" {
          assert_true(
            saw_mermaid,
            msg="anchor diagram preserved before slot blocks",
          )
          claim_after_mermaid = true
        }
      _ => ()
    }
    i = i + 1
  }
  assert_true(heading_count == 4, msg="exact required section count")
  assert_true(
    claim_after_mermaid,
    msg="slot block merged into architecture overview",
  )
}
