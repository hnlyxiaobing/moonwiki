///|
pub const SLOT_SCHEMA_VERSION : Int32 = 1

///|
pub const SLOT_PROTOCOL_VERSION : String = "slot-blocks@1"

///|
#derive(Eq, Debug)
pub(all) struct SlotSpec {
  slot_id : String
  section_index : Int32
  allowed_block_types : Array[String]
  token_budget : Int32
  max_blocks : Int32
  requires_evidence : Bool
}

///|
pub fn slot_allowed_block_types() -> Array[String] {
  ["claim", "paragraph", "callout", "list"]
}

///|
pub const SLOT_MAX_BLOCKS : Int32 = 4

///|
fn slot_make(
  slot_id : String,
  section_index : Int32,
  budget : Int32,
) -> SlotSpec {
  SlotSpec::{
    slot_id,
    section_index,
    allowed_block_types: slot_allowed_block_types(),
    token_budget: budget,
    max_blocks: SLOT_MAX_BLOCKS,
    requires_evidence: true,
  }
}

///|
fn slot_budget(
  doc_kind : @document.DocKind,
  language : String,
  count : Int32,
) -> Int32 {
  let contract = @document.page_contract_output_tokens(doc_kind, language)
  let base = if contract > 0 {
    contract
  } else {
    @document.page_output_base_tokens(doc_kind)
  }
  let share = if count > 0 { base / count } else { base }
  if share < 128 {
    128
  } else if share > 768 {
    768
  } else {
    share
  }
}

///|
fn slot_push_all(out : Array[String], values : Array[String]) -> Unit {
  let mut i = 0
  while i < values.length() {
    out.push(values[i])
    i = i + 1
  }
}

///|
pub fn slots_for_doc_kind(
  doc_kind : @document.DocKind,
  language : String,
) -> Array[SlotSpec] {
  let ids : Array[String] = []
  match doc_kind {
    @document.DocKind::Module =>
      slot_push_all(ids, [
        "module.responsibilities", "module.files_symbols", "module.dependencies",
        "module.key_flow", "module.changes", "module.troubleshooting",
      ])
    @document.DocKind::Architecture =>
      slot_push_all(ids, [
        "architecture.overview", "architecture.boundaries", "architecture.dependency_direction",
        "architecture.key_flows",
      ])
    @document.DocKind::Overview =>
      slot_push_all(ids, [
        "overview.project_overview", "overview.core_components", "overview.quick_start",
      ])
    @document.DocKind::Flow =>
      slot_push_all(ids, [
        "flow.overview", "flow.participants", "flow.execution_steps",
      ])
    @document.DocKind::Config =>
      slot_push_all(ids, [
        "config.items", "config.defaults", "config.security_constraints",
      ])
    @document.DocKind::Ops =>
      slot_push_all(ids, ["ops.build", "ops.run", "ops.troubleshooting"])
    @document.DocKind::Index => ids.push("index.directory")
    _ => ()
  }
  let out : Array[SlotSpec] = []
  if ids.length() == 0 {
    return out
  }
  let budget = slot_budget(doc_kind, language, ids.length())
  let mut i = 0
  while i < ids.length() {
    out.push(slot_make(ids[i], i, budget))
    i = i + 1
  }
  out
}

///|
pub fn slot_spec_for(
  doc_kind : @document.DocKind,
  language : String,
  slot_id : String,
) -> SlotSpec? {
  let specs = slots_for_doc_kind(doc_kind, language)
  let mut i = 0
  while i < specs.length() {
    if specs[i].slot_id == slot_id {
      return Some(specs[i])
    }
    i = i + 1
  }
  None
}

///|
#derive(Eq, Debug)
pub(all) struct SlotParseResult {
  accepted_slot_ids : Array[String]
  accepted_blocks : Array[Array[@document.Block]]
  fallback_slot_ids : Array[String]
  reasons : Array[String]
  unknown_keys : Array[String]
  global_reason : String?
}

