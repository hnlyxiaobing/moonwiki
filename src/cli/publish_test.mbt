// CLI-level tests for the durable publish wiring (task-14) plus the root-manifest
// end-to-end regression requested after task-15.
//
// The regression case reuses the `ac_*` fixtures from ac_test.mbt (blackbox test
// files in this package share one target). The durable-publish cases use the
// real file system against a fixed temporary directory: no network, no model
// call, and the fixture path is identical on every run so the scenario is
// deterministic. Interrupted transactions are created at the api/platform layer,
// never by killing a real process.

// ---------------------------------------------------------------------------
// Fixtures
// ---------------------------------------------------------------------------

///|
/// Whether `path` is absolute on the current platform (POSIX `/...` or a
/// Windows drive path such as `C:/...`).
fn pub_temp_is_absolute(path : String) -> Bool {
  if path.has_prefix("/") {
    true
  } else {
    path.length() >= 3 &&
    path.at(1) == ':' &&
    (path.at(2) == '/' || path.at(2) == '\\')
  }
}

///|
#cfg(platform="windows")
fn pub_temp_fallback() -> String {
  "C:/Windows/Temp"
}

///|
#cfg(not(platform="windows"))
fn pub_temp_fallback() -> String {
  "/tmp"
}

///|
/// A temporary directory path for the real-file-system publish tests.
///
/// Uses the platform temp directory (the only environment read here) with a
/// fixed directory name, so repeated runs exercise recovery of the previous
/// run's leftovers instead of accumulating directories. CI runners do not
/// always export `TEMP`/`TMPDIR`/`TMP`, so a missing or relative value falls
/// back to the deterministic platform temp directory instead of `"."`.
fn pub_temp_root(name : String) -> String {
  let candidates = ["TEMP", "TMPDIR", "TMP"]
  let mut base = ""
  for candidate in candidates {
    match @env.get_env_var(candidate) {
      Some(value) => if pub_temp_is_absolute(value) { base = value }
      None => ()
    }
    if base.length() > 0 {
      break
    }
  }
  if base.length() == 0 {
    base = pub_temp_fallback()
  }
  base + "/" + name
}

///|
/// A repository whose manifest is at the repository root: the plan page id is
/// the empty package root, which task-15 canonicalizes to `overview`.
fn pub_root_manifest_git() -> @spi.FakeGitAccess {
  let files : Array[@spi.FakeFile] = [
    ac_file("README.md", "# Demo\n\nA root-manifest repository used offline.\n"),
    ac_file("package.json", "{\"name\":\"root-demo\"}"),
    ac_file("src/index.ts", "export function main() { return 1; }\n"),
    ac_file("src/util.ts", "export function util() { return 2; }\n"),
    // ADR-019 C0 fixture migration: JSON chunks are no longer dropped, so two
    // more source files keep the ADR-017 gate above 60%.
    ac_file("src/extra1.ts", "export function extra1() { return 3; }\n"),
    ac_file("src/extra2.ts", "export function extra2() { return 4; }\n"),
  ]
  ac_must_spi(@spi.FakeGitAccess::make(files, None, None), "fake git")
}

///|
/// Open a Session over the given git fake with a scripted recording model wrapped
/// by the PageJson test adapter (ADR-010: legacy Markdown scripts are converted
/// to contract-compliant PageJson per request).
fn pub_session(
  git : @spi.FakeGitAccess,
) -> @session.Session[
  @spi.FakeGitAccess,
  LjCompatModel,
  @spi.RecordingEmbeddingProvider,
] {
  let model = @spi.RecordingModelProvider::make(ac_caps(), ac_script(6))
  let embedding = @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), [])
  @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git,
    LjCompatModel::make(model),
    embedding,
  )
}

// ---------------------------------------------------------------------------
// Root-manifest generate (task-15 regression, CLI level)
// ---------------------------------------------------------------------------

