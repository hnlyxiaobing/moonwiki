// ADR-023 CLI tests: --planning/--replan parsing, invalid value handling,
// .moonwiki/plan.json persistence, report summary and zero-model-call reuse.

///|
fn edc_plan_json() -> String {
  "{\"schema\":\"moonwiki-editorial-plan@1\",\"decisions\":[" +
  "{\"unit_id\":\"pkg:packages/a\",\"action\":\"include\",\"reason_code\":\"core\"}," +
  "{\"unit_id\":\"pkg:packages/b\",\"action\":\"omit\",\"reason_code\":\"other\"}," +
  "{\"unit_id\":\"pkg:packages/c\",\"action\":\"omit\",\"reason_code\":\"other\"}]," +
  "\"suggested_page_count\":2}"
}

///|
fn edc_script() -> Array[@spi.ModelResponse] {
  let script : Array[@spi.ModelResponse] = [ac_resp(edc_plan_json(), 120, 40)]
  for resp in ac_script(6) {
    script.push(resp)
  }
  script
}

///|
fn edc_count_schema_requests(
  model : @spi.RecordingModelProvider,
  schema : String,
) -> Int32 {
  let mut n = 0
  for request in model.recorded_requests() {
    if request.schema() == Some(schema) {
      n = n + 1
    }
  }
  n
}

///|
test "ADR-023 CLI: --planning and --replan parse for generate and update" {
  let g = ac_generate_flags([
    "mw", "generate", ".", "--planning", "llm", "--replan",
  ])
  assert_true(g.planning == "llm", msg="generate planning llm")
  assert_true(g.replan, msg="generate replan")
  let dg = ac_generate_flags(["mw", "generate", "."])
  assert_true(dg.planning == "deterministic", msg="generate planning default")
  assert_true(!dg.replan, msg="generate replan default false")
  let u = u4_update_flags(["mw", "update", ".", "--planning", "llm", "--replan"])
  assert_true(u.planning == "llm", msg="update planning llm")
  assert_true(u.replan, msg="update replan")
  let du = u4_update_flags(["mw", "update", "."])
  assert_true(du.planning == "deterministic", msg="update planning default")
  assert_true(!du.replan, msg="update replan default false")
  // Invalid value is a lexical pass and a boundary argument error (exit 2).
  let bad = ac_generate_flags(["mw", "generate", ".", "--planning", "bogus"])
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let (session, _model) = omc_session(omc_fixture_files())
  let outcome = @cli.run_generate_persist_fake(bad, session, fs, io)
  assert_true(
    @cli.exit_code_of(outcome) == 2,
    msg="invalid --planning exits 2, err=" + ac_dump(err),
  )
  assert_true(files.length() == 0, msg="no artifacts written on arg error")
  session.close()
}

///|
test "ADR-023 CLI: generate writes plan.json and report summary; update reuses it" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let model = @spi.RecordingModelProvider::make(ac_caps(), edc_script())
  let git = ac_fixture_git()
  let embedding = @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), [])
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git,
    LjCompatModel::make(model),
    embedding,
  )
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
    "--planning", "llm",
  ])
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="generate planning llm exit 0, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  assert_true(
    edc_count_schema_requests(model, "moonwiki-editorial-plan@1") == 1,
    msg="one planning request recorded",
  )
  let plan_json = match ac_find(files, ".moonwiki/plan.json") {
    Some(text) => text
    None => abort("expected .moonwiki/plan.json after generate")
  }
  assert_true(
    ac_str_contains(plan_json, "moonwiki-editorial-plan-file@1"),
    msg="plan file schema",
  )
  assert_true(
    ac_str_contains(plan_json, "\"unit_id\":\"pkg:packages/a\""),
    msg="plan file stores accepted decisions",
  )
  let report_json = match ac_find(files, "wiki/report.json") {
    Some(text) => text
    None => abort("report.json missing")
  }
  assert_true(
    ac_str_contains(report_json, "\"editorial_planning\":{\"mode\":\"llm\""),
    msg="report carries editorial_planning",
  )
  assert_true(
    ac_str_contains(report_json, "\"outcome\":\"accepted\""),
    msg="report records accepted outcome",
  )
  session.close()

  // No-change update with --planning llm reuses plan.json: zero model calls.
  let model2 = @spi.RecordingModelProvider::make(ac_caps(), [])
  let git2 = ac_fixture_git()
  let session2 = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git2,
    LjCompatModel::make(model2),
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
  let (io2, _out2, err2) = @cli.capturing_stdio()
  let update_outcome = @cli.run_update_persist_fake(
    u4_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--planning", "llm",
    ]),
    session2,
    fs,
    io2,
  )
  assert_true(
    @cli.exit_code_of(update_outcome) == 0,
    msg="no-change update exit 0, err=" + ac_dump(err2),
  )
  assert_true(
    model2.recorded_count() == 0,
    msg="reused plan avoids model calls, got " +
      model2.recorded_count().to_string(),
  )
  assert_true(
    ac_find(files, ".moonwiki/plan.json") == Some(plan_json),
    msg="plan.json unchanged by reused update",
  )
  session2.close()

  // --replan ignores the persisted plan and makes one planning call.
  let model3 = @spi.RecordingModelProvider::make(ac_caps(), [
    ac_resp(edc_plan_json(), 120, 40),
  ])
  let git3 = ac_fixture_git()
  let session3 = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git3,
    LjCompatModel::make(model3),
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
  let (io3, _out3, err3) = @cli.capturing_stdio()
  let replan_outcome = @cli.run_update_persist_fake(
    u4_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--planning", "llm", "--replan",
    ]),
    session3,
    fs,
    io3,
  )
  assert_true(
    @cli.exit_code_of(replan_outcome) == 0,
    msg="replan update exit 0, err=" + ac_dump(err3),
  )
  assert_true(
    model3.recorded_count() == 1,
    msg="--replan makes one planning call, got " +
      model3.recorded_count().to_string(),
  )
  session3.close()
}
