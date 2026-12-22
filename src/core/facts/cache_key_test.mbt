// Blackbox L0 tests for the deterministic compiler cache identity
// (ADR-033 Phase 4).

///|
fn ckt_facts() -> @facts.PageFacts {
  @facts.build_page_facts(
    @facts.PageFactsInput::make(
      "packages/alpha",
      "packages/alpha",
      @document.DocKind::Module,
      "zh",
      dt_rich_items(),
      dt_rich_graph(),
    ),
  )
}

///|
test "deterministic cache key is canonical and versioned" {
  let facts = ckt_facts()
  let k1 = @facts.deterministic_cache_key(facts, "zh")
  let k2 = @facts.deterministic_cache_key(facts, "zh")
  assert_true(k1 == k2, msg="same facts and language yield the same key")
  assert_true(
    k1.contains(@facts.DETERMINISTIC_CACHE_KEY_VERSION),
    msg="key carries the cache key version",
  )
  assert_true(k1.contains(@facts.SLOT_PROTOCOL_VERSION), msg="slot protocol")
  assert_true(
    k1.contains(@document.OutputFormat::PageJson.protocol_version()),
    msg="page protocol",
  )
  assert_true(!k1.contains("1970-01-01"), msg="key has no clock/run id fields")
}

///|
test "deterministic cache key changes with language and any fact mutation" {
  let facts = ckt_facts()
  let zh = @facts.deterministic_cache_key(facts, "zh")
  let en = @facts.deterministic_cache_key(facts, "en")
  assert_true(zh != en, msg="language change invalidates")
  let changed_warning = @facts.PageFacts::{ ..facts, warnings: ["changed"], }
  assert_true(
    @facts.deterministic_cache_key(changed_warning, "zh") != zh,
    msg="warning change invalidates",
  )
  let changed_dropped = @facts.PageFacts::{
    ..facts,
    dropped_sensitive_items: facts.dropped_sensitive_items + 1,
  }
  assert_true(
    @facts.deterministic_cache_key(changed_dropped, "zh") != zh,
    msg="dropped-sensitive count change invalidates",
  )
  let changed_kind = @facts.PageFacts::{
    ..facts,
    doc_kind: @document.DocKind::Architecture,
  }
  assert_true(
    @facts.deterministic_cache_key(changed_kind, "zh") != zh,
    msg="doc kind change invalidates",
  )
}

///|
test "deterministic_page_from_ir preserves strict PageIr JSON" {
  let facts = ckt_facts()
  let compiled = match
    @facts.compile_deterministic_page(
      @facts.DeterministicInput::make(facts, "zh"),
    ) {
    Ok(page) => page
    Err(reason) => abort("compile failed: " + reason)
  }
  let ir = match @document.PageIr::parse_json(compiled.ir_json()) {
    Ok(value) => value
    Err(_) => abort("compiled IR must parse")
  }
  let rebuilt = @facts.deterministic_page_from_ir(facts, ir)
  assert_true(
    rebuilt.ir_json() == compiled.ir_json(),
    msg="IR roundtrip byte-identical",
  )
}