///|
test "AC-1 root manifest: generate publishes the canonical overview page" {
  let session = pub_session(pub_root_manifest_git())
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x",
  ])
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="root-manifest generate exits 0, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  // The root page id (empty package root) is slugged to `overview` under the
  // nested tree layout (L1-4): `overview/overview.md`.
  let page_files = ac_page_files(files, "wiki")
  assert_true(page_files.length() >= 1, msg="at least the root page is written")
  let overview_path = "wiki/overview/overview.md"
  assert_true(
    ac_has_file(files, overview_path),
    msg="root page publishes overview/overview.md; written=" +
      ac_dump(files.map(fn(pair) { pair.0 })),
  )
  // Navigation links the page and the report records the canonical page id.
  let summary = match ac_find(files, "wiki/SUMMARY.md") {
    Some(content) => content
    None => abort("SUMMARY.md is missing")
  }
  assert_true(
    ac_str_contains(summary, "(overview/overview.md)"),
    msg="navigation links the overview page: " + summary,
  )
  let report = match ac_find(files, "wiki/report.json") {
    Some(content) => content
    None => abort("report.json is missing")
  }
  assert_true(
    ac_str_contains(report, "\"planned\":[\"overview\"]"),
    msg="report plans the canonical root page id, never an empty id: " + report,
  )
  assert_true(
    !ac_str_contains(report, "\"planned\":[\"\"]"),
    msg="report contains no empty page id",
  )
  // The BM25 index side product is published in the same transaction group.
  assert_true(
    ac_has_file(files, ".moonwiki/index/chunks.jsonl"),
    msg="index artifact published",
  )
  // ADR-020: the prebuilt bm25 store files are published in the same group.
  assert_true(
    ac_has_file(files, ".moonwiki/index/bm25/manifest.json"),
    msg="bm25 manifest published",
  )
  assert_true(
    ac_has_file(files, ".moonwiki/index/bm25/docs.jsonl"),
    msg="bm25 docs published",
  )
  assert_true(
    ac_has_file(files, ".moonwiki/index/bm25/postings.jsonl"),
    msg="bm25 postings published",
  )
  session.close()
}

// ---------------------------------------------------------------------------
// Command-start recovery over the real durable transaction (task-14)
// ---------------------------------------------------------------------------

///|
test "index rebuild recovers an interrupted publish before writing (warnings, exit 0)" {
  let root = pub_temp_root("moonwiki-task14-cli-recovery")
  let fs = @cli.real_file_system()
  // Leave the leftovers of an interrupted (uncommitted) transaction: a staging
  // tree without a journal is exactly what a killed publish leaves behind.
  assert_true(
    @cli.real_fs_mkdir_p(fs, root + "/.moonwiki/txn/staging/wiki"),
    msg="seed the stale staging tree",
  )
  assert_true(
    @cli.real_fs_write(
      fs,
      root + "/.moonwiki/txn/staging/wiki/junk.md",
      "# junk\n",
    ),
    msg="seed a stale staged artifact",
  )
  let session = pub_session(ac_fixture_git())
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_index_flags(["mw", "index", "rebuild", "."])
  let outcome = @cli.run_rebuild_index_persist_real(
    flags, session, fs, io, root,
  )
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="recovered index rebuild exits 0, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  // The recovery is surfaced as a warning on stderr, not as a new exit code.
  assert_true(
    ac_lines_contain(err, "interrupted publish"),
    msg="recovery warning surfaced: " + ac_dump(err),
  )
  assert_true(
    ac_lines_contain(err, "discarded an uncommitted transaction"),
    msg="rollback warning surfaced: " + ac_dump(err),
  )
  // The recovery removed the leftovers before the index was published.
  assert_false(
    @cli.real_fs_exists(fs, root + "/.moonwiki/txn/staging"),
    msg="staging tree removed by recovery",
  )
  assert_false(
    @cli.real_fs_exists(fs, root + "/.moonwiki/txn/journal.log"),
    msg="no journal left behind",
  )
  // The artifacts were published through the durable transaction.
  assert_true(
    @cli.real_fs_exists(fs, root + "/.moonwiki/index/chunks.jsonl"),
    msg="chunks.jsonl published",
  )
  assert_true(
    @cli.real_fs_exists(fs, root + "/.moonwiki/index/manifest.json"),
    msg="manifest.json published last",
  )
  // ADR-020: the prebuilt BM25 store lives under `bm25/` in the same publish.
  assert_true(
    @cli.real_fs_exists(fs, root + "/.moonwiki/index/bm25/manifest.json"),
    msg="bm25/manifest.json published",
  )
  assert_true(
    @cli.real_fs_exists(fs, root + "/.moonwiki/index/bm25/docs.jsonl"),
    msg="bm25/docs.jsonl published",
  )
  assert_true(
    @cli.real_fs_exists(fs, root + "/.moonwiki/index/bm25/postings.jsonl"),
    msg="bm25/postings.jsonl published",
  )
  assert_false(
    @cli.real_fs_exists(
      fs,
      root + "/.moonwiki/index/manifest.json.moonwiki-tmp",
    ),
    msg="no torn temporary file next to the published marker",
  )
  match @cli.real_fs_read(fs, root + "/.moonwiki/index/manifest.json") {
    Some(manifest) =>
      assert_true(
        ac_str_contains(manifest, "\"index_mode\":\"bm25\""),
        msg="published manifest is the BM25 manifest: " + manifest,
      )
    None => abort("published manifest is unreadable")
  }
  session.close()
}

