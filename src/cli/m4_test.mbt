// M4 (v0.1 release candidate) CLI contract tests: new flag surface, exit-code
// map, coverage/scope artifacts, init commit guidance and --force semantics.

///|
test "M4 parse: the release-candidate flag surface is accepted" {
  let f = ac_generate_flags([
    "mw", "generate", ".", "--include", "src/**", "--include", "docs/**", "--exclude",
    "vendor/**", "--package", "pkg-*", "--package", "app", "--exclude-package", "pkg-old",
    "--allow-large-repo", "--max-pages", "12", "--source-token-env", "MOONWIKI_GH_TOKEN",
  ])
  assert_true(
    f.include_globs.length() == 2,
    msg="repeatable --include collected",
  )
  assert_true(f.exclude_globs.length() == 1, msg="--exclude collected")
  assert_true(f.packages.length() == 2, msg="repeatable --package collected")
  assert_true(
    f.exclude_packages.length() == 1,
    msg="--exclude-package collected",
  )
  assert_true(f.allow_large_repo, msg="--allow-large-repo parsed")
  assert_true(f.max_pages == Some("12"), msg="--max-pages parsed")
  assert_true(
    f.source_token_env == "MOONWIKI_GH_TOKEN",
    msg="--source-token-env parsed",
  )
}

///|
test "M4: generate writes coverage.md, coverage.json and .moonwiki/scope.json" {
  let session = ac_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
  ])
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="generate exit 0, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  let coverage_md = match ac_find(files, "wiki/coverage.md") {
    Some(content) => content
    None => abort("wiki/coverage.md is missing")
  }
  assert_true(
    ac_str_contains(coverage_md, "# Coverage"),
    msg="coverage.md has the coverage title",
  )
  assert_true(
    ac_str_contains(coverage_md, "## Scope"),
    msg="coverage.md renders the scope explanation",
  )
  let coverage_json = match ac_find(files, "wiki/coverage.json") {
    Some(content) => content
    None => abort("wiki/coverage.json is missing")
  }
  assert_true(
    ac_str_contains(coverage_json, "\"schema_version\":1"),
    msg="coverage.json carries the schema version",
  )
  assert_true(
    ac_str_contains(coverage_json, "\"eligible\":"),
    msg="coverage.json carries the counts",
  )
  let scope_json = match ac_find(files, ".moonwiki/scope.json") {
    Some(content) => content
    None => abort(".moonwiki/scope.json is missing")
  }
  assert_true(
    ac_str_contains(scope_json, "\"selected_packages\":"),
    msg="scope.json lists the selected packages",
  )
  assert_true(
    ac_has_file(files, ".moonwiki/state.json"),
    msg="state.json stays the publish terminal marker",
  )
}

///|
test "M4 exit 7: every page failing on the model maps to the provider code" {
  let session = ac_session_with(
    @spi.RecordingModelProvider::make(ac_caps(), []),
  )
  let (fs, _files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--model", "model-x", "--provider", "openai-compatible",
  ])
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  assert_true(
    @cli.exit_code_of(outcome) == 7,
    msg="all pages failed -> exit 7, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
}

///|
test "M4 exit 2: --scope all without --allow-large-repo is rejected" {
  let session = ac_session()
  let (fs, _files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--model", "model-x", "--provider", "openai-compatible",
    "--scope", "all",
  ])
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  assert_true(
    @cli.exit_code_of(outcome) == 2,
    msg="scope all without the flag is a usage error",
  )
  assert_true(
    ac_lines_contain(err, "--allow-large-repo"),
    msg="the error names the required flag",
  )
}

///|
test "M4/ADR-015: --scope changed is a real incremental scope and refuses a missing state" {
  // ADR-015: `--scope changed` no longer degrades to `auto`. Without an
  // existing trusted workspace state it fails explicitly (exit 2, zero model
  // calls, no artifacts) instead of silently running a full generation.
  let model = @spi.RecordingModelProvider::make(ac_caps(), ac_script(6))
  let session = ac_session_with(model)
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--model", "model-x", "--provider", "openai-compatible",
    "--scope", "changed",
  ])
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  assert_true(
    @cli.exit_code_of(outcome) == 2,
    msg="missing state under --scope changed is exit 2, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  assert_true(
    model.recorded_count() == 0,
    msg="no model call before the state gate fails",
  )
  assert_true(files.length() == 0, msg="no artifacts written on refusal")
  assert_true(
    ac_lines_contain(err, "requires a trusted existing workspace state"),
    msg="the error gives an actionable state hint: " + ac_dump(err),
  )
  assert_true(
    !ac_lines_contain(err, "degraded to 'auto'"),
    msg="no silent auto degradation warning: " + ac_dump(err),
  )
  session.close()
}

///|
test "M4: init no longer suggests ignoring state.json" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, out, _err) = @cli.capturing_stdio()
  let outcome = @cli.run_init_fake(fs, io)
  assert_true(@cli.exit_code_of(outcome) == 0, msg="init -> exit 0")
  let gitignore = match ac_find(files, ".moonwiki/.gitignore") {
    Some(content) => content
    None => abort(".moonwiki/.gitignore is missing")
  }
  assert_true(
    !ac_str_contains(gitignore, "state.json"),
    msg="state.json is not ignored (product-spec 5.2 recommends committing it)",
  )
  assert_true(
    ac_str_contains(gitignore, "pricing.toml"),
    msg="the user-maintained price table stays ignored",
  )
  assert_true(
    ac_lines_contain(out, "Commit wiki/ and .moonwiki/state.json"),
    msg="the suggestion explicitly recommends committing state.json",
  )
}