///|
fn slot_text_forbidden(
  text : String,
  page_id : String,
  whitelist : Array[String],
  evidence_paths : Array[String],
) -> Bool {
  if text.contains("<") || text.contains(">") {
    return true
  }
  if text.contains("](") || text.contains("![") {
    return true
  }
  let lower = text.to_lower()
  if lower.contains("http://") ||
    lower.contains("https://") ||
    lower.contains("javascript:") {
    return true
  }
  if text.is_blank() || text.trim().to_owned().has_prefix("待补充：") {
    return true
  }
  if lower.contains("evidence_id") ||
    lower.contains("evidence_ids") ||
    lower.contains("schema_version") ||
    lower.contains("slot_id") ||
    lower.contains("max_output_tokens") ||
    lower.contains("token budget") ||
    lower.contains("output budget") ||
    lower.contains("page_id") {
    return true
  }
  let mut i = 0
  while i < whitelist.length() {
    if text.contains(whitelist[i]) {
      return true
    }
    i = i + 1
  }
  let mut p = 0
  while p < evidence_paths.length() {
    if evidence_paths[p].length() > 0 && text.contains(evidence_paths[p]) {
      return true
    }
    p = p + 1
  }
  if page_id.length() > 0 && text.contains(page_id) {
    return true
  }
  let chars = text.to_array()
  let mut ci = 0
  while ci + 2 < chars.length() {
    let c0 = chars[ci].to_int()
    let c1 = chars[ci + 1].to_int()
    let c2 = chars[ci + 2].to_int()
    if (c0 == 35 || c0 == 58) && c1 == 76 && c2 >= 48 && c2 <= 57 {
      return true
    }
    ci = ci + 1
  }
  false
}

///|
fn slot_validate_block(
  block : @document.Block,
  spec : SlotSpec,
  page_id : String,
  whitelist : Array[String],
  evidence_paths : Array[String],
) -> Result[Unit, String] {
  let block_type = slot_block_type_token(block)
  if !slot_allowed_types_contains(spec.allowed_block_types, block_type) {
    return Err("block-type-not-allowed")
  }
  match block {
    @document.Block::Claim(claim) => {
      let ids = claim.evidence_ids()
      if ids.length() == 0 {
        return Err("missing-evidence")
      }
      let mut i = 0
      while i < ids.length() {
        if !slot_contains(whitelist, ids[i]) {
          return Err("invalid-evidence-id")
        }
        i = i + 1
      }
      if slot_text_forbidden(claim.text(), page_id, whitelist, evidence_paths) {
        return Err("forbidden-shape")
      }
    }
    @document.Block::Paragraph(paragraph) =>
      if slot_text_forbidden(
          paragraph.text(),
          page_id,
          whitelist,
          evidence_paths,
        ) {
        return Err("forbidden-shape")
      }
    @document.Block::Callout(callout) => {
      let ids = callout.evidence_ids()
      if ids.length() == 0 {
        return Err("missing-evidence")
      }
      let mut i = 0
      while i < ids.length() {
        if !slot_contains(whitelist, ids[i]) {
          return Err("invalid-evidence-id")
        }
        i = i + 1
      }
      if slot_text_forbidden(callout.text(), page_id, whitelist, evidence_paths) {
        return Err("forbidden-shape")
      }
    }
    @document.Block::List(list) => {
      let ids = list.evidence_ids()
      if ids.length() == 0 {
        return Err("missing-evidence")
      }
      let mut i = 0
      while i < ids.length() {
        if !slot_contains(whitelist, ids[i]) {
          return Err("invalid-evidence-id")
        }
        i = i + 1
      }
      let items = list.items()
      let mut j = 0
      while j < items.length() {
        if slot_text_forbidden(items[j], page_id, whitelist, evidence_paths) {
          return Err("forbidden-shape")
        }
        j = j + 1
      }
    }
    _ => return Err("block-type-not-allowed")
  }
  Ok(())
}

///|
fn slot_contains(items : Array[String], value : String) -> Bool {
  let mut i = 0
  while i < items.length() {
    if items[i] == value {
      return true
    }
    i = i + 1
  }
  false
}

///|
fn slot_allowed_types_contains(
  allowed : Array[String],
  block_type : String,
) -> Bool {
  slot_contains(allowed, block_type)
}

