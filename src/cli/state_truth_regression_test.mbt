///|
fn st_session_with(
  git : @spi.FakeGitAccess,
  model : @spi.RecordingModelProvider,
) -> @session.Session[
  @spi.FakeGitAccess,
  LjCompatModel,
  @spi.RecordingEmbeddingProvider,
] {
  @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git,
    LjCompatModel::make(model),
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
}

///|
fn st_first_page_path(files : Array[(String, String)]) -> String {
  for (path, content) in files {
    if path.has_prefix("wiki/") &&
      path.has_suffix(".md") &&
      !path.has_suffix("/SUMMARY.md") &&
      !path.has_suffix("/wiki.md") &&
      !path.has_suffix("/coverage.md") &&
      !@cli.is_directory_index_content(content) {
      return path
    }
  }
  abort("no generated page found")
}

///|
fn st_state_page(
  state : @session.WorkspaceState,
  page_id : String,
) -> @session.WorkspaceStatePage? {
  for page in state.pages {
    if page.page_id == page_id {
      return Some(page)
    }
  }
  None
}

///|
fn st_parse_state(files : Array[(String, String)]) -> @session.WorkspaceState {
  let text = match ac_find(files, ".moonwiki/state.json") {
    Some(value) => value
    None => abort("state.json missing")
  }
  match @session.parse_workspace_state(text) {
    Ok(state) => state
    Err(e) => abort("state parse failed: " + e.message())
  }
}

///|
test "BUG-006: failed update keeps the stale page artifact and navigation link" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let model1 = @spi.RecordingModelProvider::make(ac_caps(), ac_script(6))
  let session1 = st_session_with(
    u4_git("export function a() { return 1; }\n", []),
    model1,
  )
  let (io0, _out0, err0) = @cli.capturing_stdio()
  let gen = @cli.run_generate_persist_fake(
    ac_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible",
    ]),
    session1,
    fs,
    io0,
  )
  assert_true(
    @cli.exit_code_of(gen) == 0,
    msg="baseline generate exits 0: " + ac_dump(err0),
  )
  let before : Array[(String, String)] = []
  for pair in files {
    if pair.0.has_prefix("wiki/") &&
      pair.0.has_suffix(".md") &&
      !pair.0.has_suffix("/SUMMARY.md") &&
      !pair.0.has_suffix("/wiki.md") &&
      !pair.0.has_suffix("/coverage.md") &&
      !@cli.is_directory_index_content(pair.1) {
      before.push(pair)
    }
  }
  assert_true(before.length() == 3, msg="three baseline pages")
  session1.close()
  let model2 = @spi.RecordingModelProvider::make(ac_caps(), [])
  let session2 = st_session_with(
    u4_git("export function a() { return 9; }\n", []),
    model2,
  )
  let (io1, out1, err1) = @cli.capturing_stdio()
  let updated = @cli.run_update_persist_fake(
    u4_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
    ]),
    session2,
    fs,
    io1,
  )
  assert_true(
    @cli.exit_code_of(updated) == 0,
    msg="partial update with preserved pages is not a total failure, got " +
      @cli.exit_code_of(updated).to_string() +
      " out=" +
      ac_dump(out1) +
      " err=" +
      ac_dump(err1),
  )
  assert_true(
    ac_lines_contain(err1, "failed page keeps last published artifact (stale)"),
    msg="stale artifact warning is emitted: " + ac_dump(err1),
  )
  let summary = match ac_find(files, "wiki/SUMMARY.md") {
    Some(text) => text
    None => abort("SUMMARY.md missing")
  }
  let mut links = 0
  for line in summary.split("\n") {
    if line.trim().has_prefix("- [") {
      links = links + 1
    }
  }
  assert_eq(links, 3, msg="SUMMARY keeps all three page links: " + summary)
  for pair in before {
    match ac_find(files, pair.0) {
      Some(content) => {
        assert_eq(
          content,
          pair.1,
          msg="failed page keeps its old artifact: " + pair.0,
        )
        assert_false(
          content.contains("generation failed"),
          msg="no failed placeholder published for " + pair.0,
        )
      }
      None => fail("page artifact disappeared after failed update: " + pair.0)
    }
  }
  let report = match ac_find(files, "wiki/report.json") {
    Some(text) => text
    None => abort("report.json missing")
  }
  assert_true(
    report.contains("\"partial\":true"),
    msg="report marks the partial failure: " + report,
  )
  assert_true(
    report.contains("\"status\":\"failed\""),
    msg="report page outcome is failed: " + report,
  )
  let state = st_parse_state(files)
  let mut saw_failed_pending = false
  for page in state.pages {
    if page.pending_regeneration {
      saw_failed_pending = true
    }
  }
  assert_true(saw_failed_pending, msg="failed page needs regeneration in state")
  session2.close()
}

