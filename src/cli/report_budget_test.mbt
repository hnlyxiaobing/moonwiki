///|
fn rrb_seed_price_table(files : Array[(String, String)]) -> Unit {
  files.push(
    (
      ".moonwiki/pricing.toml",
      "updated_at = \"1780000000000\"\n\n" +
      "[models.\"model-x\"]\n" +
      "input_usd_per_million = 10\n" +
      "output_usd_per_million = 10\n",
    ),
  )
}

///|
fn rrb_file(files : Array[(String, String)], path : String) -> String? {
  for (candidate, content) in files {
    if candidate == path {
      return Some(content)
    }
  }
  None
}

///|
test "cli generate persists the price-table provenance and the 80% warning" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  rrb_seed_price_table(files)
  let (session, model) = budget_session()
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = must_generate([
    "mw", "generate", ".", "--model", "model-x", "--max-cost", "1.0",
  ])
  let outcome = @cli.run_generate_persist_with_context_fake(
    flags, session, fs, io,
  )
  let calls = model.recorded_count()
  session.close()
  assert_true(calls >= 1, msg="at least one page was generated")
  assert_true(
    @cli.exit_code_of(outcome) == 5,
    msg="budget cap stops gracefully (exit 5), got " +
      @cli.exit_code_of(outcome).to_string(),
  )
  let report = match rrb_file(files, "wiki/report.json") {
    Some(content) => content
    None => abort("report.json is missing from the publish group")
  }
  assert_true(
    report.contains(
      "\"pricing\":{\"source\":\".moonwiki/pricing.toml\",\"updated_at\":\"1780000000000\"}",
    ),
    msg="report.json names the price table and its update time: " + report,
  )
  assert_true(
    report.contains("budget warning: cost "),
    msg="report.json carries the cost-cap warning: " + report,
  )
  assert_true(
    report.contains("reached 80% of --max-cost"),
    msg="report.json carries the threshold text: " + report,
  )
  assert_true(
    any_contains(err, "reached 80% of --max-cost"),
    msg="the 80% warning reaches stderr",
  )
}

///|
test "cli generate without a price table writes an explicit null provenance" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (session, _model) = budget_session()
  let (io, _out, _err) = @cli.capturing_stdio()
  let flags = must_generate(["mw", "generate", ".", "--model", "model-x"])
  let outcome = @cli.run_generate_persist_with_context_fake(
    flags, session, fs, io,
  )
  session.close()
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="unpriced clean run exits 0, got " +
      @cli.exit_code_of(outcome).to_string(),
  )
  let report = match rrb_file(files, "wiki/report.json") {
    Some(content) => content
    None => abort("report.json is missing from the publish group")
  }
  assert_true(
    report.contains("\"pricing\":null"),
    msg="no price table => report.json must not claim a pricing source: " +
      report,
  )
  assert_true(
    !report.contains("budget warning:"),
    msg="no cap configured => no threshold warning",
  )
}