///|
fn pub_count_md_recursive(
  fs : @cli.RealFileSystem,
  dir : String,
  depth : Int32,
) -> Int32 {
  if depth > 12 {
    return 0
  }
  let mut count = 0
  for name in @cli.real_fs_list_dir(fs, dir) {
    if name.has_suffix(".md") {
      count = count + 1
    } else {
      count = count + pub_count_md_recursive(fs, dir + "/" + name, depth + 1)
    }
  }
  count
}

///|
test "generate recovers an interrupted publish before writing through the transaction" {
  let root = pub_temp_root("moonwiki-task14-cli-generate")
  let fs = @cli.real_file_system()
  assert_true(
    @cli.real_fs_mkdir_p(fs, root + "/.moonwiki/txn/staging/wiki"),
    msg="seed the stale staging tree",
  )
  assert_true(
    @cli.real_fs_write(
      fs,
      root + "/.moonwiki/txn/staging/wiki/junk.md",
      "# junk\n",
    ),
    msg="seed a stale staged artifact",
  )
  let session = pub_session(ac_fixture_git())
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x",
  ])
  let outcome = @cli.run_generate_persist_real(flags, session, fs, io, root)
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="recovered generate exits 0, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  assert_true(
    ac_lines_contain(err, "interrupted publish"),
    msg="recovery warning surfaced before the publish: " + ac_dump(err),
  )
  assert_false(
    @cli.real_fs_exists(fs, root + "/.moonwiki/txn/staging"),
    msg="staging tree removed by recovery",
  )
  // The whole run (pages + navigation + report + BM25 index) was published
  // through the durable transaction. Pages live in the nested tree layout.
  let names = @cli.real_fs_list_dir(fs, root + "/wiki")
  let page_files = pub_count_md_recursive(fs, root + "/wiki", 0)
  let mut nav = false
  let mut report = false
  for name in names {
    if name == "SUMMARY.md" {
      nav = true
    } else if name == "report.json" {
      report = true
    }
  }
  assert_true(
    page_files >= 3,
    msg="page artifacts published: " + ac_dump(names),
  )
  assert_true(nav, msg="SUMMARY.md published")
  assert_true(report, msg="report.json published")
  assert_true(
    @cli.real_fs_exists(fs, root + "/.moonwiki/index/manifest.json"),
    msg="BM25 manifest published in the same transaction group",
  )
  session.close()
}

