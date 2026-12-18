// End-to-end AC-4 tests for the incremental `mw update` path (task-5).
//
// Offline only: every phase uses an spi `FakeGitAccess` snapshot (no real
// repository, no network), a scripted `RecordingModelProvider` wrapped by
// `LjCompatModel` (ADR-010 PageJson fixture adapter; no real model),
// the in-memory `FakeFileSystem` (no real disk writes) and captured stdio.
// Run ids and `generated_at` are fixed constants in the cli, so the output is
// deterministic across runs.
//
// The state-v1 baseline is written by the runner itself in phase 1 (a full
// rebuild) and then read back in the following phases, so the test exercises the
// real read -> fingerprint -> incremental -> transactional publish loop:
//   * phase 1 (no state)      -> full rebuild, explicit "full rebuild" warning;
//   * phase 2 (no change)     -> 0 model calls, no_change: true, state unchanged;
//   * phase 3 (one file)      -> exactly one page regenerated, others preserved;
//   * phase 4 (new file)      -> the owning page is regenerated (added file);
//   * phase 5 (manual edit)   -> preserved + needs_review; --force overwrites.
//
// This file is a blackbox test in the cli test target; the `ac_*` fixtures from
// ac_test.mbt are shared through that target.

// ---------------------------------------------------------------------------
// Fixtures
// ---------------------------------------------------------------------------

///|
/// The update command flags (a real, persisting run: no --dry-run).
fn u4_update_flags(args : Array[String]) -> @cli.UpdateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Update(f)) => f
    Ok(_) => abort("expected Update command")
    Err(e) => abort("parse update: " + e)
  }
}

///|
/// A three-package fixture repository (the same shape the AC-1 tests use) with
/// an optional replacement for `packages/a/src/a.mbt` and optional extra files.
/// The `.mbt` sources are what give FakeGitAccess a chunkable language, so each
/// page has real PageJson evidence under ADR-010.
fn u4_git(
  a_content : String,
  extra : Array[@spi.FakeFile],
) -> @spi.FakeGitAccess {
  let files : Array[@spi.FakeFile] = [
    ac_file("README.md", "# Demo\n\nA demo repository used offline.\n"),
    ac_file("packages/a/package.json", "{\"name\":\"a\"}"),
    ac_file("packages/a/src/a.mbt", a_content),
    // ADR-019 C0 fixture migration: JSON chunks are no longer dropped, so each
    // package carries an extra source file to keep the ADR-017 gate above 60%.
    ac_file("packages/a/src/a_extra.mbt", "pub fn a_extra() -> Int { 11 }\n"),
    ac_file("packages/b/package.json", "{\"name\":\"b\"}"),
    ac_file("packages/b/src/b.mbt", "pub fn b() -> Int { 2 }\n"),
    ac_file("packages/b/src/b_extra.mbt", "pub fn b_extra() -> Int { 22 }\n"),
    ac_file("packages/c/package.json", "{\"name\":\"c\"}"),
    ac_file("packages/c/src/c.mbt", "pub fn c() -> Int { 3 }\n"),
    ac_file("packages/c/src/c_extra.mbt", "pub fn c_extra() -> Int { 33 }\n"),
  ]
  for file in extra {
    files.push(file)
  }
  ac_must_spi(@spi.FakeGitAccess::make(files, None, None), "fake git")
}

///|
/// The number of published page files under `out_dir`.
fn u4_page_file_count(
  files : Array[(String, String)],
  out_dir : String,
) -> Int32 {
  let prefix = out_dir + "/"
  let mut count : Int32 = 0
  for (path, content) in files {
    if path.has_prefix(prefix) &&
      path.has_suffix(".md") &&
      !path.has_suffix("/SUMMARY.md") &&
      !path.has_suffix("/wiki.md") &&
      !path.has_suffix("/coverage.md") &&
      !@cli.is_directory_index_content(content) {
      count = count + 1
    }
  }
  count
}

///|
/// The published state text (aborts when the state is missing).
fn u4_state_text(files : Array[(String, String)]) -> String {
  match ac_find(files, ".moonwiki/state.json") {
    Some(text) => text
    None => abort("the update must publish .moonwiki/state.json")
  }
}

// ---------------------------------------------------------------------------
// AC-4: incremental update end to end
// ---------------------------------------------------------------------------

