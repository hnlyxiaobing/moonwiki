// Tests for real-page L3 fixture JSON parsing (offline, deterministic).

///|
fn[T] must_fixture_ok(r : Result[T, @eval.JudgeError], ctx : String) -> T {
  match r {
    Ok(value) => value
    Err(error) => abort(ctx + ": " + error.kind() + ": " + error.message())
  }
}

///|
fn[T] must_fixture_err(
  r : Result[T, @eval.JudgeError],
  ctx : String,
) -> @eval.JudgeError {
  match r {
    Ok(_) => abort(ctx + ": expected an error")
    Err(error) => error
  }
}

///|
test "real rubric fixture JSON parses pages and stays unscripted" {
  let text = "{\"name\":\"m5-pinia-real\",\"pages\":[" +
    "{\"page_id\":\"overview\",\"markdown\":\"# Overview\\n\\n正文。\"}," +
    "{\"page_id\":\"packages/pinia\",\"markdown\":\"# Pinia\\n\\nState store.\"}]}"
  let fixture = must_fixture_ok(@eval.parse_rubric_fixture_json(text), "rubric")
  assert_eq(fixture.name, "m5-pinia-real")
  assert_eq(fixture.pages.length(), 2)
  assert_eq(fixture.pages[0].page_id, "overview")
  assert_eq(fixture.pages[0].markdown, "# Overview\n\n正文。")
  assert_eq(fixture.pages[1].page_id, "packages/pinia")
  assert_true(fixture.pages[0].outputs_by_run.length() == 0)
  assert_true(fixture.pages[0].expected_score is None)
  assert_true(fixture.pages[0].expected_variance is None)
  assert_true(fixture.expected_aggregate is None)
}

///|
test "real rubric fixture JSON rejects malformed or ambiguous documents" {
  let unknown = must_fixture_err(
    @eval.parse_rubric_fixture_json(
      "{\"name\":\"x\",\"extra\":1,\"pages\":[{\"page_id\":\"p\",\"markdown\":\"m\"}]}",
    ),
    "unknown top-level field",
  )
  assert_eq(unknown.kind(), "invalid_fixture")
  let dup = must_fixture_err(
    @eval.parse_rubric_fixture_json(
      "{\"name\":\"x\",\"pages\":[{\"page_id\":\"p\",\"markdown\":\"a\"},{\"page_id\":\"p\",\"markdown\":\"b\"}]}",
    ),
    "duplicate page id",
  )
  assert_eq(dup.kind(), "invalid_fixture")
  let missing = must_fixture_err(
    @eval.parse_rubric_fixture_json(
      "{\"name\":\"x\",\"pages\":[{\"page_id\":\"p\"}]}",
    ),
    "missing markdown",
  )
  assert_eq(missing.kind(), "invalid_fixture")
  let empty = must_fixture_err(
    @eval.parse_rubric_fixture_json("{\"name\":\"x\",\"pages\":[]}"),
    "empty pages",
  )
  assert_eq(empty.kind(), "invalid_fixture")
  let bad_json = must_fixture_err(
    @eval.parse_rubric_fixture_json("not json"),
    "bad json",
  )
  assert_eq(bad_json.kind(), "invalid_fixture")
}