///|
test "BUG-007: single-file state makes a later update rewrite wiki.md" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let model1 = @spi.RecordingModelProvider::make(ac_caps(), ac_script(6))
  let session1 = st_session_with(
    u4_git("export function a() { return 1; }\n", []),
    model1,
  )
  let (io0, _out0, err0) = @cli.capturing_stdio()
  let gen = @cli.run_generate_persist_fake(
    ac_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--single-file",
    ]),
    session1,
    fs,
    io0,
  )
  assert_true(
    @cli.exit_code_of(gen) == 0,
    msg="single-file generate exits 0: " + ac_dump(err0),
  )
  let state1 = st_parse_state(files)
  assert_true(
    state1.single_file == Some(true),
    msg="single-file flag recorded additively in state",
  )
  match ac_find(files, "wiki/wiki.md") {
    Some(content) =>
      assert_true(content.contains("# MoonWiki"), msg="initial wiki.md exists")
    None => abort("wiki.md missing after single-file generate")
  }
  session1.close()
  let updated_page = "# Updated A\n\nSee [README.md](README.md) for the project overview.\n\nUPDATEDPAGEMARKER\n\n```mermaid\nflowchart TD\n  A --> B\n```\n"
  let model2 = @spi.RecordingModelProvider::make(ac_caps(), [
    ac_resp(updated_page, 100, 50),
  ])
  let session2 = st_session_with(
    u4_git("export function a() { return 2; }\n", []),
    model2,
  )
  let (io1, out1, err1) = @cli.capturing_stdio()
  let updated = @cli.run_update_persist_fake(
    u4_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
    ]),
    session2,
    fs,
    io1,
  )
  assert_true(
    @cli.exit_code_of(updated) == 0,
    msg="update after single-file generate exits 0, got " +
      @cli.exit_code_of(updated).to_string() +
      " out=" +
      ac_dump(out1) +
      " err=" +
      ac_dump(err1),
  )
  let state2 = st_parse_state(files)
  assert_true(
    state2.single_file == Some(true),
    msg="update preserves the single-file state flag",
  )
  let merged = match ac_find(files, "wiki/wiki.md") {
    Some(content) => content
    None => abort("wiki.md missing after update")
  }
  assert_true(
    merged.contains("UPDATEDPAGEMARKER"),
    msg="update refreshed wiki.md from the final page set: " + merged,
  )
  session2.close()
}

///|
test "BUG-008: validate fails exit 6 on a manually edited state page with a single hint" {
  let session = ac_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io0, _out0, err0) = @cli.capturing_stdio()
  let gen = @cli.run_generate_persist_fake(
    ac_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible",
    ]),
    session,
    fs,
    io0,
  )
  assert_true(
    @cli.exit_code_of(gen) == 0,
    msg="generate exits 0: " + ac_dump(err0),
  )
  let page_path = st_first_page_path(files)
  let original = match ac_find(files, page_path) {
    Some(text) => text
    None => abort("page missing")
  }
  let edited = original + "\n\nManual review note added by a human.\n"
  gc_set_file(files, page_path, edited)
  let (io1, out1, err1) = @cli.capturing_stdio()
  let validate = @cli.run_validate_fake(
    ac_validate_flags(["mw", "validate", ".", "--out", "wiki"]),
    fs,
    session,
    io1,
  )
  assert_true(
    @cli.exit_code_of(validate) == 6,
    msg="manual edit must fail validate with exit 6, got " +
      @cli.exit_code_of(validate).to_string() +
      " out=" +
      ac_dump(out1) +
      " err=" +
      ac_dump(err1),
  )
  assert_true(
    ac_lines_contain(err1, "error: manual-edit:"),
    msg="manual edit diagnostic present: " + ac_dump(err1),
  )
  assert_true(
    ac_lines_contain(err1, "content hash mismatch"),
    msg="hash mismatch reason present: " + ac_dump(err1),
  )
  let mut hints = 0
  for line in err1 {
    if line.contains("hint: run mw update --force") {
      hints = hints + 1
    }
  }
  assert_eq(hints, 1, msg="force hint emitted once: " + ac_dump(err1))
  assert_true(
    ac_lines_contain(out1, "is_ok: false"),
    msg="summary marks failure: " + ac_dump(out1),
  )
  assert_true(
    ac_lines_contain(out1, "error_pages: 1"),
    msg="manual edit page counted as error: " + ac_dump(out1),
  )
  let (io2, out2, err2) = @cli.capturing_stdio()
  let json_validate = @cli.run_validate_fake(
    ac_validate_flags(["mw", "validate", ".", "--out", "wiki", "--json"]),
    fs,
    session,
    io2,
  )
  assert_true(
    @cli.exit_code_of(json_validate) == 6,
    msg="json validate exit 6: " + ac_dump(err2),
  )
  assert_true(
    out2.length() == 1 &&
    out2[0].contains("\"exit_status\":6") &&
    out2[0].contains("\"is_ok\":false") &&
    out2[0].contains("\"error_pages\":1"),
    msg="json summary reflects manual-edit failure: " + ac_dump(out2),
  )
  session.close()
}

