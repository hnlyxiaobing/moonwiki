// ADR-015 P1-2b CLI end-to-end tests for `--scope changed`: real incremental
// semantics routed through the same state-v1 engine as `mw update`, explicit
// failures on missing/corrupt/unmappable state, and layout preconditions.

///|
fn p2b_update_flags(args : Array[String]) -> @cli.UpdateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Update(f)) => f
    Ok(_) => abort("expected Update command")
    Err(e) => abort("parse update: " + e)
  }
}

///|
fn p2b_git(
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
fn p2b_session(
  git : @spi.FakeGitAccess,
  responses : Array[@spi.ModelResponse],
) -> (
  @session.Session[
    @spi.FakeGitAccess,
    LjCompatModel,
    @spi.RecordingEmbeddingProvider,
  ],
  @spi.RecordingModelProvider,
) {
  let model = @spi.RecordingModelProvider::make(ac_caps(), responses)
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
fn p2b_state_text(files : Array[(String, String)]) -> String {
  match ac_find(files, ".moonwiki/state.json") {
    Some(text) => text
    None => abort("the run must publish .moonwiki/state.json")
  }
}

///|
fn p2b_state_opt(files : Array[(String, String)]) -> String? {
  ac_find(files, ".moonwiki/state.json")
}

///|
fn p2b_page_snapshot(files : Array[(String, String)]) -> String {
  let pairs : Array[(String, String)] = []
  for (path, content) in files {
    if path.has_prefix("wiki/") &&
      path.has_suffix(".md") &&
      !path.has_suffix("/SUMMARY.md") &&
      !path.has_suffix("/coverage.md") &&
      !path.has_suffix("/wiki.md") &&
      !@cli.is_directory_index_content(content) {
      pairs.push((path, content))
    }
  }
  pairs.sort_by(fn(a : (String, String), b : (String, String)) -> Int32 {
    a.0.compare(b.0)
  })
  let mut out = ""
  for (path, content) in pairs {
    out = out + path + "\n" + content + "\n---\n"
  }
  out
}

///|
fn p2b_starts_at(text : String, index : Int32, needle : String) -> Bool {
  if index + needle.length() > text.length() {
    return false
  }
  let mut j = 0
  while j < needle.length() {
    if text.at(index + j) != needle.at(j) {
      return false
    }
    j = j + 1
  }
  true
}

///|
fn p2b_find_substring(text : String, needle : String) -> Int32? {
  let n = text.length()
  let m = needle.length()
  let mut i = 0
  while i + m <= n {
    if p2b_starts_at(text, i, needle) {
      return Some(i)
    }
    i = i + 1
  }
  None
}

///|
fn p2b_replace_first(text : String, needle : String, repl : String) -> String {
  match p2b_find_substring(text, needle) {
    Some(pos) =>
      text[:pos].to_owned() + repl + text[pos + needle.length():].to_owned()
    None => text
  }
}

///|
/// Rewrite a valid state so its `pages` object is empty. `complete` becomes
/// false so the document stays schema-valid and still represents a state with
/// no recorded pages.
fn p2b_empty_pages_state(text : String) -> String {
  let base = p2b_replace_first(text, "\"complete\":true", "\"complete\":false")
  let marker = "\"pages\":{"
  match p2b_find_substring(base, marker) {
    Some(pos) =>
      // `pages` is the last field in the canonical JSON: drop the object body.
      base[:pos].to_owned() + "\"pages\":{}}"
    None => abort("state JSON has no pages field")
  }
}

///|
/// Rewrite a valid state so every page's recorded `deps` array is empty.
fn p2b_empty_deps_state(text : String) -> String {
  let mut out = ""
  let n = text.length()
  let marker = "\"deps\":["
  let mut i = 0
  while i < n {
    if p2b_starts_at(text, i, marker) {
      out = out + "\"deps\":[]"
      let mut j = i + marker.length()
      while j < n && text.at(j) != ']' {
        j = j + 1
      }
      i = j + 1
    } else {
      out = out + text[i:i + 1].to_owned()
      i = i + 1
    }
  }
  out
}

///|
fn p2b_replace_state(
  files : Array[(String, String)],
  new_state : String,
) -> Unit {
  let mut i = 0
  let mut replaced = false
  while i < files.length() {
    if files[i].0 == ".moonwiki/state.json" {
      files[i] = (".moonwiki/state.json", new_state)
      replaced = true
    }
    i = i + 1
  }
  if !replaced {
    abort("the fixture has no state to replace")
  }
}

///|
test "ADR-015 P1-2b: --scope changed without trusted state is exit 2, zero calls, zero writes" {
  let args = [
    "mw", "generate", ".", "--model", "model-x", "--provider", "openai-compatible",
    "--scope", "changed",
  ]
  // generate --scope changed: missing state.
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (session, model) = p2b_session(
    p2b_git("export function a() { return 1; }\n", []),
    ac_script(6),
  )
  let (io, _out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_generate_persist_fake(
    ac_generate_flags(args),
    session,
    fs,
    io,
  )
  assert_true(
    @cli.exit_code_of(outcome) == 2,
    msg="generate --scope changed missing state -> exit 2, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  assert_true(model.recorded_count() == 0, msg="no model call without state")
  assert_true(files.length() == 0, msg="no artifact written without state")
  assert_true(
    ac_lines_contain(err, "requires a trusted existing workspace state"),
    msg="actionable state hint: " + ac_dump(err),
  )
  session.close()
  // update --scope changed: missing state.
  let (ufs, ufiles, _udirs) = @cli.fake_file_system()
  let (usession, umodel) = p2b_session(
    p2b_git("export function a() { return 1; }\n", []),
    ac_script(6),
  )
  let (uio, _uout, uerr) = @cli.capturing_stdio()
  let uoutcome = @cli.run_update_persist_fake(
    p2b_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--scope", "changed",
    ]),
    usession,
    ufs,
    uio,
  )
  assert_true(
    @cli.exit_code_of(uoutcome) == 2,
    msg="update --scope changed missing state -> exit 2, got " +
      @cli.exit_code_of(uoutcome).to_string() +
      " err=" +
      ac_dump(uerr),
  )
  assert_true(umodel.recorded_count() == 0, msg="update makes no model call")
  assert_true(ufiles.length() == 0, msg="update writes no artifact")
  assert_true(
    ac_lines_contain(uerr, "requires a trusted existing workspace state"),
    msg="update gives the actionable state hint: " + ac_dump(uerr),
  )
  usession.close()
  // generate --scope changed --dry-run: same gate, still no writes/calls.
  let (dfs, dfiles, _ddirs) = @cli.fake_file_system()
  let (dsession, dmodel) = p2b_session(
    p2b_git("export function a() { return 1; }\n", []),
    ac_script(6),
  )
  let (dio, _dout, derr) = @cli.capturing_stdio()
  let doutcome = @cli.run_generate_persist_fake(
    ac_generate_flags([
      "mw", "generate", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--scope", "changed", "--dry-run",
    ]),
    dsession,
    dfs,
    dio,
  )
  assert_true(
    @cli.exit_code_of(doutcome) == 2,
    msg="dry-run missing state -> exit 2, got " +
      @cli.exit_code_of(doutcome).to_string() +
      " err=" +
      ac_dump(derr),
  )
  assert_true(dmodel.recorded_count() == 0, msg="dry-run no model call")
  assert_true(dfiles.length() == 0, msg="dry-run writes no artifact")
  assert_true(
    ac_lines_contain(derr, "requires a trusted existing workspace state"),
    msg="dry-run state hint: " + ac_dump(derr),
  )
  dsession.close()
}

///|
test "ADR-015 P1-2b: repository monorepo.scope=changed routes generate to incremental" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push((".moonwiki.toml", "[monorepo]\nscope = \"changed\"\n"))
  let (session, model) = p2b_session(
    p2b_git("export function a() { return 1; }\n", []),
    ac_script(6),
  )
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--model", "model-x", "--provider", "openai-compatible",
  ])
  let outcome = @cli.run_generate_persist_with_context_fake(
    flags, session, fs, io,
  )
  assert_true(
    @cli.exit_code_of(outcome) == 2,
    msg="config monorepo.scope=changed hits the trusted-state gate, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  assert_true(model.recorded_count() == 0, msg="no model call without state")
  assert_true(
    !ac_has_file(files, ".moonwiki/state.json"),
    msg="no state written on a refused incremental run",
  )
  assert_true(
    ac_lines_contain(err, "requires a trusted existing workspace state"),
    msg="actionable state hint: " + ac_dump(err),
  )
  session.close()
}

