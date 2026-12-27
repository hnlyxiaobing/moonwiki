///|
fn sc_generate_flags(args : Array[String]) -> @cli.GenerateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Generate(f)) => f
    Ok(_) => abort("expected Generate command")
    Err(e) => abort("parse generate: " + e)
  }
}

///|
fn sc_update_flags(args : Array[String]) -> @cli.UpdateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Update(f)) => f
    Ok(_) => abort("expected Update command")
    Err(e) => abort("parse update: " + e)
  }
}

///|
fn sc_validate_flags(args : Array[String]) -> @cli.ValidateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Validate(f)) => f
    Ok(_) => abort("expected Validate command")
    Err(e) => abort("parse validate: " + e)
  }
}

///|
fn sc_find(files : Array[(String, String)], path : String) -> String? {
  for (candidate, content) in files {
    if candidate == path {
      return Some(content)
    }
  }
  None
}

///|
fn sc_set(
  files : Array[(String, String)],
  path : String,
  content : String,
) -> Unit {
  let mut i = 0
  while i < files.length() {
    if files[i].0 == path {
      files[i] = (path, content)
    }
    i = i + 1
  }
}

///|
fn sc_has_prefix_file(files : Array[(String, String)], prefix : String) -> Bool {
  for (path, _content) in files {
    if path.has_prefix(prefix) && path.has_suffix(".md") {
      return true
    }
  }
  false
}

///|
fn sc_lines_contain(lines : Array[String], needle : String) -> Bool {
  for line in lines {
    if line.contains(needle) {
      return true
    }
  }
  false
}