///|
fn slot_block_type_token(block : @document.Block) -> String {
  match block {
    @document.Block::Claim(_) => "claim"
    @document.Block::Paragraph(_) => "paragraph"
    @document.Block::Callout(_) => "callout"
    @document.Block::List(_) => "list"
    @document.Block::Heading(_) => "heading"
    @document.Block::Mermaid(_) => "mermaid"
    @document.Block::Table(_) => "table"
    @document.Block::Code(_) => "code"
    @document.Block::Toc => "toc"
    @document.Block::Citation(_) => "citation"
  }
}

///|
fn slot_json_escape(text : String) -> String {
  let buf = StringBuilder()
  for c in text {
    if c == '"' {
      buf.write_string("\\\"")
    } else if c == '\\' {
      buf.write_string("\\\\")
    } else if c.to_int() < 32 {
      buf.write_string(" ")
    } else {
      buf.write_char(c)
    }
  }
  buf.to_string()
}

///|
fn slot_text_chars(blocks : Array[@document.Block]) -> Int32 {
  let mut total = 0
  let mut i = 0
  while i < blocks.length() {
    match blocks[i] {
      @document.Block::Claim(claim) => total = total + claim.text().length()
      @document.Block::Paragraph(p) => total = total + p.text().length()
      @document.Block::Callout(c) => total = total + c.text().length()
      @document.Block::List(l) =>
        for item in l.items() {
          total = total + item.length()
        }
      _ => ()
    }
    i = i + 1
  }
  total
}

///|
pub fn parse_slot_response(
  response_text : String,
  doc_kind : @document.DocKind,
  language : String,
  page_id : String,
  whitelist : Array[String],
  evidence_paths : Array[String],
  requested : Array[String],
) -> SlotParseResult {
  let accepted_ids : Array[String] = []
  let accepted_blocks : Array[Array[@document.Block]] = []
  let fallback_ids : Array[String] = []
  let reasons : Array[String] = []
  let unknown : Array[String] = []
  let specs = slots_for_doc_kind(doc_kind, language)
  let trimmed = response_text.trim().to_owned()
  if trimmed.length() == 0 {
    let mut i = 0
    while i < requested.length() {
      fallback_ids.push(requested[i])
      i = i + 1
    }
    return SlotParseResult::{
      accepted_slot_ids: accepted_ids,
      accepted_blocks,
      fallback_slot_ids: fallback_ids,
      reasons: ["malformed-json"],
      unknown_keys: unknown,
      global_reason: Some("malformed-json"),
    }
  }
  let parsed = @json.parse(trimmed, reject_duplicate_keys=true) catch {
    _ => {
      let mut i = 0
      while i < requested.length() {
        fallback_ids.push(requested[i])
        i = i + 1
      }
      return SlotParseResult::{
        accepted_slot_ids: accepted_ids,
        accepted_blocks,
        fallback_slot_ids: fallback_ids,
        reasons: ["malformed-json"],
        unknown_keys: unknown,
        global_reason: Some("malformed-json"),
      }
    }
  }
  let fields = match parsed {
    @json.Json::Object(fields) => fields
    _ => {
      let mut i = 0
      while i < requested.length() {
        fallback_ids.push(requested[i])
        i = i + 1
      }
      return SlotParseResult::{
        accepted_slot_ids: accepted_ids,
        accepted_blocks,
        fallback_slot_ids: fallback_ids,
        reasons: ["bad-schema"],
        unknown_keys: unknown,
        global_reason: Some("bad-schema"),
      }
    }
  }
  let mut si = 0
  while si < specs.length() {
    let spec = specs[si]
    if slot_contains(requested, spec.slot_id) {
      let value = fields.get(spec.slot_id)
      let outcome : Result[Array[@document.Block], String] = match value {
        None => Err("slot-missing")
        Some(value) =>
          match value {
            @json.Json::Array(items) =>
              if items.length() == 0 {
                Err("empty-slot")
              } else if items.length() > spec.max_blocks {
                Err("too-many-blocks")
              } else {
                let blocks_json = value.stringify()
                let wrapper = "{\"schema_version\":1,\"page_id\":" +
                  "\"" +
                  slot_json_escape(page_id) +
                  "\",\"confidence\":\"high\",\"blocks\":" +
                  blocks_json +
                  "}"
                match @document.PageIr::parse_json(wrapper) {
                  Err(_) => Err("invalid-block")
                  Ok(wrapped_ir) => {
                    let blocks = wrapped_ir.blocks().to_owned()
                    let max_chars = spec.token_budget *
                      @document.PAGE_OUTPUT_CHARS_PER_TOKEN
                    let mut valid = true
                    let mut reason = ""
                    if slot_text_chars(blocks) > max_chars {
                      valid = false
                      reason = "too-large"
                    }
                    let mut has_evidence = false
                    let mut bi = 0
                    while valid && bi < blocks.length() {
                      let block = blocks[bi]
                      if block.evidence_ids().length() > 0 {
                        has_evidence = true
                      }
                      match
                        slot_validate_block(
                          block, spec, page_id, whitelist, evidence_paths,
                        ) {
                        Err(r) => {
                          valid = false
                          reason = r
                        }
                        Ok(_) => ()
                      }
                      bi = bi + 1
                    }
                    if !valid {
                      Err(reason)
                    } else if spec.requires_evidence && !has_evidence {
                      Err("missing-evidence")
                    } else {
                      Ok(blocks)
                    }
                  }
                }
              }
            _ => Err("bad-slot-value")
          }
      }
      match outcome {
        Ok(blocks) => {
          accepted_ids.push(spec.slot_id)
          accepted_blocks.push(blocks)
        }
        Err(reason) => {
          fallback_ids.push(spec.slot_id)
          reasons.push(reason)
        }
      }
    }
    si = si + 1
  }
  for key, _value in fields {
    let mut known = false
    let mut ki = 0
    while ki < specs.length() {
      if specs[ki].slot_id == key {
        known = true
        break
      }
      ki = ki + 1
    }
    if !known {
      unknown.push(key)
    }
  }
  unknown.sort_by(fn(a, b) { a.compare(b) })
  SlotParseResult::{
    accepted_slot_ids: accepted_ids,
    accepted_blocks,
    fallback_slot_ids: fallback_ids,
    reasons,
    unknown_keys: unknown,
    global_reason: None,
  }
}