///|
test "a corrupt publish journal stops the command (recovery failure, exit 8)" {
  let root = pub_temp_root("moonwiki-task14-cli-corrupt")
  let fs = @cli.real_file_system()
  assert_true(
    @cli.real_fs_mkdir_p(fs, root + "/.moonwiki/txn"),
    msg="seed the transaction directory",
  )
  assert_true(
    @cli.real_fs_write(
      fs,
      root + "/.moonwiki/txn/journal.log",
      "not a journal record\n",
    ),
    msg="seed a corrupt journal",
  )
  let session = pub_session(ac_fixture_git())
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_index_flags(["mw", "index", "rebuild", "."])
  let outcome = @cli.run_rebuild_index_persist_real(
    flags, session, fs, io, root,
  )
  assert_true(
    @cli.exit_code_of(outcome) == 8,
    msg="corrupt journal maps through SessionFailed (exit 8), got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  assert_true(
    ac_lines_contain(err, "corrupt"),
    msg="corruption reported explicitly: " + ac_dump(err),
  )
  // The scene is preserved and no artifact was written into the unknown state.
  assert_true(
    @cli.real_fs_exists(fs, root + "/.moonwiki/txn/journal.log"),
    msg="corrupt journal preserved for diagnosis",
  )
  assert_false(
    @cli.real_fs_exists(fs, root + "/.moonwiki/index/chunks.jsonl"),
    msg="no artifact written after a failed recovery",
  )
  session.close()
}

///|
test "the update path's recovery seam succeeds on a clean workspace" {
  let root = pub_temp_root("moonwiki-task14-cli-clean")
  let fs = @cli.real_file_system()
  assert_true(@cli.real_fs_mkdir_p(fs, root), msg="create the clean workspace")
  let (io, _out, err) = @cli.capturing_stdio()
  let outcome = @cli.recover_workspace_real(root, io)
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="clean recovery exits 0, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  assert_true(
    err.length() == 0,
    msg="clean recovery surfaces no warnings: " + ac_dump(err),
  )
  // The recovery ran under the workspace lock even with no leftovers.
  assert_true(
    @cli.real_fs_exists(fs, root + "/.moonwiki/txn/workspace.lock"),
    msg="workspace lock file created by the recovery entry",
  )
}

// ---------------------------------------------------------------------------
// Workspace state publish (task-2)
// ---------------------------------------------------------------------------

///|
/// A minimal canonical-shaped schema-v1 state document (test fixture only).
/// It intentionally records the historical `page-json@1` token so upgrade and
/// retired-protocol-gate paths can be exercised; new state only writes the
/// current `page-json@1+citation-render@1+structure@2` token.
fn pub_min_state_json() -> String {
  "{\"schema_version\":1,\"commit\":null,\"snapshot_id\":\"snap-1\"," +
  "\"last_complete_commit\":null,\"complete\":false," +
  "\"plan_hash\":\"plan-1\",\"generation_policy_hash\":\"policy-1\"," +
  "\"prompt_version\":\"page-json@1\",\"index_schema\":1,\"pages\":{}}"
}

///|
test "the offline generate publish writes a readable schema-v1 state as its marker" {
  let session = pub_session(ac_fixture_git())
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x",
  ])
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="generate exits 0, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  let state_text = match ac_find(files, ".moonwiki/state.json") {
    Some(content) => content
    None =>
      abort(
        "the generate publish must materialize .moonwiki/state.json; written=" +
        ac_dump(files.map(fn(pair) { pair.0 })),
      )
  }
  let state = match @session.parse_workspace_state(state_text) {
    Ok(state) => state
    Err(e) => abort("the published state must decode: " + e.message())
  }
  assert_true(
    state.complete,
    msg="a full fake generate claims complete=true: " + state_text,
  )
  assert_true(state.pages.length() > 0, msg="every generated page is recorded")
  // ADR-013/ADR-014: current protocol token includes structure@2.
  assert_true(
    state.prompt_version == "page-json@1+citation-render@1+structure@2",
    msg="default PageJson generate records the combined protocol token: " +
      state_text,
  )
  assert_true(
    state.prompt_version == @session.workspace_state_prompt_version,
    msg="state protocol matches the workspace state constant: " + state_text,
  )
  assert_false(
    ac_lines_contain(err, "markdown fallback"),
    msg="PageJson generate emits no retired Markdown-fallback warning: " +
      ac_dump(err),
  )
  // report.json is still produced as an ordinary artifact (only the terminal
  // marker moved to the state).
  assert_true(
    ac_has_file(files, "wiki/report.json"),
    msg="report.json produced",
  )
  assert_true(
    ac_has_file(files, ".moonwiki/index/manifest.json"),
    msg="index manifest produced",
  )
  session.close()
}

