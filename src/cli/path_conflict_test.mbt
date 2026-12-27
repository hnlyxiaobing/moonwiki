///|
fn conflict_fixture() -> Array[@spi.FakeFile] {
  [
    ac_file("moon.mod", "name = \"demo/conflict\"\n"),
    ac_file(
      "README.md", "# Conflict fixture\n\nTwo package roots share one slug.\n",
    ),
    ac_file("packages/foo_bar/package.json", "{\n  \"name\": \"foo_bar\"\n}\n"),
    ac_file(
      "packages/foo_bar/src/foo_bar.mbt", "pub fn foo_bar() -> Int { 1 }\n",
    ),
    ac_file("packages/foo-bar/package.json", "{\n  \"name\": \"foo-bar\"\n}\n"),
    ac_file(
      "packages/foo-bar/src/foo_bar.mbt", "pub fn foo-bar() -> Int { 2 }\n",
    ),
  ]
}

///|
fn conflict_session(
  fixture : Array[@spi.FakeFile],
) -> (
  @session.Session[
    @spi.FakeGitAccess,
    LjCompatModel,
    @spi.RecordingEmbeddingProvider,
  ],
  @spi.RecordingModelProvider,
) {
  let git = ac_must_spi(
    @spi.FakeGitAccess::make(fixture, None, None),
    "conflict git",
  )
  let model = @spi.RecordingModelProvider::make(ac_caps(), [])
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git,
    LjCompatModel::make(model),
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
  (session, model)
}

///|
test "generate rejects slug path conflicts at plan time before any model call" {
  let (session, model) = conflict_session(conflict_fixture())
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
  ])
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  assert_true(
    @cli.exit_code_of(outcome) == 2,
    msg="conflicting page paths are exit 2, got " +
      @cli.exit_code_of(outcome).to_string() +
      " out=" +
      ac_dump(out) +
      " err=" +
      ac_dump(err),
  )
  assert_true(
    ac_lines_contain(
      err, "planned page paths conflict after slug normalization",
    ),
    msg="error names the path conflict: " + ac_dump(err),
  )
  assert_true(
    ac_lines_contain(err, "modules/packages/foo-bar/foo-bar.md"),
    msg="error names the conflicting path: " + ac_dump(err),
  )
  assert_true(
    ac_lines_contain(err, "packages/foo_bar") &&
    ac_lines_contain(err, "packages/foo-bar"),
    msg="error names both conflicting pages: " + ac_dump(err),
  )
  assert_true(
    model.recorded_count() == 0,
    msg="path conflict is rejected before any model call",
  )
  assert_true(files.length() == 0, msg="no artifacts written on path conflict")
  assert_true(
    !ac_lines_contain(out, "run_finished"),
    msg="no run_finished event for a rejected plan: " + ac_dump(out),
  )
  session.close()
}

///|
test "update rejects slug path conflicts at plan time before any model call" {
  let (session, model) = conflict_session(conflict_fixture())
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, out, err) = @cli.capturing_stdio()
  let flags = match
    @cli.parse_args([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
    ]) {
    Ok(@cli.Command::Update(f)) => f
    Ok(_) => abort("expected Update command")
    Err(e) => abort("parse update: " + e)
  }
  let outcome = @cli.run_update_persist_fake(flags, session, fs, io)
  assert_true(
    @cli.exit_code_of(outcome) == 2,
    msg="update conflicting page paths is exit 2, got " +
      @cli.exit_code_of(outcome).to_string() +
      " out=" +
      ac_dump(out) +
      " err=" +
      ac_dump(err),
  )
  assert_true(
    ac_lines_contain(
      err, "planned page paths conflict after slug normalization",
    ),
    msg="update error names the path conflict: " + ac_dump(err),
  )
  assert_true(
    model.recorded_count() == 0,
    msg="update path conflict is rejected before any model call",
  )
  assert_true(files.length() == 0, msg="update path conflict writes nothing")
  assert_true(
    !ac_lines_contain(out, "run_finished"),
    msg="no run_finished event for a rejected update plan: " + ac_dump(out),
  )
  session.close()
}