///|
pub fn merge_hybrid_page(
  facts : PageFacts,
  language : String,
  accepted_slot_ids : Array[String],
  accepted_blocks : Array[Array[@document.Block]],
) -> Result[@document.PageIr, String] {
  let compiled = match
    compile_deterministic_page(DeterministicInput::make(facts, language)) {
    Ok(page) => page
    Err(reason) => return Err(reason)
  }
  let specs = slots_for_doc_kind(facts.doc_kind, language)
  let base = compiled.ir()
  let out : Array[@document.Block] = []
  let mut current_section = -1
  let blocks = base.blocks()
  let mut i = 0
  while i < blocks.length() {
    let block = blocks[i]
    match block {
      @document.Block::Heading(h) =>
        if h.level() == 2 {
          flush_slots(
            out, specs, accepted_slot_ids, accepted_blocks, current_section,
          )
          current_section = current_section + 1
        }
      _ => ()
    }
    out.push(block)
    i = i + 1
  }
  flush_slots(out, specs, accepted_slot_ids, accepted_blocks, current_section)
  match
    @document.PageIr::from_blocks(
      facts.page_id,
      @document.Confidence::High,
      out,
    ) {
    Ok(ir) => Ok(ir)
    Err(e) => Err("merge:" + e.diagnostic_code())
  }
}

///|
fn flush_slots(
  out : Array[@document.Block],
  specs : Array[SlotSpec],
  accepted_slot_ids : Array[String],
  accepted_blocks : Array[Array[@document.Block]],
  section_index : Int32,
) -> Unit {
  if section_index < 0 {
    return
  }
  let mut si = 0
  while si < specs.length() {
    let spec = specs[si]
    if spec.section_index == section_index {
      let mut ai = 0
      while ai < accepted_slot_ids.length() {
        if accepted_slot_ids[ai] == spec.slot_id {
          for block in accepted_blocks[ai] {
            out.push(block)
          }
        }
        ai = ai + 1
      }
    }
    si = si + 1
  }
}