///|
test "ADR-015 P1-2b: --scope changed with no changes performs zero model calls and keeps artifacts byte-identical" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  // 1. Establish the workspace with a normal full generate.
  let (gen_session, gen_model) = p2b_session(
    p2b_git("export function a() { return 1; }\n", []),
    ac_script(6),
  )
  let (gen_io, _gen_out, gen_err) = @cli.capturing_stdio()
  let gen_outcome = @cli.run_generate_persist_fake(
    ac_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible",
    ]),
    gen_session,
    fs,
    gen_io,
  )
  assert_true(
    @cli.exit_code_of(gen_outcome) == 0,
    msg="initial generate exits 0, err=" + ac_dump(gen_err),
  )
  assert_true(
    gen_model.recorded_count() > 0,
    msg="initial generate calls the model",
  )
  gen_session.close()
  let state_before = p2b_state_text(files)
  let pages_before = p2b_page_snapshot(files)
  // 2. generate --scope changed immediately: no change, 0 model calls.
  let (s1, m1) = p2b_session(
    p2b_git("export function a() { return 1; }\n", []),
    [],
  )
  let (io1, _out1, err1) = @cli.capturing_stdio()
  let outcome1 = @cli.run_generate_persist_fake(
    ac_generate_flags([
      "mw", "generate", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--scope", "changed",
    ]),
    s1,
    fs,
    io1,
  )
  assert_true(
    @cli.exit_code_of(outcome1) == 0,
    msg="generate --scope changed no-change exits 0, got " +
      @cli.exit_code_of(outcome1).to_string() +
      " err=" +
      ac_dump(err1),
  )
  assert_true(
    m1.recorded_count() == 0,
    msg="no-change generate --scope changed: 0 model calls",
  )
  assert_true(
    p2b_state_text(files) == state_before,
    msg="generate --scope changed no-change keeps state byte-identical",
  )
  assert_true(
    p2b_page_snapshot(files) == pages_before,
    msg="generate --scope changed no-change keeps page bytes identical",
  )
  s1.close()
  // 3. update --scope changed immediately: same 0-call no-change behaviour.
  let (s2, m2) = p2b_session(
    p2b_git("export function a() { return 1; }\n", []),
    [],
  )
  let (io2, _out2, err2) = @cli.capturing_stdio()
  let outcome2 = @cli.run_update_persist_fake(
    p2b_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--scope", "changed",
    ]),
    s2,
    fs,
    io2,
  )
  assert_true(
    @cli.exit_code_of(outcome2) == 0,
    msg="update --scope changed no-change exits 0, got " +
      @cli.exit_code_of(outcome2).to_string() +
      " err=" +
      ac_dump(err2),
  )
  assert_true(
    m2.recorded_count() == 0,
    msg="no-change update --scope changed: 0 model calls",
  )
  assert_true(
    p2b_state_text(files) == state_before,
    msg="update --scope changed no-change keeps state byte-identical",
  )
  assert_true(
    p2b_page_snapshot(files) == pages_before,
    msg="update --scope changed no-change keeps page bytes identical",
  )
  s2.close()
}