///|
/// Deterministic filler long enough for the Overview body minimum.
fn pub_contract_padding() -> String {
  let mut out = ""
  let mut i = 0
  while i < 9000 {
    out = out + "x"
    i = i + 1
  }
  out
}

///|
/// Extract (id, path) pairs from the request's fenced evidence headers.
fn pub_evidence_bindings(user : String) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  for raw in user.split("\n") {
    let line = raw.to_owned()
    if !line.has_prefix("<<<MOONWIKI_UNTRUSTED_EVIDENCE id=") {
      continue
    }
    let mut id = ""
    let mut path = ""
    for part in line.split(" ") {
      let token = part.to_owned()
      if token.has_prefix("id=") {
        id = token[3:token.length()].to_owned()
      } else if token.has_prefix("path=") {
        path = token[5:token.length()].to_owned()
      }
    }
    if id.length() == 0 || path.length() == 0 {
      continue
    }
    let mut seen = false
    for pair in out {
      if pair.1 == path {
        seen = true
        break
      }
    }
    if !seen {
      out.push((id, path))
    }
  }
  out
}

///|
/// Offline provider answering with a contract-compliant PageIr JSON grounded
/// in the request's fenced evidence ids.
struct PubJsonModel {
  caps : @spi.ModelCapabilities
  calls : Array[Int32]
}

///|
fn PubJsonModel::make(caps : @spi.ModelCapabilities) -> PubJsonModel {
  PubJsonModel::{ caps, calls: [0], }
}

///|
impl @spi.ModelProvider for PubJsonModel with fn capabilities(
  self : PubJsonModel,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for PubJsonModel with fn[T : @spi.CancellationToken] complete(
  self : PubJsonModel,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  self.calls[0] = self.calls[0] + 1
  let user = if request.messages().length() >= 2 {
    request.messages()[1].content()
  } else {
    ""
  }
  let bindings = pub_evidence_bindings(user)
  let mut blocks = "{\"type\":\"heading\",\"level\":1,\"text\":\"Overview\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"项目概览\"}," +
    "{\"type\":\"paragraph\",\"text\":\"Offline JSON body. " +
    pub_contract_padding() +
    "\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"核心组件\"}," +
    "{\"type\":\"paragraph\",\"text\":\"Core components. " +
    pub_contract_padding() +
    "\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"快速开始\"}," +
    "{\"type\":\"paragraph\",\"text\":\"Quick start. " +
    pub_contract_padding() +
    "\"}"
  let mut cited = 0
  for pair in bindings {
    if cited >= 5 {
      break
    }
    blocks = blocks +
      ",{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"Cited source " +
      cited.to_string() +
      ".\",\"evidence_ids\":[\"" +
      pair.0 +
      "\"]}"
    cited = cited + 1
  }
  let body = "{\"schema_version\":1,\"page_id\":\"overview\",\"confidence\":\"high\",\"blocks\":[" +
    blocks +
    "]}"
  let usage = match @spi.Usage::make(100, 50, 150) {
    Ok(u) => u
    Err(e) => return Err(e)
  }
  Ok(@spi.ModelResponse::make(body, @spi.FinishReason::Stop, usage, false))
}

///|
test "default generate publishes PageJson state and renders JSON pages without fallback warning" {
  // Contract-compliant fixture: root manifest + six files so the single
  // Overview page can cite five distinct sources and meet the body minimum.
  let files : Array[@spi.FakeFile] = [
    ac_file("README.md", "# Demo\n\nRoot manifest JSON fixture.\n"),
    ac_file("package.json", "{\"name\":\"root-json\"}\n"),
    ac_file("src/a.mbt", "///|\npub fn a() -> Int { 1 }\n"),
    ac_file("src/b.mbt", "///|\npub fn b() -> Int { 2 }\n"),
    ac_file("src/c.mbt", "///|\npub fn c() -> Int { 3 }\n"),
    ac_file("src/d.mbt", "///|\npub fn d() -> Int { 4 }\n"),
    ac_file("src/e.mbt", "///|\npub fn e() -> Int { 5 }\n"),
  ]
  let git = ac_must_spi(@spi.FakeGitAccess::make(files, None, None), "fake git")
  let model = PubJsonModel::make(ac_caps())
  let embedding = @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), [])
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git,
    model,
    embedding,
  )
  let (fs, out_files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x",
  ])
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="default JSON generate exits 0, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  assert_false(
    ac_lines_contain(err, "output format markdown fallback"),
    msg="default JSON generate emits no Markdown fallback warning: " +
      ac_dump(err),
  )
  let state_text = match ac_find(out_files, ".moonwiki/state.json") {
    Some(content) => content
    None => abort("the default generate publish must write state.json")
  }
  let state = match @session.parse_workspace_state(state_text) {
    Ok(state) => state
    Err(e) => abort("published state must decode: " + e.message())
  }
  assert_true(
    state.prompt_version == "page-json@1+citation-render@1+structure@2",
    msg="default generate records the combined protocol token including structure@2: " +
      state_text,
  )
  assert_true(
    state.complete,
    msg="default JSON generate writes a complete state",
  )
  let report = match ac_find(out_files, "wiki/report.json") {
    Some(content) => content
    None => abort("report.json is missing")
  }
  assert_true(
    ac_str_contains(report, "\"not_run\":[]"),
    msg="all validation families are machine-checked in default JSON mode: " +
      report,
  )
  let pages = ac_page_files(out_files, "wiki")
  assert_true(pages.length() > 0, msg="at least one page published")
  let mut rendered = false
  let mut raw_ir = false
  for page in pages {
    if ac_str_contains(page, "Offline JSON body") {
      rendered = true
      if ac_str_contains(page, "\"schema_version\":1") {
        raw_ir = true
      }
    }
  }
  assert_true(rendered, msg="rendered Markdown page carries the IR body")
  assert_false(raw_ir, msg="raw PageIr JSON is never published as Markdown")
  assert_true(
    model.calls[0] > 0,
    msg="the model was invoked through the default JSON protocol",
  )
  session.close()
}

