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
  ]
  ac_must_spi(@spi.FakeGitAccess::make(files, None, None), "fake git")
}

///|
/// Open a Session over the given git fake with a scripted recording model.
fn pub_session(
  git : @spi.FakeGitAccess,
) -> @session.Session[
  @spi.FakeGitAccess,
  @spi.RecordingModelProvider,
  @spi.RecordingEmbeddingProvider,
] {
  let model = @spi.RecordingModelProvider::make(ac_caps(), ac_script(6))
  let embedding = @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), [])
  @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git,
    model,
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
  // The root page id (empty package root) is slugged to `overview`, never to an
  // empty file name: the first planned page is `00-overview.md`.
  let page_files = ac_page_files(files, "wiki")
  assert_true(page_files.length() >= 1, msg="at least the root page is written")
  let overview_path = "wiki/00-overview.md"
  assert_true(
    ac_has_file(files, overview_path),
    msg="page_slug(\"\") publishes 00-overview.md; written=" +
      ac_dump(files.map(fn(pair) { pair.0 })),
  )
  // Navigation links the page and the report records the canonical page id.
  let summary = match ac_find(files, "wiki/SUMMARY.md") {
    Some(content) => content
    None => abort("SUMMARY.md is missing")
  }
  assert_true(
    ac_str_contains(summary, "(00-overview.md)"),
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
  // through the durable transaction.
  let names = @cli.real_fs_list_dir(fs, root + "/wiki")
  let mut page_files = 0
  let mut nav = false
  let mut report = false
  for name in names {
    if name == "SUMMARY.md" {
      nav = true
    } else if name == "report.json" {
      report = true
    } else if name.has_suffix(".md") {
      page_files = page_files + 1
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
