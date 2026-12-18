// End-to-end CLI tests for ADR-015: default coverage contraction writes the
// deterministic other-modules index page, report/coverage scope fields, keeps
// exit 4 without --allow-partial, and passes strict validate.

///|
fn omc_package_files(name : String, readme : String) -> Array[@spi.FakeFile] {
  [
    ac_file(
      "packages/" + name + "/package.json",
      "{\"name\":\"" + name + "\",\"description\":\"Package " + name + "\"}\n",
    ),
    ac_file("packages/" + name + "/README.md", readme),
    ac_file(
      "packages/" + name + "/src/" + name + ".mbt",
      "pub fn " + name + "() -> Int { 1 }\n",
    ),
    ac_file(
      "packages/" + name + "/src/" + name + "_b.mbt",
      "pub fn " + name + "_b() -> Int { 2 }\n",
    ),
    // ADR-019 C0 fixture migration: JSON chunks are no longer dropped, so two
    // more source files keep the ADR-017 source-citation ratio above 60%.
    ac_file(
      "packages/" + name + "/src/" + name + "_c.mbt",
      "pub fn " + name + "_c() -> Int { 3 }\n",
    ),
    ac_file(
      "packages/" + name + "/src/" + name + "_d.mbt",
      "pub fn " + name + "_d() -> Int { 4 }\n",
    ),
  ]
}

///|
fn omc_fixture_files() -> Array[@spi.FakeFile] {
  let files : Array[@spi.FakeFile] = []
  for name in ["p1", "p2", "p3", "p4", "p5"] {
    let readme = "Module " +
      name +
      " README summary.\n\nBody for " +
      name +
      ".\n"
    for file in omc_package_files(name, readme) {
      files.push(file)
    }
  }
  files
}

///|
fn omc_session(
  files : Array[@spi.FakeFile],
) -> (
  @session.Session[
    @spi.FakeGitAccess,
    LjCompatModel,
    @spi.RecordingEmbeddingProvider,
  ],
  @spi.RecordingModelProvider,
) {
  let git = ac_must_spi(@spi.FakeGitAccess::make(files, None, None), "fake git")
  let model = @spi.RecordingModelProvider::make(ac_caps(), ac_script(8))
  let embedding = @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), [])
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git,
    LjCompatModel::make(model),
    embedding,
  )
  (session, model)
}

///|
test "ADR-015 CLI: contraction generates the index page, report/coverage fields and keeps exit 4" {
  let files = omc_fixture_files()
  let (session, model) = omc_session(files)
  let (fs, published, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
    "--max-pages", "4",
  ])
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  assert_true(
    @cli.exit_code_of(outcome) == 4,
    msg="contracted run without --allow-partial exits 4, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  assert_true(
    model.recorded_count() == 3,
    msg="model calls exclude the synthetic index, got " +
      model.recorded_count().to_string(),
  )
  let index_md = match
    ac_find(published, "wiki/index/other-modules/other-modules.md") {
    Some(content) => content
    None => abort("other-modules index page missing")
  }
  assert_true(ac_str_contains(index_md, "# 其他模块索引"), msg=index_md)
  assert_true(
    ac_str_contains(index_md, "mw generate . --package 'packages/p4'"),
    msg="index page carries the exact inclusion command",
  )
  assert_true(
    ac_str_contains(index_md, "mw generate . --package 'packages/p5'"),
    msg="index page lists both excluded packages",
  )
  assert_true(
    ac_str_contains(index_md, "Module p5 README summary"),
    msg="index page carries the README summary",
  )
  assert_true(
    ac_has_file(
      published, ".moonwiki/ir/index/other-modules/other-modules.json",
    ),
    msg="index page has an IR sidecar",
  )
  let report = match ac_find(published, "wiki/report.json") {
    Some(content) => content
    None => abort("report.json missing")
  }
  assert_true(
    ac_str_contains(report, "\"scope_contracted\":true"),
    msg="report scope_contracted true",
  )
  assert_true(
    ac_str_contains(
      report, "\"listed_packages\":[\"packages/p4\",\"packages/p5\"]",
    ),
    msg="report listed_packages: " + report,
  )
  assert_true(
    ac_str_contains(report, "\"listed\":2"),
    msg="report package_visibility listed count: " + report,
  )
  assert_true(
    ac_str_contains(report, "mw generate . --package 'packages/p4'"),
    msg="report carries the actionable contraction warning",
  )
  let coverage_md = match ac_find(published, "wiki/coverage.md") {
    Some(content) => content
    None => abort("coverage.md missing")
  }
  assert_true(
    ac_str_contains(coverage_md, "## 范围说明"),
    msg="coverage.md has the scope explanation section",
  )
  assert_true(
    ac_str_contains(coverage_md, "scope_contracted: true"),
    msg="coverage.md records scope_contracted",
  )
  assert_true(
    ac_str_contains(coverage_md, "listed_packages: 2"),
    msg="coverage.md records listed count",
  )
  assert_true(
    ac_str_contains(coverage_md, "mw generate . --package 'packages/p5'"),
    msg="coverage.md lists exact inclusion command",
  )
  let coverage_json = match ac_find(published, "wiki/coverage.json") {
    Some(content) => content
    None => abort("coverage.json missing")
  }
  assert_true(
    ac_str_contains(coverage_json, "\"scope_contracted\":true"),
    msg="coverage.json records scope_contracted",
  )
  assert_true(
    ac_str_contains(
      coverage_json, "\"listed_packages\":[\"packages/p4\",\"packages/p5\"]",
    ),
    msg="coverage.json lists excluded packages",
  )
  let scope_json = match ac_find(published, ".moonwiki/scope.json") {
    Some(content) => content
    None => abort("scope.json missing")
  }
  assert_true(
    !ac_str_contains(scope_json, ".moonwiki/other-modules"),
    msg="scope.json does not treat the synthetic index as a package",
  )
  // --allow-partial accepts the contracted scope (exit 0) and strict validate
  // accepts the published workspace including the synthetic index page.
  let (session2, model2) = omc_session(files)
  let (fs2, published2, _dirs2) = @cli.fake_file_system()
  let (io2, _out2, err2) = @cli.capturing_stdio()
  let partial_flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
    "--max-pages", "4", "--allow-partial",
  ])
  let partial_outcome = @cli.run_generate_persist_fake(
    partial_flags, session2, fs2, io2,
  )
  assert_true(
    @cli.exit_code_of(partial_outcome) == 0,
    msg="--allow-partial exits 0, got " +
      @cli.exit_code_of(partial_outcome).to_string() +
      " err=" +
      ac_dump(err2),
  )
  assert_true(
    model2.recorded_count() == 3,
    msg="--allow-partial still calls the model only for deep pages",
  )
  assert_true(
    ac_has_file(published2, "wiki/index/other-modules/other-modules.md"),
    msg="index page published on accepted partial run",
  )
  let (io3, out3, err3) = @cli.capturing_stdio()
  let strict = @cli.run_validate_fake(
    ac_validate_flags(["mw", "validate", ".", "--out", "wiki", "--strict"]),
    fs2,
    session2,
    io3,
  )
  assert_true(
    @cli.exit_code_of(strict) == 0,
    msg="strict validate passes with index page, got exit " +
      @cli.exit_code_of(strict).to_string() +
      " out=" +
      ac_dump(out3) +
      " err=" +
      ac_dump(err3),
  )
  assert_true(!ac_lines_contain(err3, "error:"), msg=ac_dump(err3))
  session.close()
  session2.close()
}