///|
test "BUG-009: generate manual preservation records pending state and keeps old IR" {
  let rfs = @cli.real_file_system()
  let body = ca_cli_trim_end(
    ca_cli_read(rfs, CA_CLI_BASE + "replay/overview.json"),
  )
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (s0, _m0) = gc_llm_session(body, 1)
  let (c0, o0, e0) = gc_run_generate(
    gc_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible",
    ]),
    s0,
    fs,
  )
  gc_assert_ok(c0, o0, e0, "baseline generate")
  let state0 = gc_parse_state(files)
  let overview0 = match st_state_page(state0, "overview") {
    Some(page) => page
    None => abort("overview state page missing")
  }
  let ir_path = ".moonwiki/ir/overview/overview.json"
  let ir_before = match gc_find_file(files, ir_path) {
    Some(text) => text
    None => abort("initial IR sidecar missing")
  }
  let manual = "# Hand edited\n\nMy preserved manual notes.\n"
  gc_set_file(files, "wiki/overview/overview.md", manual)
  let (s1, _m1) = gc_llm_session(body, 1)
  let (c1, o1, e1) = gc_run_generate(
    gc_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible",
    ]),
    s1,
    fs,
  )
  gc_assert_ok(c1, o1, e1, "generate preserving manual edit")
  assert_true(
    gc_warning_has(e1, "preserved manual edit"),
    msg="manual preservation warning: " + ac_dump(e1),
  )
  assert_eq(gc_page_text(files), manual, msg="manual body kept on disk")
  let state1 = gc_parse_state(files)
  assert_false(
    state1.complete,
    msg="preserved manual pending page leaves state incomplete",
  )
  let overview1 = match st_state_page(state1, "overview") {
    Some(page) => page
    None => abort("overview state page missing after second generate")
  }
  assert_true(
    overview1.pending_regeneration,
    msg="preserved page is pending regeneration",
  )
  assert_true(
    gc_state_text(files).contains("\"status\":\"pending\""),
    msg="state records pending status",
  )
  assert_eq(
    overview1.observed_hash,
    Some(@session.page_content_digest(manual)),
    msg="observed hash matches the preserved body",
  )
  assert_eq(
    overview1.last_generated_hash,
    overview0.last_generated_hash,
    msg="last generated hash keeps the previous generated body hash",
  )
  match gc_find_file(files, ir_path) {
    Some(text) =>
      assert_eq(
        text,
        ir_before,
        msg="new IR sidecar must not replace the old one",
      )
    None => fail("old IR sidecar was removed")
  }
  let (vc, vo, ve) = gc_run_validate(
    gc_validate_flags(["mw", "validate", ".", "--out", "wiki"]),
    s1,
    fs,
  )
  assert_eq(vc, 6, msg="pending preserved page fails validate")
  assert_true(
    gc_warning_has(ve, "error: manual-edit:"),
    msg="manual edit diagnostic: " + ac_dump(ve),
  )
  assert_true(
    gc_warning_has(ve, "pending_regeneration"),
    msg="pending reason surfaced: " + ac_dump(ve),
  )
  assert_true(
    gc_warning_has(ve, "hint: run mw update --force"),
    msg="force hint surfaced: " + ac_dump(ve),
  )
  assert_false(
    ac_lines_contain(vo, "is_ok: true"),
    msg="validate summary is not ok: " + ac_dump(vo),
  )
  s0.close()
  s1.close()
}