///|
test "AC-4: update reads state, makes zero model calls on no change and only regenerates affected pages" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let base_args = [
    "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
  ]
  // ---- Phase 1: no state -> explicit full rebuild -------------------------
  let model1 = @spi.RecordingModelProvider::make(ac_caps(), ac_script(6))
  let git1 = u4_git("export function a() { return 1; }\n", [])
  let embedding1 = @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), [])
  let session1 = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git1,
    LjCompatModel::make(model1),
    embedding1,
  )
  let (io1, _out1, err1) = @cli.capturing_stdio()
  let outcome1 = @cli.run_update_persist_fake(
    u4_update_flags(base_args),
    session1,
    fs,
    io1,
  )
  assert_true(
    @cli.exit_code_of(outcome1) == 0,
    msg="first update rebuilds and exits 0, got " +
      @cli.exit_code_of(outcome1).to_string() +
      " err=" +
      ac_dump(err1),
  )
  let calls1 = model1.recorded_count()
  assert_true(
    calls1 == 3,
    msg="full rebuild generates every planned page, got " + calls1.to_string(),
  )
  assert_true(
    ac_lines_contain(err1, "full rebuild"),
    msg="the missing-state path is announced explicitly: " + ac_dump(err1),
  )
  let state1 = u4_state_text(files)
  assert_true(
    ac_str_contains(state1, "\"schema_version\":1"),
    msg="state v1 published as the terminal marker",
  )
  assert_true(
    u4_page_file_count(files, "wiki") == 3,
    msg="three page artifacts published",
  )
  session1.close()

  // ---- Phase 2: no change -> 0 model calls --------------------------------
  let model2 = @spi.RecordingModelProvider::make(ac_caps(), [])
  let git2 = u4_git("export function a() { return 1; }\n", [])
  let session2 = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git2,
    LjCompatModel::make(model2),
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
  let (io2, out2, err2) = @cli.capturing_stdio()
  let outcome2 = @cli.run_update_persist_fake(
    u4_update_flags(base_args),
    session2,
    fs,
    io2,
  )
  assert_true(
    @cli.exit_code_of(outcome2) == 0,
    msg="no-change update exits 0, got " +
      @cli.exit_code_of(outcome2).to_string() +
      " err=" +
      ac_dump(err2),
  )
  // AC-4 evidence: the no-change rerun performs ZERO generation model calls.
  assert_true(
    model2.recorded_count() == 0,
    msg="AC-4: a no-change update performs 0 model calls, got " +
      model2.recorded_count().to_string(),
  )
  assert_true(
    ac_lines_contain(out2, "no_change: true"),
    msg="the no-change run reports it: " + ac_dump(out2),
  )
  assert_true(
    ac_lines_contain(out2, "regenerated: 0"),
    msg="nothing regenerated: " + ac_dump(out2),
  )
  assert_true(
    u4_state_text(files) == state1,
    msg="a no-change run keeps the committed state byte-identical",
  )
  session2.close()

  // ---- Phase 3: one file changed -> only the affected page ---------------
  // Same byte length so the plan token estimate does not move either.
  let model3 = @spi.RecordingModelProvider::make(ac_caps(), ac_script(2))
  let git3 = u4_git("export function a() { return 9; }\n", [])
  let session3 = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git3,
    LjCompatModel::make(model3),
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
  let (io3, out3, err3) = @cli.capturing_stdio()
  let outcome3 = @cli.run_update_persist_fake(
    u4_update_flags(base_args),
    session3,
    fs,
    io3,
  )
  assert_true(
    @cli.exit_code_of(outcome3) == 0,
    msg="one-file update exits 0, got " +
      @cli.exit_code_of(outcome3).to_string() +
      " err=" +
      ac_dump(err3),
  )
  assert_true(
    model3.recorded_count() == 1,
    msg="AC-4: only the affected page regenerates, got " +
      model3.recorded_count().to_string(),
  )
  assert_true(
    ac_lines_contain(out3, "regenerated: 1"),
    msg="one page regenerated: " + ac_dump(out3),
  )
  assert_true(
    ac_lines_contain(out3, "preserved: 2"),
    msg="the other two pages are preserved: " + ac_dump(out3),
  )
  assert_true(
    ac_lines_contain(out3, "no_change: false"),
    msg="a changed run is not a no-change run",
  )
  let state3 = u4_state_text(files)
  let parsed3 = match @session.parse_workspace_state(state3) {
    Ok(state) => state
    Err(e) => abort("published state must decode: " + e.message())
  }
  assert_true(parsed3.pages.length() == 3, msg="state still covers every page")
  assert_true(
    parsed3.complete,
    msg="an incremental run with only preserved pages is still complete",
  )
  session3.close()

  // ---- Phase 4: a new file under packages/a -> owning page regenerates ---
  let new_file = ac_file(
    "packages/a/src/added.ts", "export function added() { return 4; }\n",
  )
  let model4 = @spi.RecordingModelProvider::make(ac_caps(), ac_script(2))
  let git4 = u4_git("export function a() { return 9; }\n", [new_file])
  let session4 = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git4,
    LjCompatModel::make(model4),
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
  let (io4, out4, err4) = @cli.capturing_stdio()
  let outcome4 = @cli.run_update_persist_fake(
    u4_update_flags(base_args),
    session4,
    fs,
    io4,
  )
  assert_true(
    @cli.exit_code_of(outcome4) == 0,
    msg="added-file update exits 0, got " +
      @cli.exit_code_of(outcome4).to_string() +
      " err=" +
      ac_dump(err4),
  )
  assert_true(
    model4.recorded_count() == 1,
    msg="a file added to a package regenerates its page, got " +
      model4.recorded_count().to_string(),
  )
  assert_true(
    ac_lines_contain(out4, "regenerated: 1"),
    msg="only the owning page regenerated: " + ac_dump(out4),
  )
  session4.close()
}