///|
fn sc_det_session_with(
  changed_source : Bool,
) -> @session.Session[
  @spi.FakeGitAccess,
  @spi.RecordingModelProvider,
  @spi.RecordingEmbeddingProvider,
] {
  let rfs = @cli.real_file_system()
  let fixture_files : Array[@spi.FakeFile] = []
  for rel in ca_cli_repo_files() {
    let mut content = ca_cli_read(rfs, CA_CLI_BASE + "repo/" + rel)
    if changed_source && rel == "src/ledger.mbt" {
      content = content + "\npub fn sc_extra() -> Int { 99 }\n"
    }
    fixture_files.push(@spi.FakeFile::{
      path: rel,
      content: ca_cli_bytes(content),
    })
  }
  fixture_files.push(@spi.FakeFile::{
    path: "src/main.mbt",
    content: ca_cli_bytes("pub fn main() -> Unit { () }\n"),
  })
  for name in ["a.mbt", "b.mbt", "c.mbt"] {
    let mut body = "/// Deterministic structure coverage fixture module " +
      name +
      ".\n"
    let mut idx = 0
    while idx < 72 {
      body = body +
        "pub fn " +
        name.replace_all(old=".", new="_") +
        "_fn_" +
        idx.to_string() +
        "(value : Int) -> Int {\n  value + " +
        idx.to_string() +
        "\n}\n\n"
      idx = idx + 1
    }
    fixture_files.push(@spi.FakeFile::{
      path: name,
      content: ca_cli_bytes(body),
    })
  }
  let mut adapter = "/// Adapter helpers for deterministic structure coverage.\n"
  let mut adapt_i = 0
  while adapt_i < 72 {
    adapter = adapter +
      "pub fn adapt_" +
      adapt_i.to_string() +
      "(value : Int) -> Int {\n  value + " +
      adapt_i.to_string() +
      "\n}\n\n"
    adapt_i = adapt_i + 1
  }
  let extras : Array[(String, String)] = [
    ("src/adapter.mbt", adapter),
    (
      "src/service.mbt", "/// Service layer helpers used by the fixture.\npub fn service_name() -> String {\n  \"ledger-service\"\n}\n\npub fn service_summary(values : Array[Int]) -> Int {\n  values.length()\n}\n",
    ),
    (
      "src/audit.mbt", "/// Audit helpers keep generated facts traceable.\npub fn audit_tag() -> String {\n  \"audit\"\n}\n\npub fn audit_count(items : Array[String]) -> Int {\n  items.length()\n}\n",
    ),
    (
      "src/model.mbt", "/// Model types for the sample repository.\npub enum EntryResult {\n  Ok(Int)\n  Empty\n}\n\npub fn entry_ok(value : Int) -> EntryResult {\n  Ok(value)\n}\n",
    ),
    (
      "src/util.mbt", "/// General utility functions.\npub fn clamp_value(x : Int) -> Int {\n  if x < 0 { 0 } else { x }\n}\n\npub fn pair_sum(a : Int, b : Int) -> Int {\n  a + b\n}\n",
    ),
    (
      "src/cache.mbt", "/// In-memory cache helpers.\npub fn cache_key(name : String) -> String {\n  \"cache:\" + name\n}\n\npub fn cache_enabled() -> Bool {\n  true\n}\n",
    ),
  ]
  for (path, content) in extras {
    fixture_files.push(@spi.FakeFile::{ path, content: ca_cli_bytes(content), })
  }
  let git = match @spi.FakeGitAccess::make(fixture_files, None, None) {
    Ok(value) => value
    Err(e) => abort("fixture git: " + e.message())
  }
  let model = @spi.RecordingModelProvider::make(ac_caps(), [])
  @session.Session::open(
    @session.SessionConfig::make("deterministic", "deterministic", "en"),
    git,
    model,
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
}

///|
fn sc_det_session() -> @session.Session[
  @spi.FakeGitAccess,
  @spi.RecordingModelProvider,
  @spi.RecordingEmbeddingProvider,
] {
  sc_det_session_with(false)
}

///|
fn sc_det_base_flags(complete : Bool) -> Array[String] {
  let args : Array[String] = [
    "mw", "generate", ".", "--out", "wiki", "--model", "deterministic", "--provider",
    "deterministic", "--generator", "deterministic", "--planning", "deterministic",
    "--max-pages", "30", "--no-cache", "--source-links", "none",
  ]
  if complete {
    args.push("--structure-coverage")
    args.push("complete")
  }
  args
}

///|
fn sc_update_flags_for(complete : Bool, force : Bool) -> @cli.UpdateFlags {
  let args : Array[String] = [
    "mw", "update", ".", "--model", "deterministic", "--provider", "deterministic",
    "--generator", "deterministic", "--planning", "deterministic", "--no-cache",
    "--source-links", "none",
  ]
  if complete {
    args.push("--structure-coverage")
    args.push("complete")
  }
  if force {
    args.push("--force")
  }
  sc_update_flags(args)
}

///|
test "structure coverage complete: deterministic root fixture adds Architecture and Flow and strict validates" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let session = sc_det_session()
  let (io, _out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_generate_persist_fake(
    sc_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "deterministic", "--provider",
      "deterministic", "--generator", "deterministic", "--planning", "deterministic",
      "--max-pages", "30", "--no-cache", "--source-links", "none", "--structure-coverage",
      "complete",
    ]),
    session,
    fs,
    io,
  )
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="complete deterministic generate exits 0, err=" +
      ac_dump(err) +
      " files=" +
      files.map(fn(p) { p.0 }).join(","),
  )
  assert_true(
    sc_has_prefix_file(files, "wiki/architecture/"),
    msg="architecture page published; files=" +
      files.map(fn(p) { p.0 }).join(","),
  )
  assert_true(
    sc_has_prefix_file(files, "wiki/flows/"),
    msg="flow page published",
  )
  let arch = match
    sc_find(files, "wiki/architecture/repository/repository.md") {
    Some(text) => text
    None =>
      abort(
        "architecture artifact missing; files=" +
        files.map(fn(p) { p.0 }).join(","),
      )
  }
  assert_true(
    arch.contains("```mermaid"),
    msg="architecture has system mermaid",
  )
  assert_true(arch.contains("src/ledger.mbt"), msg="architecture cites sources")
  let (io2, out2, err2) = @cli.capturing_stdio()
  let strict = @cli.run_validate_fake(
    sc_validate_flags(["mw", "validate", ".", "--out", "wiki", "--strict"]),
    fs,
    session,
    io2,
  )
  assert_true(
    @cli.exit_code_of(strict) == 0,
    msg="strict validation accepts complete mode pages, exit=" +
      @cli.exit_code_of(strict).to_string() +
      " out=" +
      ac_dump(out2) +
      " err=" +
      ac_dump(err2),
  )
  session.close()
}