///|
test "real support fixture JSON parses pages, evidence and assertions" {
  let text = "{\"name\":\"m5-pinia-real\",\"pages\":[{" +
    "\"page_id\":\"overview\",\"markdown\":\"# Overview\\n\\n引用了源码。\"," +
    "\"snapshot_id\":\"git-1--194929573\"," +
    "\"snapshot_files\":[{\"path\":\"packages/pinia/package.json\",\"line_count\":79}]," +
    "\"evidence\":[{\"evidence_id\":\"packages/pinia/package.json#L1-L79\"," +
    "\"path\":\"packages/pinia/package.json\",\"snapshot_id\":\"git-1--194929573\"," +
    "\"start_line\":1,\"end_line\":79,\"excerpt\":\"{\\\"name\\\":\\\"pinia\\\"}\"}]," +
    "\"assertions\":[{\"id\":\"a1\",\"text\":\"Pinia 是状态管理库。\"," +
    "\"evidence_ids\":[\"packages/pinia/package.json#L1-L79\"]}]}]}"
  let fixtures = must_fixture_ok(
    @eval.parse_support_fixtures_json(text),
    "support",
  )
  assert_eq(fixtures.length(), 1)
  assert_eq(fixtures[0].name, "m5-pinia-real")
  let page = fixtures[0].page
  assert_eq(page.page_id, "overview")
  assert_eq(page.snapshot_id, "git-1--194929573")
  assert_eq(page.snapshot_files.length(), 1)
  assert_eq(page.snapshot_files[0].path, "packages/pinia/package.json")
  assert_eq(page.snapshot_files[0].line_count, 79)
  assert_eq(page.evidence.length(), 1)
  assert_eq(page.evidence[0].evidence_id, "packages/pinia/package.json#L1-L79")
  assert_eq(page.evidence[0].start_line, 1)
  assert_eq(page.evidence[0].end_line, 79)
  assert_eq(page.evidence[0].excerpt, "{\"name\":\"pinia\"}")
  assert_eq(page.assertions.length(), 1)
  assert_eq(page.assertions[0].id, "a1")
  assert_eq(page.assertions[0].text, "Pinia 是状态管理库。")
  assert_eq(page.assertions[0].evidence_ids.length(), 1)
  assert_true(fixtures[0].expected_support_rate is None)
  assert_eq(fixtures[0].judge_output, "")
}

///|
test "real support fixture JSON rejects malformed pages" {
  let no_assertions = must_fixture_err(
    @eval.parse_support_fixtures_json(
      "{\"name\":\"x\",\"pages\":[{" +
      "\"page_id\":\"p\",\"markdown\":\"m\",\"snapshot_id\":\"s\"," +
      "\"snapshot_files\":[],\"evidence\":[],\"assertions\":[]}]}",
    ),
    "empty assertions",
  )
  assert_eq(no_assertions.kind(), "invalid_fixture")
  let bad_range = must_fixture_err(
    @eval.parse_support_fixtures_json(
      "{\"name\":\"x\",\"pages\":[{" +
      "\"page_id\":\"p\",\"markdown\":\"m\",\"snapshot_id\":\"s\"," +
      "\"snapshot_files\":[{\"path\":\"a\",\"line_count\":1}]," +
      "\"evidence\":[{\"evidence_id\":\"e\",\"path\":\"a\",\"snapshot_id\":\"s\"," +
      "\"start_line\":5,\"end_line\":2,\"excerpt\":\"x\"}]," +
      "\"assertions\":[{\"id\":\"a1\",\"text\":\"t\",\"evidence_ids\":[\"e\"]}]}]}",
    ),
    "bad range",
  )
  assert_eq(bad_range.kind(), "invalid_fixture")
  let dup_evidence = must_fixture_err(
    @eval.parse_support_fixtures_json(
      "{\"name\":\"x\",\"pages\":[{" +
      "\"page_id\":\"p\",\"markdown\":\"m\",\"snapshot_id\":\"s\"," +
      "\"snapshot_files\":[{\"path\":\"a\",\"line_count\":1}]," +
      "\"evidence\":[{\"evidence_id\":\"e\",\"path\":\"a\",\"snapshot_id\":\"s\"," +
      "\"start_line\":1,\"end_line\":1,\"excerpt\":\"x\"}," +
      "{\"evidence_id\":\"e\",\"path\":\"a\",\"snapshot_id\":\"s\"," +
      "\"start_line\":1,\"end_line\":1,\"excerpt\":\"y\"}]," +
      "\"assertions\":[{\"id\":\"a1\",\"text\":\"t\",\"evidence_ids\":[\"e\"]}]}]}",
    ),
    "duplicate evidence",
  )
  assert_eq(dup_evidence.kind(), "invalid_fixture")
  let unknown_field = must_fixture_err(
    @eval.parse_support_fixtures_json(
      "{\"name\":\"x\",\"pages\":[{" +
      "\"page_id\":\"p\",\"markdown\":\"m\",\"snapshot_id\":\"s\"," +
      "\"snapshot_files\":[],\"evidence\":[],\"manual\":[]," +
      "\"assertions\":[{\"id\":\"a1\",\"text\":\"t\",\"evidence_ids\":[]}]}]}",
    ),
    "unknown page field",
  )
  assert_eq(unknown_field.kind(), "invalid_fixture")
}