///|
test "ADR-015 P1-2b: generate and update --scope changed regenerate only the affected page identically and pass strict validate" {
  let initial_a = "export function a() { return 1; }\n"
  let changed_a = "export function a() { return 9; }\n"
  // Two identical workspaces established by a full generate.
  let (fs_gen, files_gen, _dirs_gen) = @cli.fake_file_system()
  let (fs_upd, files_upd, _dirs_upd) = @cli.fake_file_system()
  let (g0, _gm0) = p2b_session(p2b_git(initial_a, []), ac_script(6))
  let (io_g0, _go0, err_g0) = @cli.capturing_stdio()
  let gen0 = @cli.run_generate_persist_fake(
    ac_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible",
    ]),
    g0,
    fs_gen,
    io_g0,
  )
  assert_true(
    @cli.exit_code_of(gen0) == 0,
    msg="gen workspace exits 0, err=" + ac_dump(err_g0),
  )
  g0.close()
  let (u0, _um0) = p2b_session(p2b_git(initial_a, []), ac_script(6))
  let (io_u0, _uo0, err_u0) = @cli.capturing_stdio()
  let upd0 = @cli.run_generate_persist_fake(
    ac_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible",
    ]),
    u0,
    fs_upd,
    io_u0,
  )
  assert_true(
    @cli.exit_code_of(upd0) == 0,
    msg="upd workspace exits 0, err=" + ac_dump(err_u0),
  )
  u0.close()
  // One package file changes in both workspaces.
  let (g1, gm1) = p2b_session(p2b_git(changed_a, []), ac_script(2))
  let (io_g1, out_g1, err_g1) = @cli.capturing_stdio()
  let gen1 = @cli.run_generate_persist_fake(
    ac_generate_flags([
      "mw", "generate", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--scope", "changed",
    ]),
    g1,
    fs_gen,
    io_g1,
  )
  assert_true(
    @cli.exit_code_of(gen1) == 0,
    msg="generate --scope changed exits 0, got " +
      @cli.exit_code_of(gen1).to_string() +
      " err=" +
      ac_dump(err_g1),
  )
  assert_true(
    gm1.recorded_count() == 1,
    msg="only the affected page regenerates, got " +
      gm1.recorded_count().to_string(),
  )
  assert_true(
    ac_lines_contain(out_g1, "regenerated: 1"),
    msg="generate --scope changed reports regenerated: 1: " + ac_dump(out_g1),
  )
  assert_true(
    ac_lines_contain(out_g1, "preserved: 2"),
    msg="the other two pages are preserved: " + ac_dump(out_g1),
  )
  g1.close()
  let (u1, um1) = p2b_session(p2b_git(changed_a, []), ac_script(2))
  let (io_u1, out_u1, err_u1) = @cli.capturing_stdio()
  let upd1 = @cli.run_update_persist_fake(
    p2b_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--scope", "changed",
    ]),
    u1,
    fs_upd,
    io_u1,
  )
  assert_true(
    @cli.exit_code_of(upd1) == 0,
    msg="update --scope changed exits 0, got " +
      @cli.exit_code_of(upd1).to_string() +
      " err=" +
      ac_dump(err_u1),
  )
  assert_true(
    um1.recorded_count() == 1,
    msg="update --scope changed regenerates one page",
  )
  assert_true(
    ac_lines_contain(out_u1, "regenerated: 1") &&
    ac_lines_contain(out_u1, "preserved: 2"),
    msg="update reports the same delta: " + ac_dump(out_u1),
  )
  u1.close()
  // Same correctness contract: identical states and page bytes on both paths.
  assert_true(
    p2b_state_text(files_gen) == p2b_state_text(files_upd),
    msg="generate and update --scope changed publish identical state",
  )
  assert_true(
    p2b_page_snapshot(files_gen) == p2b_page_snapshot(files_upd),
    msg="generate and update --scope changed publish identical pages",
  )
  // validate --strict passes on the incrementally updated workspace.
  let (vs, _vm) = p2b_session(p2b_git(changed_a, []), [])
  let (vio, vout, verr) = @cli.capturing_stdio()
  let validated = @cli.run_validate_fake(
    ac_validate_flags(["mw", "validate", ".", "--out", "wiki", "--strict"]),
    fs_gen,
    vs,
    vio,
  )
  assert_true(
    @cli.exit_code_of(validated) == 0,
    msg="strict validate passes after generate --scope changed, got exit " +
      @cli.exit_code_of(validated).to_string() +
      " out=" +
      ac_dump(vout) +
      " err=" +
      ac_dump(verr),
  )
  vs.close()
}

