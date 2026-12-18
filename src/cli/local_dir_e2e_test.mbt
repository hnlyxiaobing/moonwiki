// ADR-015: end-to-end coverage of a non-Git local directory through the CLI
// entries. The fixture repository bytes are copied from the checked-in
// citation-acceptance repo into a real temp directory WITHOUT a `.git` entry;
// the model is the offline replay model. Covers generate, update (0 model calls
// on no change), validate --strict, search, index rebuild and the pre-model
// rejection of `--source-links remote`.

///|
fn ld_parent(path : String) -> String {
  let unified = path.replace_all(old="\\", new="/")
  let mut last = -1
  let mut i = 0
  while i < unified.length() {
    if unified.at(i) == '/' {
      last = i
    }
    i = i + 1
  }
  if last > 0 {
    unified[:last].to_owned()
  } else {
    "."
  }
}

///|
fn ld_write(rfs : @cli.RealFileSystem, path : String, content : String) -> Unit {
  let parent = ld_parent(path)
  if !@cli.real_fs_mkdir_p(rfs, parent) {
    abort("create parent directory " + parent)
  }
  if !@cli.real_fs_write(rfs, path, content) {
    abort("write " + path)
  }
}

///|
fn ld_generate_flags(args : Array[String]) -> @cli.GenerateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Generate(f)) => f
    Ok(_) => abort("expected Generate command")
    Err(e) => abort("parse generate: " + e)
  }
}

///|
fn ld_update_flags(args : Array[String]) -> @cli.UpdateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Update(f)) => f
    Ok(_) => abort("expected Update command")
    Err(e) => abort("parse update: " + e)
  }
}

///|
fn ld_index_flags(args : Array[String]) -> @cli.IndexFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Index(f)) => f
    Ok(_) => abort("expected Index command")
    Err(e) => abort("parse index: " + e)
  }
}

///|
fn ld_search_flags(args : Array[String]) -> @cli.SearchFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Search(f)) => f
    Ok(_) => abort("expected Search command")
    Err(e) => abort("parse search: " + e)
  }
}

///|
fn ld_validate_flags(args : Array[String]) -> @cli.ValidateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Validate(f)) => f
    Ok(_) => abort("expected Validate command")
    Err(e) => abort("parse validate: " + e)
  }
}

///|
fn ld_copy_tree_to_fake(
  rfs : @cli.RealFileSystem,
  fake_files : Array[(String, String)],
  ws : String,
  rel : String,
  depth : Int32,
) -> Unit {
  if depth > 16 {
    return
  }
  let full = ws + "/" + rel
  for name in @cli.real_fs_list_dir(rfs, full) {
    let child_rel = rel + "/" + name
    match @cli.real_fs_read(rfs, ws + "/" + child_rel) {
      Some(content) => fake_files.push((child_rel, content))
      None =>
        if child_rel != ".moonwiki/index" &&
          !child_rel.has_prefix(".moonwiki/index/") {
          ld_copy_tree_to_fake(rfs, fake_files, ws, child_rel, depth + 1)
        }
    }
  }
}

///|
fn ld_local_source(root : String, subdir : String) -> @spi.Source {
  match @session.make_local_source(root, subdir) {
    Ok(s) => s
    Err(e) => abort("local source fixture: " + e.message())
  }
}

