// CLI-level security gate tests (task-1, architecture §9.3 / product-spec §12).
//
//   * `mw validate` rejects malicious model output (raw HTML, forged citation,
//     restricted Mermaid) with exit 6 and writes no files;
//   * a traversal `--out` is rejected by the real write-out layer (durable
//     publish transaction) and escapes nothing;
//   * a NUL-bearing model page is withheld as malformed PageJson (ADR-010) so
//     bad provider content never reaches disk and is never persisted.
//
// All fixtures are offline: scripted @spi fakes, in-memory FakeFileSystem for
// validate, and a fixed system temp directory for the real publish path (no
// network, no real model, no clock).

// ---------------------------------------------------------------------------
// Fixtures
// ---------------------------------------------------------------------------

///|
fn sec_cli_temp_is_absolute(path : String) -> Bool {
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
fn sec_cli_temp_fallback() -> String {
  "C:/Windows/Temp"
}

///|
#cfg(not(platform="windows"))
fn sec_cli_temp_fallback() -> String {
  "/tmp"
}

///|
/// A deterministic temp directory for the real-publish security cases.
fn sec_cli_temp_root(name : String) -> String {
  let candidates = ["TEMP", "TMPDIR", "TMP"]
  let mut base = ""
  for candidate in candidates {
    match @env.get_env_var(candidate) {
      Some(value) => if sec_cli_temp_is_absolute(value) { base = value }
      None => ()
    }
    if base.length() > 0 {
      break
    }
  }
  if base.length() == 0 {
    base = sec_cli_temp_fallback()
  }
  base + "/" + name
}

///|
fn sec_cli_parent(path : String) -> String {
  let mut cut = -1
  let mut i = 0
  while i < path.length() {
    if path.at(i) == '/' {
      cut = i
    }
    i = i + 1
  }
  if cut <= 0 {
    path
  } else {
    path[:cut].to_owned()
  }
}

// ---------------------------------------------------------------------------
// 1. validate rejects malicious model output (exit 6, no writes)
// ---------------------------------------------------------------------------

///|
test "cli validate rejects raw HTML, forged citation and restricted Mermaid" {
  let session = ac_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push(
    ("wiki/html.md", "# HTML\n\nbefore <script>alert(1)</script> after\n"),
  )
  files.push(
    ("wiki/bad-chart.md", "# Bad chart\n\n```mermaid\npie\n  \"a\": 1\n```\n"),
  )
  files.push(
    ("wiki/forged.md", "# Forged\n\nSee [secret](does-not-exist.md).\n"),
  )
  let seeded = files.length()
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_validate_flags(["mw", "validate", ".", "--out", "wiki"])
  let outcome = @cli.run_validate_fake(flags, fs, session, io)
  assert_true(
    @cli.exit_code_of(outcome) == 6,
    msg="malicious wiki maps to exit 6, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  assert_true(
    ac_lines_contain(err, "mermaid"),
    msg="restricted Mermaid is reported on stderr",
  )
  assert_true(files.length() == seeded, msg="validate performs no writes")
  session.close()
}

// ---------------------------------------------------------------------------
// 2. Traversal --out is rejected by the real write-out layer
// ---------------------------------------------------------------------------

///|
test "cli generate rejects a traversal --out and escapes nothing" {
  let root = sec_cli_temp_root("moonwiki-task1-cli-traversal")
  let fs = @cli.real_file_system()
  assert_true(
    @cli.real_fs_mkdir_p(fs, root),
    msg="cannot prepare the temp workspace",
  )
  let session = ac_session()
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "../moonwiki-task1-escape", "--model", "model-x",
  ])
  let outcome = @cli.run_generate_persist_real(flags, session, fs, io, root)
  assert_true(
    @cli.exit_code_of(outcome) == 2,
    msg="traversal target maps to exit 2, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  let escape_target = sec_cli_parent(root) + "/moonwiki-task1-escape"
  assert_false(
    @cli.real_fs_exists(fs, escape_target),
    msg="no file may be written outside the workspace: " + escape_target,
  )
  session.close()
}

// ---------------------------------------------------------------------------
// 3. NUL-bearing provider content is withheld before publication
// ---------------------------------------------------------------------------