///|
test "ADR-015 P1-2b: corrupt, empty-pages and dependency-less states fail the --scope changed gate" {
  let changed_a = "export function a() { return 9; }\n"
  // 1. Corrupt state: exit 2, no model call, file preserved.
  let (cfs, cfiles, _cdirs) = @cli.fake_file_system()
  cfiles.push((".moonwiki/state.json", "{ not json"))
  let (cs, cm) = p2b_session(p2b_git(changed_a, []), ac_script(3))
  let (cio, _cout, cerr) = @cli.capturing_stdio()
  let coutcome = @cli.run_update_persist_fake(
    p2b_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--scope", "changed",
    ]),
    cs,
    cfs,
    cio,
  )
  assert_true(
    @cli.exit_code_of(coutcome) == 2,
    msg="corrupt state -> exit 2, got " +
      @cli.exit_code_of(coutcome).to_string() +
      " err=" +
      ac_dump(cerr),
  )
  assert_true(cm.recorded_count() == 0, msg="corrupt state: no model call")
  assert_true(
    ac_find(cfiles, ".moonwiki/state.json") == Some("{ not json"),
    msg="corrupt state left untouched for diagnosis",
  )
  cs.close()
  // 2. Empty-pages state: exit 2, no model call, no silent full generation.
  let (efs, efiles, _edirs) = @cli.fake_file_system()
  let (es0, _em0) = p2b_session(
    p2b_git("export function a() { return 1; }\n", []),
    ac_script(6),
  )
  let (eio0, _eo0, eerr0) = @cli.capturing_stdio()
  let e0 = @cli.run_generate_persist_fake(
    ac_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible",
    ]),
    es0,
    efs,
    eio0,
  )
  assert_true(
    @cli.exit_code_of(e0) == 0,
    msg="setup generate exits 0, err=" + ac_dump(eerr0),
  )
  es0.close()
  let valid_state = p2b_state_text(efiles)
  p2b_replace_state(efiles, p2b_empty_pages_state(valid_state))
  let empty_state = p2b_state_text(efiles)
  let (es, em) = p2b_session(p2b_git(changed_a, []), ac_script(3))
  let (eio, _eo, eerr) = @cli.capturing_stdio()
  let eoutcome = @cli.run_generate_persist_fake(
    ac_generate_flags([
      "mw", "generate", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--scope", "changed",
    ]),
    es,
    efs,
    eio,
  )
  assert_true(
    @cli.exit_code_of(eoutcome) == 2,
    msg="empty-pages state -> exit 2, got " +
      @cli.exit_code_of(eoutcome).to_string() +
      " err=" +
      ac_dump(eerr),
  )
  assert_true(em.recorded_count() == 0, msg="empty-pages state: no model call")
  assert_true(
    ac_lines_contain(eerr, "requires a trusted existing workspace state"),
    msg="empty-pages state hint: " + ac_dump(eerr),
  )
  assert_true(
    p2b_state_opt(efiles) == Some(empty_state),
    msg="empty-pages state is not silently replaced by a full generation",
  )
  es.close()
  // 3. Dependency-less state: exit 2 with the mapping hint, no model call.
  let (dfs, dfiles, _ddirs) = @cli.fake_file_system()
  let (ds0, _dm0) = p2b_session(
    p2b_git("export function a() { return 1; }\n", []),
    ac_script(6),
  )
  let (dio0, _do0, derr0) = @cli.capturing_stdio()
  let d0 = @cli.run_generate_persist_fake(
    ac_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible",
    ]),
    ds0,
    dfs,
    dio0,
  )
  assert_true(
    @cli.exit_code_of(d0) == 0,
    msg="setup generate exits 0, err=" + ac_dump(derr0),
  )
  ds0.close()
  let valid_state2 = p2b_state_text(dfiles)
  p2b_replace_state(dfiles, p2b_empty_deps_state(valid_state2))
  let nodeps_state = p2b_state_text(dfiles)
  let (ds, dm) = p2b_session(p2b_git(changed_a, []), ac_script(3))
  let (dio, _do, derr) = @cli.capturing_stdio()
  let doutcome = @cli.run_update_persist_fake(
    p2b_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--scope", "changed",
    ]),
    ds,
    dfs,
    dio,
  )
  assert_true(
    @cli.exit_code_of(doutcome) == 2,
    msg="dependency-less state -> exit 2, got " +
      @cli.exit_code_of(doutcome).to_string() +
      " err=" +
      ac_dump(derr),
  )
  assert_true(
    dm.recorded_count() == 0,
    msg="dependency-less state: no model call",
  )
  assert_true(
    ac_lines_contain(derr, "cannot reliably map previous state dependencies"),
    msg="dependency mapping hint: " + ac_dump(derr),
  )
  assert_true(
    p2b_state_opt(dfiles) == Some(nodeps_state),
    msg="dependency-less state is not silently replaced",
  )
  ds.close()
}