///|
test "real generate publishes a canonical state file alongside the report and index" {
  let root = pub_temp_root("moonwiki-task2-state-publish")
  let fs = @cli.real_file_system()
  let session = pub_session(ac_fixture_git())
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x",
  ])
  let outcome = @cli.run_generate_persist_real(flags, session, fs, io, root)
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="generate exits 0, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  let state_path = root + "/.moonwiki/state.json"
  assert_true(
    @cli.real_fs_exists(fs, state_path),
    msg=".moonwiki/state.json published",
  )
  let state_text = match @cli.real_fs_read(fs, state_path) {
    Some(text) => text
    None => abort("the published state is unreadable")
  }
  assert_true(
    ac_str_contains(state_text, "\"schema_version\":1"),
    msg="state declares schema v1: " + state_text,
  )
  assert_true(
    ac_str_contains(state_text, "\"complete\":true"),
    msg="a full real generate claims complete=true",
  )
  // The published bytes are the canonical rendering: read+render is stable.
  let state = match @session.read_workspace_state(root) {
    Ok(Some(state)) => state
    Ok(None) => abort("read_workspace_state reported a fresh workspace")
    Err(e) => abort("read_workspace_state failed: " + e.message())
  }
  assert_true(
    state.to_json() == state_text,
    msg="the on-disk state is the canonical form",
  )
  assert_true(
    state.prompt_version == "page-json@1+citation-render@1+structure@2",
    msg="the on-disk state records the combined protocol token including structure@2",
  )
  assert_false(
    ac_lines_contain(err, "markdown fallback"),
    msg="PageJson generate emits no retired Markdown-fallback warning on stderr: " +
      ac_dump(err),
  )
  // report.json and the index manifest are still produced.
  assert_true(
    @cli.real_fs_exists(fs, root + "/wiki/report.json"),
    msg="report.json still produced",
  )
  assert_true(
    @cli.real_fs_exists(fs, root + "/.moonwiki/index/manifest.json"),
    msg="index manifest still produced",
  )
  // The publish transaction cleaned up after itself (no torn state, no journal).
  assert_false(
    @cli.real_fs_exists(fs, root + "/.moonwiki/txn/journal.log"),
    msg="no publish journal left behind",
  )
  assert_false(
    @cli.real_fs_exists(fs, state_path + ".moonwiki-tmp"),
    msg="no torn temporary file next to the state",
  )
  session.close()
}

