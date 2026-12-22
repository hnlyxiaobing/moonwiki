// Offline regression guards for the ADR-033 Phase 5 continuous gate.
//
// These assertions are deterministic structural invariants over the fixed
// offline generator-ab fixture (fake providers + synthetic char/4 usage):
// hard-gate correctness, claim evidence presence, zero-model/cache-reuse
// paths, slot-ablation coverage and non-inflated prompt/response sizes. They
// do NOT assert real-model token/cost/latency numbers (those stay unverified).

///|
fn gr_field(value : Json, key : String) -> Json? {
  match value {
    Object(map) => map.get(key)
    _ => None
  }
}

///|
fn gr_int(value : Json, key : String) -> Int32 {
  match gr_field(value, key) {
    Some(Number(n, ..)) => n.to_int()
    _ => abort("generator regression: missing integer field " + key)
  }
}

///|
fn gr_bool(value : Json, key : String) -> Bool {
  match gr_field(value, key) {
    Some(True) => true
    Some(False) => false
    _ => abort("generator regression: missing boolean field " + key)
  }
}

///|
fn gr_string(value : Json, key : String) -> String {
  match gr_field(value, key) {
    Some(String(text)) => text
    _ => abort("generator regression: missing string field " + key)
  }
}

///|
fn gr_arm(value : Json, key : String) -> Json {
  match gr_field(value, key) {
    Some(arm) => arm
    None => abort("generator regression: missing arm " + key)
  }
}

///|
test "generator-ab offline regression guards: correctness, cost proxy, cache reuse, ablation" {
  let json = must_ok(@eval.run_generator_ab(), "generator-ab")
  let parsed = @json.parse(json) catch {
    _ => abort("generator-ab output must be valid JSON")
  }
  assert_true(gr_string(parsed, "mode") == "generator-ab", msg="mode tag")
  assert_true(gr_bool(parsed, "offline"), msg="offline flag")
  assert_true(
    gr_string(parsed, "usage_basis") == "synthetic_chars_div_4_v1",
    msg="synthetic usage basis labelled",
  )
  let arms = match gr_field(parsed, "arms") {
    Some(value) => value
    None => abort("generator regression: arms missing")
  }
  let a = gr_arm(arms, "a_llm")
  let b = gr_arm(arms, "b_hybrid")
  let c = gr_arm(arms, "c_deterministic")
  // Hard correctness and failure-rate guards for every arm.
  for arm in [a, b, c] {
    assert_true(
      gr_int(arm, "pages_accepted") == 2,
      msg="both fixture pages accepted",
    )
    assert_true(gr_int(arm, "pages_failed") == 0, msg="no failed page")
    assert_true(gr_int(arm, "hard_gate_pages") == 2, msg="hard gate passes")
    assert_true(!gr_bool(arm, "partial"), msg="no partial run")
    assert_true(
      gr_int(arm, "claims_with_evidence") == gr_int(arm, "claims"),
      msg="every claim carries evidence_ids",
    )
    assert_true(
      gr_int(arm, "committed_cost_cents") == 0,
      msg="fixture has no priced cost",
    )
  }
  assert_true(gr_int(a, "claims") > 0, msg="llm arm emits claims")
  assert_true(gr_int(b, "claims") > 0, msg="hybrid arm emits claims")
  // Deterministic fact ratio bounds and definition.
  match gr_field(a, "deterministic_fact_ratio_bps") {
    Some(Null) => ()
    _ => abort("llm arm has no generation ratio")
  }
  let b_ratio = gr_int(b, "deterministic_fact_ratio_bps")
  assert_true(
    b_ratio > 0 && b_ratio < 10000,
    msg="hybrid mixed ratio: " + b_ratio.to_string(),
  )
  assert_true(
    gr_int(c, "deterministic_fact_ratio_bps") == 10000,
    msg="deterministic arm is all deterministic blocks",
  )
  // Cost/token proxy and zero-model guards.
  assert_true(gr_int(a, "provider_calls") == 2, msg="llm calls per page")
  assert_true(
    gr_int(b, "provider_calls") == 2,
    msg="hybrid one multi-slot call per page",
  )
  assert_true(gr_int(c, "provider_calls") == 0, msg="deterministic zero calls")
  assert_true(
    gr_int(c, "committed_tokens") == 0,
    msg="deterministic zero tokens",
  )
  assert_true(
    gr_int(b, "committed_tokens") < gr_int(a, "committed_tokens"),
    msg="hybrid synthetic output tokens below llm baseline",
  )
  assert_true(
    gr_int(b, "prompt_chars") < gr_int(a, "prompt_chars"),
    msg="hybrid prompt is more compact than llm baseline",
  )
  assert_true(
    gr_int(b, "response_chars") < gr_int(a, "response_chars"),
    msg="hybrid response is smaller than llm baseline",
  )
  let md = match gr_field(parsed, "fixture_markdown_chars") {
    Some(value) => value
    None => abort("generator regression: markdown chars missing")
  }
  assert_true(
    gr_int(md, "b_hybrid") < gr_int(md, "a_llm"),
    msg="hybrid markdown smaller than llm fixture markdown",
  )
  // Cache reuse guard: second run is zero-model, zero-token, byte-identical.
  let reuse = match gr_field(parsed, "hybrid_cache_reuse") {
    Some(value) => value
    None => abort("generator regression: cache reuse missing")
  }
  assert_true(
    gr_int(reuse, "second_run_provider_calls") == 0,
    msg="cached hybrid run calls no provider",
  )
  assert_true(
    gr_int(reuse, "second_run_model_cache_hits") == 2,
    msg="both hybrid requests hit model cache",
  )
  assert_true(
    gr_int(reuse, "second_run_det_cache_hits") == 2,
    msg="both deterministic bases hit compile cache",
  )
  assert_true(
    gr_int(reuse, "second_run_committed_tokens") == 0,
    msg="cached run settles zero tokens",
  )
  assert_true(
    gr_bool(reuse, "second_run_pages_identical"),
    msg="cached run page bytes identical",
  )
  // Slot-ablation coverage guard: every requested fixture slot has a row
  // with fallback recorded and hard gates intact.
  let rows = match gr_field(parsed, "slot_ablation") {
    Some(Array(items)) => items
    _ => abort("generator regression: slot ablation rows missing")
  }
  assert_true(rows.length() == 10, msg="ten fixture slots ablated")
  for row in rows {
    assert_true(
      gr_string(row, "slot_id").length() > 0,
      msg="ablation row names a slot",
    )
    assert_true(
      gr_int(row, "pages_accepted") == 2 && gr_int(row, "hard_gate_pages") == 2,
      msg="ablation keeps hard gates intact",
    )
    assert_true(
      gr_bool(row, "slot_fallback_recorded") &&
      gr_int(row, "slot_fallback_pages") == 1,
      msg="dropping a slot records fallback without failing the page",
    )
    assert_true(
      gr_int(row, "delta_response_chars") < 0,
      msg="dropped slot reduces synthetic response size",
    )
    assert_true(
      gr_int(row, "provider_calls") == 2,
      msg="ablation still uses one call per page",
    )
  }
  // Semantic metrics remain explicitly unverified offline.
  match gr_field(parsed, "unverified_metrics") {
    Some(Array(items)) =>
      assert_true(items.length() >= 3, msg="unverified metric list present")
    _ => abort("generator regression: unverified_metrics missing")
  }
}