///|
test "ADR-015 CLI: --max-pages 30 full coverage writes no index page" {
  let files = omc_fixture_files()
  let (session, model) = omc_session(files)
  let (fs, published, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
    "--max-pages", "30",
  ])
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="full coverage exits 0, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  assert_true(
    model.recorded_count() == 5,
    msg="all five packages use the model",
  )
  assert_true(
    !ac_has_file(published, "wiki/index/other-modules/other-modules.md"),
    msg="no other-modules index under full coverage",
  )
  let report = match ac_find(published, "wiki/report.json") {
    Some(content) => content
    None => abort("report.json missing")
  }
  assert_true(
    ac_str_contains(report, "\"scope_contracted\":false"),
    msg="full coverage not contracted",
  )
  assert_true(
    ac_str_contains(report, "\"listed_packages\":[]"),
    msg="no listed packages",
  )
  let coverage_md = match ac_find(published, "wiki/coverage.md") {
    Some(content) => content
    None => abort("coverage.md missing")
  }
  assert_true(
    !ac_str_contains(coverage_md, "## 范围说明"),
    msg="coverage.md has no contraction noise when full",
  )
  session.close()
}

///|
test "ADR-015 CLI: dry-run --json reports scope_contracted, listed packages and command" {
  let files = omc_fixture_files()
  let (session, _model) = omc_session(files)
  let (fs, _published, _dirs) = @cli.fake_file_system()
  let (io, out, _err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
    "--max-pages", "4", "--allow-partial", "--dry-run", "--json",
  ])
  let (outcome, lines) = @cli.run_generate_persist_json_capture_fake(
    flags, session, fs, io,
  )
  assert_true(@cli.exit_code_of(outcome) == 0, msg="dry-run json exits 0")
  assert_true(out.length() == 1, msg="one terminal run_finished line")
  let summary = out[0]
  assert_true(
    ac_str_contains(summary, "\"kind\":\"run_finished\""),
    msg=summary,
  )
  assert_true(
    ac_str_contains(summary, "\"scope_contracted\":true"),
    msg="dry-run reports scope_contracted: " + summary,
  )
  assert_true(
    ac_str_contains(
      summary, "\"listed_packages\":[\"packages/p4\",\"packages/p5\"]",
    ),
    msg="dry-run reports listed packages: " + summary,
  )
  assert_true(
    ac_str_contains(summary, "\"plan_total\":6"),
    msg="dry-run reports plan_total including the synthetic index: " + summary,
  )
  assert_true(
    ac_str_contains(summary, "\"plan_included\":4"),
    msg="dry-run reports plan_included: " + summary,
  )
  assert_true(
    ac_str_contains(summary, "mw generate . --package 'packages/p4'"),
    msg="dry-run warning carries exact command: " + summary,
  )
  let mut events = ""
  for line in lines {
    events = events + line
  }
  assert_true(events.length() > 0, msg="progress events present")
  session.close()
}