///|
test "ADR-015 P1-2b: --scope changed refuses non-default --out and --single-file" {
  let base_args = [
    "mw", "generate", ".", "--model", "model-x", "--provider", "openai-compatible",
    "--scope", "changed",
  ]
  // --out wiki/v2 (incremental layout is fixed at --out wiki).
  let (ofs, ofiles, _odirs) = @cli.fake_file_system()
  let (os, om) = p2b_session(
    p2b_git("export function a() { return 1; }\n", []),
    ac_script(6),
  )
  let (oio, _oout, oerr) = @cli.capturing_stdio()
  let out_args = base_args.copy()
  out_args.push("--out")
  out_args.push("wiki/v2")
  let ooutcome = @cli.run_generate_persist_fake(
    ac_generate_flags(out_args),
    os,
    ofs,
    oio,
  )
  assert_true(
    @cli.exit_code_of(ooutcome) == 2,
    msg="--out wiki/v2 with --scope changed -> exit 2, got " +
      @cli.exit_code_of(ooutcome).to_string() +
      " err=" +
      ac_dump(oerr),
  )
  assert_true(om.recorded_count() == 0, msg="no model call on layout refusal")
  assert_true(ofiles.length() == 0, msg="no artifact written on layout refusal")
  assert_true(
    ac_lines_contain(oerr, "--out wiki"),
    msg="the error names the supported --out layout: " + ac_dump(oerr),
  )
  assert_true(
    ac_lines_contain(oerr, "--scope changed"),
    msg="the error names --scope changed: " + ac_dump(oerr),
  )
  os.close()
  // --single-file with --scope changed.
  let (sfs, sfiles, _sdirs) = @cli.fake_file_system()
  let (ss, sm) = p2b_session(
    p2b_git("export function a() { return 1; }\n", []),
    ac_script(6),
  )
  let (sio, _sout, serr) = @cli.capturing_stdio()
  let sf_args = base_args.copy()
  sf_args.push("--single-file")
  let soutcome = @cli.run_generate_persist_fake(
    ac_generate_flags(sf_args),
    ss,
    sfs,
    sio,
  )
  assert_true(
    @cli.exit_code_of(soutcome) == 2,
    msg="--single-file with --scope changed -> exit 2, got " +
      @cli.exit_code_of(soutcome).to_string() +
      " err=" +
      ac_dump(serr),
  )
  assert_true(
    sm.recorded_count() == 0,
    msg="no model call on single-file refusal",
  )
  assert_true(
    sfiles.length() == 0,
    msg="no artifact written on single-file refusal",
  )
  assert_true(
    ac_lines_contain(serr, "--single-file"),
    msg="the error names --single-file: " + ac_dump(serr),
  )
  assert_true(
    ac_lines_contain(serr, "--scope changed"),
    msg="the error names --scope changed: " + ac_dump(serr),
  )
  ss.close()
}
