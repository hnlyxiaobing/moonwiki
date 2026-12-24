// Blackbox L0 tests for support-judge-v2 evidence deduplication (ADR-054).

///|
fn spv2_count(haystack : String, needle : String) -> Int32 {
  let mut count = 0
  for part in haystack.split(needle) {
    let _ = part
    count += 1
  }
  count - 1
}

///|
fn spv2_page(name : String) -> @eval.SupportPage {
  match @eval.support_fixture(name) {
    Ok(fixture) => fixture.page
    Err(e) => abort("fixture failed: " + e.kind())
  }
}

///|
test "support prompt v2 lists shared evidence once and keeps every assertion" {
  let version = @eval.support_prompt_version()
  assert_eq(version, "support-judge-v2")
  let system = @eval.support_system_prompt()
  assert_true(
    system.contains("support-judge-v2"),
    msg="system prompt carries prompt version v2",
  )
  let page = spv2_page("support-unscored")
  let prompt = @eval.support_user_prompt(page)
  // Both assertions cite e1; the excerpt must appear exactly once.
  assert_eq(spv2_count(prompt, "<<<EVIDENCE e1>>>"), 1)
  assert_eq(spv2_count(prompt, "<<<END EVIDENCE>>>"), 1)
  assert_eq(spv2_count(prompt, "package moonwiki"), 1)
  assert_eq(spv2_count(prompt, "path: src/a.mbt"), 1)
  assert_eq(spv2_count(prompt, "lines: 1-5"), 1)
  assert_true(prompt.contains("<<<PAGE>>>"), msg="page delimiter retained")
  assert_true(
    prompt.contains("- id=a1 text="),
    msg="assertion a1 is still listed",
  )
  assert_true(
    prompt.contains("- id=a2 text="),
    msg="assertion a2 is still listed",
  )
  assert_eq(spv2_count(prompt, "evidence_ids:"), 2)
  assert_eq(spv2_count(prompt, "evidence_ids: e1"), 2)
}

///|
test "support prompt v2 marks missing evidence once and keeps output contract" {
  let page = spv2_page("support-none")
  let prompt = @eval.support_user_prompt(page)
  assert_eq(spv2_count(prompt, "e_missing"), 2) // evidence block id + assertion ref
  assert_eq(spv2_count(prompt, "(not found)"), 1)
  assert_eq(spv2_count(prompt, "<<<EVIDENCE e_missing>>>"), 1)
  assert_true(
    prompt.has_suffix("Answer with the JSON object only."),
    msg="prompt keeps the JSON-only reply contract",
  )
}