///|
test "a corrupt state stops generate before any artifact write and names the rebuild path" {
  let root = pub_temp_root("moonwiki-task2-state-corrupt")
  let fs = @cli.real_file_system()
  assert_true(
    @cli.real_fs_mkdir_p(fs, root + "/.moonwiki"),
    msg="create the workspace state directory",
  )
  assert_true(
    @cli.real_fs_write(fs, root + "/.moonwiki/state.json", "{ not json"),
    msg="seed a corrupt state",
  )
  let session = pub_session(ac_fixture_git())
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x",
  ])
  let outcome = @cli.run_generate_persist_real(flags, session, fs, io, root)
  assert_true(
    @cli.exit_code_of(outcome) == 2,
    msg="a corrupt state is a configuration error (exit 2), got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  assert_true(
    ac_lines_contain(err, "rebuild"),
    msg="the error names the rebuild path: " + ac_dump(err),
  )
  assert_true(
    ac_lines_contain(err, ".moonwiki/state.json"),
    msg="the error names the state file: " + ac_dump(err),
  )
  // Nothing was published and the corrupt file is preserved for diagnosis.
  match @cli.real_fs_read(fs, root + "/.moonwiki/state.json") {
    Some(text) =>
      assert_true(text == "{ not json", msg="corrupt state preserved untouched")
    None => abort("the corrupt state file disappeared")
  }
  assert_false(
    @cli.real_fs_exists(fs, root + "/.moonwiki/txn/staging"),
    msg="the corrupt state stopped the command before any transaction staging",
  )
  // The documented rebuild path: replace/remove the corrupt state, regenerate.
  assert_true(
    @cli.real_fs_write(fs, root + "/.moonwiki/state.json", pub_min_state_json()),
    msg="replace the corrupt state with a readable one",
  )
  let (io2, _out2, err2) = @cli.capturing_stdio()
  let outcome2 = @cli.run_generate_persist_real(flags, session, fs, io2, root)
  assert_true(
    @cli.exit_code_of(outcome2) == 0,
    msg="regenerate after the explicit rebuild exits 0, got " +
      @cli.exit_code_of(outcome2).to_string() +
      " err=" +
      ac_dump(err2),
  )
  // ADR-010 §G: a legacy page-json@1 baseline is never carried forward
  // silently; with no manual edits generate warns and regenerates under the
  // current protocol.
  assert_true(
    ac_lines_contain(err2, "workspace state protocol page-json@1 is retired"),
    msg="retired state protocol is announced explicitly: " + ac_dump(err2),
  )
  assert_true(
    @cli.real_fs_exists(fs, root + "/.moonwiki/state.json"),
    msg="regenerate publishes a fresh state",
  )
  session.close()
}

///|
test "index rebuild keeps the manifest marker and never rewrites the page state" {
  let root = pub_temp_root("moonwiki-task2-state-index")
  let fs = @cli.real_file_system()
  assert_true(
    @cli.real_fs_mkdir_p(fs, root + "/.moonwiki"),
    msg="create the workspace state directory",
  )
  // A future-major state would block a generate publish; an index rebuild only
  // refreshes the retrieval index (architecture section 6.3) and must leave the
  // page-generation state untouched.
  let future = "{\"schema_version\":99}"
  assert_true(
    @cli.real_fs_write(fs, root + "/.moonwiki/state.json", future),
    msg="seed a future-major state",
  )
  let session = pub_session(ac_fixture_git())
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_index_flags(["mw", "index", "rebuild", "."])
  let outcome = @cli.run_rebuild_index_persist_real(
    flags, session, fs, io, root,
  )
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="index rebuild exits 0, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  assert_true(
    @cli.real_fs_exists(fs, root + "/.moonwiki/index/manifest.json"),
    msg="index manifest is the index commit marker",
  )
  match @cli.real_fs_read(fs, root + "/.moonwiki/state.json") {
    Some(text) =>
      assert_true(
        text == future,
        msg="index rebuild must not touch the page-generation state",
      )
    None => abort("index rebuild removed the page-generation state")
  }
  session.close()
}