///|
test "AC-4: a manually edited page is preserved by default and reviewed, --force overwrites it" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let base_args = [
    "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
  ]
  // First run: full rebuild.
  let model1 = @spi.RecordingModelProvider::make(ac_caps(), ac_script(6))
  let git1 = u4_git("export function a() { return 1; }\n", [])
  let session1 = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git1,
    LjCompatModel::make(model1),
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
  let (io1, _out1, err1) = @cli.capturing_stdio()
  let outcome1 = @cli.run_update_persist_fake(
    u4_update_flags(base_args),
    session1,
    fs,
    io1,
  )
  assert_true(
    @cli.exit_code_of(outcome1) == 0,
    msg="full rebuild exits 0, err=" + ac_dump(err1),
  )
  session1.close()
  // A user edits one published page (its file name is the deterministic slug).
  let mut edited_path = ""
  for (path, content) in files {
    if (
        path.has_suffix("/packages/b/b.md") || path.has_suffix("-packages-b.md")
      ) &&
      content.length() > 0 {
      edited_path = path
    }
  }
  assert_true(
    edited_path.length() > 0,
    msg="the packages/b page artifact exists",
  )
  let mut i = 0
  while i < files.length() {
    if files[i].0 == edited_path {
      files[i] = (edited_path, "# Hand edited\n\nMy own review notes.\n")
    }
    i = i + 1
  }
  // A different package changes, so the run has real work to do while the
  // manual edit must be protected.
  let model2 = @spi.RecordingModelProvider::make(ac_caps(), ac_script(2))
  let git2 = u4_git("export function a() { return 5; }\n", [])
  let session2 = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git2,
    LjCompatModel::make(model2),
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
  let (io2, out2, err2) = @cli.capturing_stdio()
  let outcome2 = @cli.run_update_persist_fake(
    u4_update_flags(base_args),
    session2,
    fs,
    io2,
  )
  assert_true(
    @cli.exit_code_of(outcome2) == 0,
    msg="manual-edit update exits 0, got " +
      @cli.exit_code_of(outcome2).to_string() +
      " err=" +
      ac_dump(err2),
  )
  assert_true(
    model2.recorded_count() == 1,
    msg="only the changed package regenerates; the manual edit is not overwritten",
  )
  assert_true(
    ac_lines_contain(out2, "needs_review: 1"),
    msg="the preserved manual edit is reported for review: " + ac_dump(out2),
  )
  assert_true(
    ac_lines_contain(err2, "manual edit preserved"),
    msg="the review requirement is a visible diagnostic: " + ac_dump(err2),
  )
  // The user's content is still on disk, untouched.
  let mut manual_kept = false
  for (_path, content) in files {
    if content == "# Hand edited\n\nMy own review notes.\n" {
      manual_kept = true
    }
  }
  assert_true(manual_kept, msg="the manual edit is preserved, not overwritten")
  let state2 = u4_state_text(files)
  assert_true(
    ac_str_contains(state2, "\"pending_regeneration\":true"),
    msg="the manual edit is recorded as pending regeneration: " + state2,
  )
  assert_true(
    ac_str_contains(state2, "\"complete\":false"),
    msg="an unreviewed manual edit keeps the workspace incomplete",
  )
  session2.close()
  // --force overwrites the manual edit.
  let model3 = @spi.RecordingModelProvider::make(ac_caps(), ac_script(2))
  let git3 = u4_git("export function a() { return 5; }\n", [])
  let session3 = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git3,
    LjCompatModel::make(model3),
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
  let (io3, out3, err3) = @cli.capturing_stdio()
  let outcome3 = @cli.run_update_persist_fake(
    u4_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--force",
    ]),
    session3,
    fs,
    io3,
  )
  assert_true(
    @cli.exit_code_of(outcome3) == 0,
    msg="forced update exits 0, got " +
      @cli.exit_code_of(outcome3).to_string() +
      " err=" +
      ac_dump(err3),
  )
  assert_true(
    model3.recorded_count() == 1,
    msg="--force regenerates the manually edited page",
  )
  assert_true(
    ac_lines_contain(out3, "needs_review: 0"),
    msg="nothing needs review after the forced overwrite: " + ac_dump(out3),
  )
  let mut forced_overwritten = true
  for (_path, content) in files {
    if content == "# Hand edited\n\nMy own review notes.\n" {
      forced_overwritten = false
    }
  }
  assert_true(forced_overwritten, msg="--force overwrote the manual edit")
  session3.close()
}