///|
test "structure coverage complete: max-pages shrink keeps overview and omits compensation pages" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let session = sc_det_session()
  let (io, out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_generate_persist_fake(
    sc_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "deterministic", "--provider",
      "deterministic", "--generator", "deterministic", "--planning", "deterministic",
      "--max-pages", "1", "--allow-partial", "--no-cache", "--source-links", "none",
      "--structure-coverage", "complete",
    ]),
    session,
    fs,
    io,
  )
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="capped complete generate exits 0 with allow-partial, got " +
      @cli.exit_code_of(outcome).to_string() +
      " out=" +
      ac_dump(out) +
      " err=" +
      ac_dump(err),
  )
  assert_true(
    sc_find(files, "wiki/overview/overview.md") is Some(_),
    msg="overview survives max-pages 1",
  )
  assert_true(
    !sc_has_prefix_file(files, "wiki/architecture/repository/"),
    msg="architecture compensation omitted by cap",
  )
  assert_true(
    !sc_has_prefix_file(files, "wiki/flows/repository/"),
    msg="flow compensation omitted by cap",
  )
  session.close()
}

///|
test "structure coverage complete: incremental migration, manual edit protection, force and orphan handling" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let legacy_session = sc_det_session()
  let (io0, out0, err0) = @cli.capturing_stdio()
  let legacy_gen = @cli.run_generate_persist_fake(
    sc_generate_flags(sc_det_base_flags(false)),
    legacy_session,
    fs,
    io0,
  )
  assert_true(
    @cli.exit_code_of(legacy_gen) == 0,
    msg="legacy generate exits 0, out=" +
      ac_dump(out0) +
      " err=" +
      ac_dump(err0),
  )
  legacy_session.close()
  let legacy_state = match sc_find(files, ".moonwiki/state.json") {
    Some(text) => text
    None => abort("legacy state missing")
  }
  assert_true(
    legacy_state.contains("\"overview\""),
    msg="legacy state has overview",
  )
  assert_true(
    !legacy_state.contains("architecture/repository"),
    msg="legacy state has no synthetic architecture",
  )
  let prev_text = sc_find(files, "wiki/overview/overview.md").unwrap_or("")
  let upd_session = sc_det_session()
  let (io1, out1, err1) = @cli.capturing_stdio()
  let migrated = @cli.run_update_persist_fake(
    sc_update_flags_for(true, false),
    upd_session,
    fs,
    io1,
  )
  assert_true(
    @cli.exit_code_of(migrated) == 0,
    msg="legacy->complete update exits 0, out=" +
      ac_dump(out1) +
      " err=" +
      ac_dump(err1),
  )
  assert_true(
    sc_lines_contain(out1, "regenerated: 2"),
    msg="two synthetic pages generated: " + ac_dump(out1),
  )
  assert_true(
    sc_lines_contain(out1, "preserved: 1"),
    msg="overview preserved: " + ac_dump(out1),
  )
  assert_true(
    sc_find(files, "wiki/overview/overview.md") == Some(prev_text),
    msg="legacy overview bytes stay identical",
  )
  assert_true(
    sc_find(files, "wiki/architecture/repository/repository.md") is Some(_),
    msg="architecture generated after migration",
  )
  assert_true(
    sc_find(files, "wiki/flows/repository/repository.md") is Some(_),
    msg="flow generated after migration",
  )
  let state_text = sc_find(files, ".moonwiki/state.json").unwrap_or("")
  let state = match @session.parse_workspace_state(state_text) {
    Ok(value) => value
    Err(e) => abort("state parse: " + e.message())
  }
  assert_eq(state.pages.length(), 3)
  assert_true(state.complete, msg="migrated state complete")
  upd_session.close()

  let arch_path = "wiki/architecture/repository/repository.md"
  let manual = "# Hand edited architecture\n\nManual review note.\n"
  sc_set(files, arch_path, manual)
  let edit_session = sc_det_session_with(true)
  let (io2, out2, err2) = @cli.capturing_stdio()
  let edited = @cli.run_update_persist_fake(
    sc_update_flags_for(true, false),
    edit_session,
    fs,
    io2,
  )
  assert_true(
    @cli.exit_code_of(edited) == 0,
    msg="manual edit update exits 0, out=" +
      ac_dump(out2) +
      " err=" +
      ac_dump(err2),
  )
  assert_true(
    sc_lines_contain(out2, "needs_review: 1"),
    msg="manual edit reported for review: " + ac_dump(out2),
  )
  assert_true(
    sc_lines_contain(err2, "manual edit preserved"),
    msg="warning names preserved manual edit: " + ac_dump(err2),
  )
  assert_true(
    sc_find(files, arch_path) == Some(manual),
    msg="manual architecture edit preserved",
  )
  assert_true(
    sc_find(files, ".moonwiki/state.json")
    .unwrap_or("")
    .contains("\"pending_regeneration\":true"),
    msg="manual page state is pending regeneration",
  )
  edit_session.close()

  let force_session = sc_det_session_with(true)
  let (io3, out3, err3) = @cli.capturing_stdio()
  let forced = @cli.run_update_persist_fake(
    sc_update_flags_for(true, true),
    force_session,
    fs,
    io3,
  )
  assert_true(
    @cli.exit_code_of(forced) == 0,
    msg="forced update exits 0, out=" + ac_dump(out3) + " err=" + ac_dump(err3),
  )
  assert_true(
    sc_lines_contain(out3, "needs_review: 0"),
    msg="force clears manual review: " + ac_dump(out3),
  )
  assert_true(
    sc_find(files, arch_path) != Some(manual),
    msg="--force overwrites manual architecture page",
  )
  force_session.close()

  let orphan_session = sc_det_session_with(true)
  let (io4, out4, err4) = @cli.capturing_stdio()
  let orphaned = @cli.run_update_persist_fake(
    sc_update_flags_for(false, false),
    orphan_session,
    fs,
    io4,
  )
  assert_true(
    @cli.exit_code_of(orphaned) == 0,
    msg="complete->legacy update exits 0, out=" +
      ac_dump(out4) +
      " err=" +
      ac_dump(err4),
  )
  assert_true(
    sc_lines_contain(out4, "orphans: 2"),
    msg="synthetic pages become orphans: " + ac_dump(out4),
  )
  assert_true(
    sc_lines_contain(err4, "page no longer planned (file left untouched)"),
    msg="orphan warning emitted: " + ac_dump(err4),
  )
  assert_true(
    sc_find(files, arch_path) is Some(_),
    msg="orphan architecture file left untouched",
  )
  let orphan_state_text = sc_find(files, ".moonwiki/state.json").unwrap_or("")
  let orphan_state = match @session.parse_workspace_state(orphan_state_text) {
    Ok(value) => value
    Err(e) => abort("orphan state parse: " + e.message())
  }
  assert_eq(orphan_state.pages.length(), 1)
  orphan_session.close()
}

///|
test "structure coverage complete: missing state path performs an announced full rebuild" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let session = sc_det_session()
  let (io, out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_update_persist_fake(
    sc_update_flags_for(true, false),
    session,
    fs,
    io,
  )
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="no-state complete update exits 0, out=" +
      ac_dump(out) +
      " err=" +
      ac_dump(err),
  )
  assert_true(
    sc_lines_contain(err, "no workspace state") &&
    sc_lines_contain(err, "full rebuild"),
    msg="missing state path announced: " + ac_dump(err),
  )
  assert_true(
    sc_lines_contain(out, "regenerated: 3"),
    msg="all three pages generated: " + ac_dump(out),
  )
  assert_true(
    sc_find(files, "wiki/architecture/repository/repository.md") is Some(_),
    msg="architecture generated from missing state",
  )
  assert_true(
    sc_find(files, "wiki/flows/repository/repository.md") is Some(_),
    msg="flow generated from missing state",
  )
  session.close()
}