///|
test "ADR-015 local non-git directory: generate/update/validate/search/index rebuild" {
  let rfs = @cli.real_file_system()
  let root = pub_temp_root("moonwiki-adr015-local-e2e")
  let src = root + "/repo"
  let ws = root + "/ws"
  assert_true(@cli.real_fs_mkdir_p(rfs, ws), msg="workspace root")
  assert_true(@cli.real_fs_mkdir_p(rfs, src), msg="source root")
  for rel in ca_cli_repo_files() {
    let content = ca_cli_read(rfs, CA_CLI_BASE + "repo/" + rel)
    ld_write(rfs, src + "/" + rel, content)
  }
  assert_true(
    !@cli.real_fs_exists(rfs, src + "/.git"),
    msg="fixture source is a non-Git directory",
  )
  let body = ca_cli_trim_end(
    ca_cli_read(rfs, CA_CLI_BASE + "replay/overview.json"),
  )
  // 1. generate (replay model) against the non-git directory.
  let model = CaCliReplayModel::make(body)
  let git_access = match
    @session.make_git_access(
      ld_local_source(src, ""),
      @session.RemoteSettings::none(),
    ) {
    Ok(g) => g
    Err(e) => abort("local git access: " + e.message())
  }
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "zh"),
    git_access,
    model,
    @spi.RecordingEmbeddingProvider::make(ca_cli_emb_caps(), []),
  )
  let (gio, _gout, gerr) = @cli.capturing_stdio()
  let gen_outcome = @cli.run_generate_persist_real(
    ld_generate_flags([
      "mw", "generate", src, "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible",
    ]),
    session,
    rfs,
    gio,
    ws,
  )
  assert_true(
    @cli.exit_code_of(gen_outcome) == 0,
    msg="local generate exits 0, got " +
      @cli.exit_code_of(gen_outcome).to_string() +
      " err=" +
      ac_dump(gerr),
  )
  assert_true(model.recorded_count() == 1, msg="one model call for one page")
  session.close()
  let page = match @cli.real_fs_read(rfs, ws + "/wiki/overview/overview.md") {
    Some(text) => text
    None => abort("generated page missing")
  }
  assert_true(
    page.contains("commit: \"local-directory-no-commit\""),
    msg="frontmatter records the explicit missing-commit marker (ADR-015)",
  )
  assert_true(
    !page.contains("commit: \"local\""),
    msg="frontmatter never claims ambiguous commit: local",
  )
  let report = match @cli.real_fs_read(rfs, ws + "/wiki/report.json") {
    Some(text) => text
    None => abort("report.json missing")
  }
  assert_true(report.contains("\"commit\":null"), msg="report commit is null")
  assert_true(
    report.contains("\"commit_reason\":\"local-directory-no-commit\""),
    msg="report records commit_reason: " + report,
  )
  let state_text = match @cli.real_fs_read(rfs, ws + "/.moonwiki/state.json") {
    Some(text) => text
    None => abort("state.json missing")
  }
  assert_true(state_text.contains("\"commit\":null"), msg="state commit null")
  assert_true(
    state_text.contains("\"commit_reason\":\"local-directory-no-commit\""),
    msg="state records commit_reason (ADR-015): " + state_text,
  )
  let index_manifest = match
    @cli.real_fs_read(rfs, ws + "/.moonwiki/index/manifest.json") {
    Some(text) => text
    None => abort("index manifest missing")
  }
  assert_true(
    index_manifest.contains("\"commit\":null"),
    msg="index manifest commit null",
  )
  assert_true(
    index_manifest.contains("\"commit_reason\":\"local-directory-no-commit\""),
    msg="index manifest records commit_reason: " + index_manifest,
  )
  // 2. update with no changes: exits 0 with zero model calls.
  let update_model = CaCliReplayModel::make(body)
  let update_git = match
    @session.make_git_access(
      ld_local_source(src, ""),
      @session.RemoteSettings::none(),
    ) {
    Ok(g) => g
    Err(e) => abort("update git access: " + e.message())
  }
  let update_session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "zh"),
    update_git,
    update_model,
    @spi.RecordingEmbeddingProvider::make(ca_cli_emb_caps(), []),
  )
  let (uio, _uout, uerr) = @cli.capturing_stdio()
  let upd_outcome = @cli.run_update_persist_real(
    ld_update_flags([
      "mw", "update", src, "--model", "model-x", "--provider", "openai-compatible",
    ]),
    update_session,
    rfs,
    uio,
    ws,
  )
  assert_true(
    @cli.exit_code_of(upd_outcome) == 0,
    msg="local update exits 0, got " +
      @cli.exit_code_of(upd_outcome).to_string() +
      " err=" +
      ac_dump(uerr),
  )
  assert_true(
    update_model.recorded_count() == 0,
    msg="no-change local update makes zero model calls",
  )
  update_session.close()
  // 3. validate --strict over the published wiki + state mirrored into the
  // in-memory FS seam (the CLI validate entry reads pages/state relative to
  // the workspace root; the snapshot itself is rebuilt from the real non-git
  // source through the real GitCliAccess session).
  let (fake_fs, fake_files, _fake_dirs) = @cli.fake_file_system()
  fake_files.push((".moonwiki/state.json", state_text))
  ld_copy_tree_to_fake(rfs, fake_files, ws, "wiki", 0)
  ld_copy_tree_to_fake(rfs, fake_files, ws, ".moonwiki/ir", 0)
  let validate_git = match
    @session.make_git_access(
      ld_local_source(src, ""),
      @session.RemoteSettings::none(),
    ) {
    Ok(g) => g
    Err(e) => abort("validate git access: " + e.message())
  }
  let validate_session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "zh"),
    validate_git,
    @session.make_offline_model(),
    @session.make_offline_embedding(),
  )
  let (vio, vout, verr) = @cli.capturing_stdio()
  let val_outcome = @cli.run_validate_fake(
    ld_validate_flags(["mw", "validate", src, "--out", "wiki", "--strict"]),
    fake_fs,
    validate_session,
    vio,
  )
  assert_true(
    @cli.exit_code_of(val_outcome) == 0,
    msg="local validate --strict exits 0, got " +
      @cli.exit_code_of(val_outcome).to_string() +
      " out=" +
      ac_dump(vout) +
      " err=" +
      ac_dump(verr),
  )
  assert_true(
    ac_dump(vout).contains("is_ok: true"),
    msg="strict validate reports is_ok: true: " + ac_dump(vout),
  )
  validate_session.close()
  // 4. search on the non-git directory with a missing prebuilt index: falls
  // back to scanning the source snapshot and still returns hits.
  let search_git = match
    @session.make_git_access(
      ld_local_source(src, ""),
      @session.RemoteSettings::none(),
    ) {
    Ok(g) => g
    Err(e) => abort("search git access: " + e.message())
  }
  let search_session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "zh"),
    search_git,
    @session.make_offline_model(),
    @session.make_offline_embedding(),
  )
  let (sio, sout, serr) = @cli.capturing_stdio()
  let search_outcome = @cli.run_search_real(
    ld_search_flags([
      "mw",
      "search",
      "ledger",
      src,
      "--index",
      ws + "/.moonwiki/no-such-index",
      "--json",
    ]),
    search_session,
    rfs,
    sio,
  )
  search_session.close()
  assert_true(
    @cli.exit_code_of(search_outcome) == 0,
    msg="local search exits 0, got " +
      @cli.exit_code_of(search_outcome).to_string() +
      " err=" +
      ac_dump(serr),
  )
  assert_true(
    ac_dump(sout).contains("\"hit_details\":["),
    msg="search emits hit_details: " + ac_dump(sout),
  )
  // 5. index rebuild on the non-git directory.
  let index_git = match
    @session.make_git_access(
      ld_local_source(src, ""),
      @session.RemoteSettings::none(),
    ) {
    Ok(g) => g
    Err(e) => abort("index git access: " + e.message())
  }
  let index_session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "zh"),
    index_git,
    @session.make_offline_model(),
    @session.make_offline_embedding(),
  )
  let (iio, _iout, ierr) = @cli.capturing_stdio()
  let idx_outcome = @cli.run_rebuild_index_persist_real(
    ld_index_flags(["mw", "index", "rebuild", src]),
    index_session,
    rfs,
    iio,
    ws,
  )
  assert_true(
    @cli.exit_code_of(idx_outcome) == 0,
    msg="local index rebuild exits 0, got " +
      @cli.exit_code_of(idx_outcome).to_string() +
      " err=" +
      ac_dump(ierr),
  )
  index_session.close()
  let rebuilt_manifest = match
    @cli.real_fs_read(rfs, ws + "/.moonwiki/index/manifest.json") {
    Some(text) => text
    None => abort("rebuilt index manifest missing")
  }
  assert_true(
    rebuilt_manifest.contains("\"commit_reason\":\"local-directory-no-commit\""),
    msg="rebuilt index manifest records commit_reason: " + rebuilt_manifest,
  )
  // 6. --source-links remote fails before any model call (exit 2).
  let remote_model = CaCliReplayModel::make(body)
  let remote_git = match
    @session.make_git_access(
      ld_local_source(src, ""),
      @session.RemoteSettings::none(),
    ) {
    Ok(g) => g
    Err(e) => abort("remote-reject git access: " + e.message())
  }
  let remote_session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "zh"),
    remote_git,
    remote_model,
    @spi.RecordingEmbeddingProvider::make(ca_cli_emb_caps(), []),
  )
  let (rio, _rout, rerr) = @cli.capturing_stdio()
  let reject_outcome = @cli.run_generate_persist_real(
    ld_generate_flags([
      "mw", "generate", src, "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--source-links", "remote", "--source-base", "https://example.com/org/repo",
    ]),
    remote_session,
    rfs,
    rio,
    root + "/ws-remote-reject",
  )
  assert_true(
    @cli.exit_code_of(reject_outcome) == 2,
    msg="remote source links on a local snapshot exit 2, got " +
      @cli.exit_code_of(reject_outcome).to_string() +
      " err=" +
      ac_dump(rerr),
  )
  assert_true(
    remote_model.recorded_count() == 0,
    msg="remote rejection happens before any model call",
  )
  assert_true(
    !@cli.real_fs_exists(rfs, root + "/ws-remote-reject/wiki"),
    msg="remote rejection writes no wiki artifact",
  )
  assert_true(
    ac_dump(rerr).contains("resolved commit"),
    msg="remote rejection explains the missing commit: " + ac_dump(rerr),
  )
  // update with remote source links is rejected the same way (zero model).
  let (ruio, _ruout, ruer) = @cli.capturing_stdio()
  let reject_update = @cli.run_update_persist_real(
    ld_update_flags([
      "mw", "update", src, "--model", "model-x", "--provider", "openai-compatible",
      "--source-links", "remote", "--source-base", "https://example.com/org/repo",
    ]),
    remote_session,
    rfs,
    ruio,
    root + "/ws-remote-update",
  )
  assert_true(
    @cli.exit_code_of(reject_update) == 2,
    msg="update remote source links on a local snapshot exit 2, got " +
      @cli.exit_code_of(reject_update).to_string() +
      " err=" +
      ac_dump(ruer),
  )
  assert_true(
    remote_model.recorded_count() == 0,
    msg="update remote rejection happens before any model call",
  )
  assert_true(
    !@cli.real_fs_exists(rfs, root + "/ws-remote-update/wiki"),
    msg="update remote rejection writes no wiki artifact",
  )
  assert_true(
    ac_dump(ruer).contains("resolved commit"),
    msg="update remote rejection explains the missing commit: " + ac_dump(ruer),
  )
  remote_session.close()
}