///|
test "AC-4: a corrupt workspace state stops update before any model call and is preserved" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push((".moonwiki/state.json", "{ not json"))
  let model = @spi.RecordingModelProvider::make(ac_caps(), ac_script(3))
  let git = u4_git("export function a() { return 1; }\n", [])
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git,
    LjCompatModel::make(model),
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
  let (io, _out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_update_persist_fake(
    u4_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
    ]),
    session,
    fs,
    io,
  )
  assert_true(
    @cli.exit_code_of(outcome) == 2,
    msg="a corrupt state is a configuration error (exit 2), got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  assert_true(
    model.recorded_count() == 0,
    msg="no model call before the state is understood",
  )
  assert_true(
    ac_lines_contain(err, "rebuild"),
    msg="the error names the rebuild path: " + ac_dump(err),
  )
  // The corrupt file is preserved for diagnosis.
  let mut preserved = false
  for (path, content) in files {
    if path == ".moonwiki/state.json" && content == "{ not json" {
      preserved = true
    }
  }
  assert_true(preserved, msg="the corrupt state was not silently rewritten")
  session.close()
}

///|
test "AC-4: a wiki generated by mw generate updates with zero model calls when nothing changed" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  // 1. mw generate publishes the wiki + state.
  let generate_model = @spi.RecordingModelProvider::make(
    ac_caps(),
    ac_script(6),
  )
  let generate_session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    u4_git("export function a() { return 1; }\n", []),
    LjCompatModel::make(generate_model),
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
  let (gen_io, _gen_out, gen_err) = @cli.capturing_stdio()
  let gen_flags = match
    @cli.parse_args([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x",
    ]) {
    Ok(@cli.Command::Generate(f)) => f
    Ok(_) => abort("expected Generate command")
    Err(e) => abort("parse generate: " + e)
  }
  let gen_outcome = @cli.run_generate_persist_fake(
    gen_flags, generate_session, fs, gen_io,
  )
  assert_true(
    @cli.exit_code_of(gen_outcome) == 0,
    msg="generate exits 0, err=" + ac_dump(gen_err),
  )
  generate_session.close()
  let state_after_generate = u4_state_text(files)
  // 2. The very next update over the unchanged repository makes 0 calls: the
  //    state written by generate is a valid incremental baseline.
  let update_model = @spi.RecordingModelProvider::make(ac_caps(), [])
  let update_session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    u4_git("export function a() { return 1; }\n", []),
    LjCompatModel::make(update_model),
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
  let (upd_io, upd_out, upd_err) = @cli.capturing_stdio()
  let outcome = @cli.run_update_persist_fake(
    u4_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
    ]),
    update_session,
    fs,
    upd_io,
  )
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="update after generate exits 0, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(upd_err),
  )
  assert_true(
    update_model.recorded_count() == 0,
    msg="generate -> update with no change is 0 model calls, got " +
      update_model.recorded_count().to_string(),
  )
  assert_true(
    ac_lines_contain(upd_out, "no_change: true"),
    msg="the update recognises the generated state as complete: " +
      ac_dump(upd_out),
  )
  assert_true(
    u4_state_text(files) == state_after_generate,
    msg="the no-change update leaves the generate-written state untouched",
  )
  update_session.close()
}