///|
/// Recursively verify no persisted file under `dir` contains a NUL byte
/// (returns the offending path, or the empty string when clean).
fn sec_cli_nul_path_under(
  fs : @cli.RealFileSystem,
  dir : String,
  depth : Int32,
) -> String {
  if depth > 8 {
    return ""
  }
  for name in @cli.real_fs_list_dir(fs, dir) {
    let path = dir + "/" + name
    if @cli.real_fs_exists(fs, path) {
      match @cli.real_fs_read(fs, path) {
        Some(content) => if content.contains("\u{0}") { return path }
        None => ()
      }
    }
    let nested = sec_cli_nul_path_under(fs, path, depth + 1)
    if nested.length() > 0 {
      return nested
    }
  }
  ""
}

///|
test "cli generate never persists NUL-bearing model content" {
  // ADR-010 §A: the only publish path is strict PageJson. A NUL-bearing model
  // body is JSON-escaped by the test adapter and then rejected by the PageJson
  // parser (control character), so the page is withheld as malformed JSON; an
  // all-withheld run is an unretryable model failure (exit 7), publishes no
  // page artifact and never persists NUL content.
  let root = sec_cli_temp_root("moonwiki-task1-cli-nul-pagejson")
  let fs = @cli.real_file_system()
  assert_true(
    @cli.real_fs_mkdir_p(fs, root),
    msg="cannot prepare the temp workspace",
  )
  let script : Array[@spi.ModelResponse] = []
  let mut i = 0
  while i < 8 {
    script.push(ac_resp("# Page\n\nok\u{0}bad\n", 100, 50))
    i = i + 1
  }
  let model = @spi.RecordingModelProvider::make(ac_caps(), script)
  let session = ac_session_with(model)
  let (io, out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x",
  ])
  let outcome = @cli.run_generate_persist_real(flags, session, fs, io, root)
  assert_true(
    @cli.exit_code_of(outcome) == 7,
    msg="NUL content is withheld as malformed JSON; all-withheld maps to exit 7, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  assert_true(
    ac_lines_contain(err, "malformed-json"),
    msg="the withheld page reason names the malformed PageJson: " + ac_dump(err),
  )
  assert_true(
    ac_lines_contain(err, "withheld"),
    msg="withholding is reported on stderr: " + ac_dump(err),
  )
  assert_true(
    @cli.real_fs_list_dir(fs, root + "/wiki").length() == 0,
    msg="no page artifacts were written",
  )
  assert_false(
    @cli.real_fs_exists(fs, root + "/.moonwiki/state.json"),
    msg="an all-withheld run publishes no workspace state",
  )
  assert_true(
    out.length() == 0,
    msg="no success summary is printed for an all-withheld run: " + ac_dump(out),
  )
  assert_true(
    sec_cli_nul_path_under(fs, root, 0).length() == 0,
    msg="no persisted file contains NUL content: " +
      sec_cli_nul_path_under(fs, root, 0),
  )
  session.close()
}

// ---------------------------------------------------------------------------
// 4. Real file-system reads reject non-regular files without aborting
// ---------------------------------------------------------------------------

///|
test "cli real file system rejects reading a directory" {
  // Regression: on ext4, fopen() succeeds on a directory and fseek/ftell
  // reports LONG_MAX; the native read stub must return a clean error instead
  // of feeding an int32-truncated size into fread().
  let root = sec_cli_temp_root("moonwiki-real-fs-read-dir")
  let fs = @cli.real_file_system()
  assert_true(
    @cli.real_fs_mkdir_p(fs, root + "/nested"),
    msg="cannot prepare the temp directory",
  )
  assert_true(
    @cli.real_fs_write(fs, root + "/note.txt", "ok"),
    msg="cannot prepare the temp file",
  )
  match @cli.real_fs_read(fs, root + "/nested") {
    None => ()
    Some(_) => fail("reading a directory must fail cleanly")
  }
  match @cli.real_fs_read(fs, root + "/note.txt") {
    Some("ok") => ()
    Some(other) => fail("unexpected file content: " + other)
    None => fail("regular file read failed")
  }
}
