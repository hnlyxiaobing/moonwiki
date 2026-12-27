///|
fn dr_update_flags(args : Array[String]) -> @cli.UpdateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Update(f)) => f
    Ok(_) => abort("expected Update command")
    Err(e) => abort("parse update: " + e)
  }
}

///|
fn dr_git(
  a_content : String,
  extra : Array[@spi.FakeFile],
) -> @spi.FakeGitAccess {
  let files : Array[@spi.FakeFile] = [
    ac_file("README.md", "# Demo\n\nA demo repository used offline.\n"),
    ac_file("packages/a/package.json", "{\"name\":\"a\"}"),
    ac_file("packages/a/src/a.mbt", a_content),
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
fn dr_session(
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
fn dr_run_update(
  fs : @cli.FakeFileSystem,
  flags : @cli.UpdateFlags,
  git : @spi.FakeGitAccess,
  responses : Array[@spi.ModelResponse],
) -> (Int32, Array[String], Array[String], Int32) {
  let (session, model) = dr_session(git, responses)
  let (io, out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_update_persist_fake(flags, session, fs, io)
  let code = @cli.exit_code_of(outcome)
  let calls = model.recorded_count()
  session.close()
  (code, out, err, calls)
}

///|
fn dr_fs_snapshot(
  files : Array[(String, String)],
  dirs : Array[String],
) -> String {
  let pairs : Array[(String, String)] = []
  for pair in files {
    pairs.push(pair)
  }
  pairs.sort_by(fn(a : (String, String), b : (String, String)) -> Int32 {
    let by_path = a.0.compare(b.0)
    if by_path != 0 {
      by_path
    } else {
      a.1.compare(b.1)
    }
  })
  let mut out = ""
  for (path, content) in pairs {
    out = out + path + "\u{1E}" + content + "\u{1F}"
  }
  let sorted_dirs : Array[String] = []
  for dir in dirs {
    sorted_dirs.push(dir)
  }
  sorted_dirs.sort()
  for dir in sorted_dirs {
    out = out + "\u{1E}dir:" + dir
  }
  out
}

///|
fn dr_state_text(files : Array[(String, String)]) -> String {
  match ac_find(files, ".moonwiki/state.json") {
    Some(text) => text
    None => abort("missing .moonwiki/state.json")
  }
}

///|
fn dr_parse_state(files : Array[(String, String)]) -> @session.WorkspaceState {
  match @session.parse_workspace_state(dr_state_text(files)) {
    Ok(state) => state
    Err(e) => abort("state parse failed: " + e.message())
  }
}

///|
fn dr_page_id_for_dep(
  files : Array[(String, String)],
  dep_path : String,
) -> String {
  let state = dr_parse_state(files)
  for page in state.pages {
    for dep in page.deps {
      if dep.path == dep_path {
        return page.page_id
      }
    }
  }
  abort("no page owns dependency " + dep_path)
}

///|
fn dr_set_file(
  files : Array[(String, String)],
  path : String,
  content : String,
) -> Bool {
  let mut i = 0
  let mut found = false
  while i < files.length() {
    if files[i].0 == path {
      files[i] = (path, content)
      found = true
    }
    i = i + 1
  }
  found
}

///|
fn dr_packages_b_page_path(files : Array[(String, String)]) -> String {
  for (path, content) in files {
    if path.has_prefix("wiki/") &&
      path.has_suffix(".md") &&
      (path.contains("packages/b") || path.contains("packages-b")) &&
      content.length() > 0 {
      return path
    }
  }
  abort("packages/b page artifact not found")
}

///|
fn dr_line_with_prefix(lines : Array[String], prefix : String) -> String? {
  for line in lines {
    if line.has_prefix(prefix) {
      return Some(line)
    }
  }
  None
}

///|
fn dr_json_braces_balanced(text : String) -> Bool {
  let mut depth = 0
  let mut in_string = false
  let mut escaped = false
  let mut ok = true
  for c in text {
    if in_string {
      if escaped {
        escaped = false
      } else if c == '\\' {
        escaped = true
      } else if c == '"' {
        in_string = false
      }
    } else if c == '"' {
      in_string = true
    } else if c == '{' {
      depth = depth + 1
    } else if c == '}' {
      depth = depth - 1
      if depth < 0 {
        ok = false
      }
    }
  }
  ok && !in_string && depth == 0
}

///|
test "M0-1: update --dry-run previews affected pages from state with zero writes and matches real update" {
  let (fs, files, dirs) = @cli.fake_file_system()
  let base_args = [
    "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
  ]
  let initial_a = "export function a() { return 1; }\n"
  let changed_a = "export function a() { return 9; }\n"
  let (code0, _out0, err0, calls0) = dr_run_update(
    fs,
    dr_update_flags(base_args),
    dr_git(initial_a, []),
    ac_script(6),
  )
  assert_true(
    code0 == 0,
    msg="initial update exits 0, got " +
      code0.to_string() +
      " err=" +
      ac_dump(err0),
  )
  assert_true(
    calls0 == 3,
    msg="initial full rebuild calls the model for 3 pages",
  )
  let expected_id = dr_page_id_for_dep(files, "packages/a/src/a.mbt")
  let state_before = dr_state_text(files)
  let before = dr_fs_snapshot(files, dirs)
  let dry_args = base_args.copy()
  dry_args.push("--dry-run")
  let (code1, out1, err1, calls1) = dr_run_update(
    fs,
    dr_update_flags(dry_args),
    dr_git(changed_a, []),
    [],
  )
  assert_true(
    code1 == 0,
    msg="dry-run exits 0, got " + code1.to_string() + " err=" + ac_dump(err1),
  )
  assert_true(
    calls1 == 0,
    msg="dry-run makes 0 model calls, got " + calls1.to_string(),
  )
  assert_true(
    dr_fs_snapshot(files, dirs) == before,
    msg="dry-run writes no file and creates no directory",
  )
  assert_true(
    ac_lines_contain(out1, "no_change: false"),
    msg="changed source is not no_change: " + ac_dump(out1),
  )
  assert_true(
    ac_lines_contain(out1, "regenerated: 0"),
    msg="dry-run preview does not claim regenerated pages: " + ac_dump(out1),
  )
  assert_true(
    ac_lines_contain(out1, "preserved: 2"),
    msg="unaffected pages are previewed as preserved: " + ac_dump(out1),
  )
  assert_true(
    ac_lines_contain(out1, "needs_review: 0"),
    msg="nothing needs review: " + ac_dump(out1),
  )
  assert_true(
    ac_lines_contain(out1, "affected: " + expected_id),
    msg="dry-run lists the affected page id: " + ac_dump(out1),
  )
  assert_true(
    ac_lines_contain(out1, "next: re-run without --dry-run to write files"),
    msg="dry-run summary points at the real run: " + ac_dump(out1),
  )
  let (code2, out2, err2, calls2) = dr_run_update(
    fs,
    dr_update_flags(base_args),
    dr_git(changed_a, []),
    [ac_resp(ac_page(7), 100, 50)],
  )
  assert_true(
    code2 == 0,
    msg="real update exits 0, got " +
      code2.to_string() +
      " err=" +
      ac_dump(err2),
  )
  assert_true(
    calls2 == 1,
    msg="real update regenerates exactly one page, got " + calls2.to_string(),
  )
  assert_true(
    ac_lines_contain(out2, "no_change: false") &&
    ac_lines_contain(out2, "regenerated: 1") &&
    ac_lines_contain(out2, "preserved: 2"),
    msg="real update matches the dry-run preview counts: " + ac_dump(out2),
  )
  let before_state = dr_parse_state_text(state_before)
  let after_state = dr_parse_state(files)
  let changed_ids : Array[String] = []
  for page in before_state.pages {
    let old_hash = match page.last_generated_hash {
      Some(hash) => hash
      None => ""
    }
    let new_hash = match dr_state_page_hash(after_state.pages, page.page_id) {
      Some(hash) => hash
      None => ""
    }
    if old_hash != new_hash {
      changed_ids.push(page.page_id)
    }
  }
  assert_true(
    changed_ids.length() == 1 && changed_ids[0] == expected_id,
    msg="real update rewrites only the page previewed as affected; changed=" +
      changed_ids.join(","),
  )
}

///|
fn dr_parse_state_text(text : String) -> @session.WorkspaceState {
  match @session.parse_workspace_state(text) {
    Ok(state) => state
    Err(e) => abort("state parse failed: " + e.message())
  }
}

///|
fn dr_state_page_hash(
  pages : Array[@session.WorkspaceStatePage],
  page_id : String,
) -> String? {
  for page in pages {
    if page.page_id == page_id {
      return page.last_generated_hash
    }
  }
  None
}

///|
test "M0-1: update --dry-run no-change reports no_change with zero calls and zero writes" {
  let (fs, files, dirs) = @cli.fake_file_system()
  let base_args = [
    "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
  ]
  let git_content = "export function a() { return 1; }\n"
  let (code0, _out0, err0, _calls0) = dr_run_update(
    fs,
    dr_update_flags(base_args),
    dr_git(git_content, []),
    ac_script(6),
  )
  assert_true(code0 == 0, msg="initial update exits 0, err=" + ac_dump(err0))
  let before = dr_fs_snapshot(files, dirs)
  let dry_args = base_args.copy()
  dry_args.push("--dry-run")
  dry_args.push("--no-progress")
  let (code1, out1, err1, calls1) = dr_run_update(
    fs,
    dr_update_flags(dry_args),
    dr_git(git_content, []),
    [],
  )
  assert_true(
    code1 == 0,
    msg="no-change dry-run exits 0, got " +
      code1.to_string() +
      " err=" +
      ac_dump(err1),
  )
  assert_true(
    calls1 == 0,
    msg="no-change dry-run makes 0 model calls, got " + calls1.to_string(),
  )
  assert_true(
    dr_fs_snapshot(files, dirs) == before,
    msg="no-change dry-run writes no file and creates no directory",
  )
  assert_true(
    ac_lines_contain(out1, "no_change: true"),
    msg="no-change dry-run reports no_change: " + ac_dump(out1),
  )
  assert_true(
    ac_lines_contain(out1, "regenerated: 0") &&
    ac_lines_contain(out1, "needs_review: 0"),
    msg="no-change dry-run summary counts: " + ac_dump(out1),
  )
  assert_true(
    !ac_lines_contain(out1, "affected:"),
    msg="no-change dry-run lists no affected pages: " + ac_dump(out1),
  )
}

///|
test "M0-1: update --dry-run without old state warns full rebuild and stays zero-write" {
  let (fs, files, dirs) = @cli.fake_file_system()
  let args = [
    "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
    "--dry-run",
  ]
  let (code, out, err, calls) = dr_run_update(
    fs,
    dr_update_flags(args),
    dr_git("export function a() { return 1; }\n", []),
    ac_script(3),
  )
  assert_true(
    code == 0,
    msg="no-state dry-run exits 0, got " +
      code.to_string() +
      " err=" +
      ac_dump(err),
  )
  assert_true(
    calls == 0,
    msg="no-state dry-run makes 0 model calls, got " + calls.to_string(),
  )
  assert_true(
    files.length() == 0 && dirs.length() == 0,
    msg="no-state dry-run writes nothing",
  )
  assert_true(
    ac_lines_contain(err, "full rebuild"),
    msg="no-state dry-run announces a full rebuild: " + ac_dump(err),
  )
  assert_true(
    ac_lines_contain(out, "no_change: false"),
    msg="no-state dry-run reports a non-empty plan preview: " + ac_dump(out),
  )
  assert_true(
    ac_lines_contain(out, "preserved: 0"),
    msg="no-state dry-run preserves nothing: " + ac_dump(out),
  )
  let affected = match dr_line_with_prefix(out, "affected: ") {
    Some(line) => line
    None => abort("no-state dry-run must list affected pages: " + ac_dump(out))
  }
  assert_true(
    affected.contains("packages/a") &&
    affected.contains("packages/b") &&
    affected.contains("packages/c"),
    msg="full-rebuild preview lists every planned page: " + affected,
  )
}

///|
test "M0-1: --scope changed --dry-run keeps the trusted-state gate and preview contract" {
  let (mfs, mfiles, mdirs) = @cli.fake_file_system()
  let missing_args = [
    "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
    "--scope", "changed", "--dry-run",
  ]
  let (mcode, _mout, merr, mcalls) = dr_run_update(
    mfs,
    dr_update_flags(missing_args),
    dr_git("export function a() { return 9; }\n", []),
    ac_script(3),
  )
  assert_true(
    mcode == 2,
    msg="missing state with --scope changed --dry-run exits 2, got " +
      mcode.to_string() +
      " err=" +
      ac_dump(merr),
  )
  assert_true(mcalls == 0, msg="missing-state dry-run makes no model call")
  assert_true(
    mfiles.length() == 0 && mdirs.length() == 0,
    msg="missing-state dry-run writes nothing",
  )
  assert_true(
    ac_lines_contain(merr, "requires a trusted existing workspace state"),
    msg="missing-state dry-run hint: " + ac_dump(merr),
  )
  let (fs, files, dirs) = @cli.fake_file_system()
  let base_args = [
    "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
  ]
  let (code0, _out0, err0, _calls0) = dr_run_update(
    fs,
    dr_update_flags(base_args),
    dr_git("export function a() { return 1; }\n", []),
    ac_script(6),
  )
  assert_true(code0 == 0, msg="initial update exits 0, err=" + ac_dump(err0))
  let expected_id = dr_page_id_for_dep(files, "packages/a/src/a.mbt")
  let before = dr_fs_snapshot(files, dirs)
  let dry_args = base_args.copy()
  dry_args.push("--scope")
  dry_args.push("changed")
  dry_args.push("--dry-run")
  let (code1, out1, err1, calls1) = dr_run_update(
    fs,
    dr_update_flags(dry_args),
    dr_git("export function a() { return 9; }\n", []),
    [],
  )
  assert_true(
    code1 == 0,
    msg="stateful --scope changed --dry-run exits 0, got " +
      code1.to_string() +
      " err=" +
      ac_dump(err1),
  )
  assert_true(
    calls1 == 0,
    msg="stateful --scope changed --dry-run makes 0 model calls",
  )
  assert_true(
    dr_fs_snapshot(files, dirs) == before,
    msg="stateful --scope changed --dry-run writes nothing",
  )
  assert_true(
    ac_lines_contain(out1, "no_change: false") &&
    ac_lines_contain(out1, "affected: " + expected_id),
    msg="stateful --scope changed --dry-run previews the affected page: " +
      ac_dump(out1),
  )
}

///|
test "M0-1: update --dry-run keeps manual edits for review and never claims to overwrite them" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let base_args = [
    "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
  ]
  let (code0, _out0, err0, _calls0) = dr_run_update(
    fs,
    dr_update_flags(base_args),
    dr_git("export function a() { return 1; }\n", []),
    ac_script(6),
  )
  assert_true(code0 == 0, msg="initial update exits 0, err=" + ac_dump(err0))
  let hand_edited = "# Hand edited\n\nMy own review notes.\n"
  let b_path = dr_packages_b_page_path(files)
  assert_true(
    dr_set_file(files, b_path, hand_edited),
    msg="packages/b page artifact was found for manual editing",
  )
  let a_id = dr_page_id_for_dep(files, "packages/a/src/a.mbt")
  let b_id = dr_page_id_for_dep(files, "packages/b/src/b.mbt")
  let before = dr_fs_snapshot(files, [])
  let changed_git = "export function a() { return 5; }\n"
  let dry_args = base_args.copy()
  dry_args.push("--dry-run")
  let (code1, out1, err1, calls1) = dr_run_update(
    fs,
    dr_update_flags(dry_args),
    dr_git(changed_git, []),
    [],
  )
  assert_true(
    code1 == 0,
    msg="manual-edit dry-run exits 0, got " +
      code1.to_string() +
      " err=" +
      ac_dump(err1),
  )
  assert_true(
    calls1 == 0,
    msg="manual-edit dry-run makes 0 model calls, got " + calls1.to_string(),
  )
  assert_true(
    dr_fs_snapshot(files, []) == before,
    msg="manual-edit dry-run preserves every artifact and state byte",
  )
  assert_true(
    ac_lines_contain(out1, "no_change: false") &&
    ac_lines_contain(out1, "preserved: 1") &&
    ac_lines_contain(out1, "needs_review: 1"),
    msg="manual-edit dry-run reports preserved manual review: " + ac_dump(out1),
  )
  let dry_affected = match dr_line_with_prefix(out1, "affected: ") {
    Some(line) => line
    None =>
      abort("manual-edit dry-run must list affected pages: " + ac_dump(out1))
  }
  assert_true(
    dry_affected.contains(a_id) && !dry_affected.contains(b_id),
    msg="manual page is not promised for regeneration: " + dry_affected,
  )
  assert_true(
    ac_lines_contain(err1, "manual edit preserved") &&
    ac_lines_contain(err1, "review required"),
    msg="manual-edit dry-run emits the review warning: " + ac_dump(err1),
  )
  let force_args = dry_args.copy()
  force_args.push("--force")
  let (code2, out2, _err2, calls2) = dr_run_update(
    fs,
    dr_update_flags(force_args),
    dr_git(changed_git, []),
    [],
  )
  assert_true(
    code2 == 0 && calls2 == 0,
    msg="forced dry-run is still a zero-call preview",
  )
  assert_true(
    dr_fs_snapshot(files, []) == before,
    msg="forced dry-run still writes nothing",
  )
  assert_true(
    ac_lines_contain(out2, "needs_review: 0"),
    msg="forced dry-run signals the manual page would be overwritten: " +
      ac_dump(out2),
  )
  let forced_affected = match dr_line_with_prefix(out2, "affected: ") {
    Some(line) => line
    None => abort("forced dry-run must list affected pages: " + ac_dump(out2))
  }
  assert_true(
    forced_affected.contains(a_id) && forced_affected.contains(b_id),
    msg="forced preview includes the manual page as affected: " +
      forced_affected,
  )
  let (code3, out3, err3, calls3) = dr_run_update(
    fs,
    dr_update_flags(base_args),
    dr_git(changed_git, []),
    [ac_resp(ac_page(7), 100, 50)],
  )
  assert_true(
    code3 == 0,
    msg="real manual-edit update exits 0, got " +
      code3.to_string() +
      " err=" +
      ac_dump(err3),
  )
  assert_true(
    calls3 == 1,
    msg="real update regenerates only the changed page, got " +
      calls3.to_string(),
  )
  assert_true(
    ac_lines_contain(out3, "regenerated: 1") &&
    ac_lines_contain(out3, "preserved: 1") &&
    ac_lines_contain(out3, "needs_review: 1"),
    msg="real update reports the same manual preservation: " + ac_dump(out3),
  )
  assert_true(
    ac_lines_contain(err3, "manual edit preserved"),
    msg="real update emits the review warning: " + ac_dump(err3),
  )
  let mut manual_kept = false
  for (_path, content) in files {
    if content == hand_edited {
      manual_kept = true
    }
  }
  assert_true(manual_kept, msg="the manual edit is preserved, not overwritten")
  let state3 = dr_state_text(files)
  assert_true(
    ac_str_contains(state3, "\"pending_regeneration\":true") &&
    ac_str_contains(state3, "\"complete\":false"),
    msg="manual edit stays pending review in state: " + state3,
  )
}

///|
test "M0-1: update --dry-run --json emits compatible NDJSON with no_change and affected_pages" {
  let (fs, files, dirs) = @cli.fake_file_system()
  let base_args = [
    "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
  ]
  let (code0, _out0, err0, _calls0) = dr_run_update(
    fs,
    dr_update_flags(base_args),
    dr_git("export function a() { return 1; }\n", []),
    ac_script(6),
  )
  assert_true(code0 == 0, msg="initial update exits 0, err=" + ac_dump(err0))
  let expected_id = dr_page_id_for_dep(files, "packages/a/src/a.mbt")
  let before = dr_fs_snapshot(files, dirs)
  let dry_args = base_args.copy()
  dry_args.push("--dry-run")
  dry_args.push("--json")
  let (code1, out1, err1, calls1) = dr_run_update(
    fs,
    dr_update_flags(dry_args),
    dr_git("export function a() { return 9; }\n", []),
    [],
  )
  assert_true(
    code1 == 0,
    msg="dry-run json exits 0, got " +
      code1.to_string() +
      " err=" +
      ac_dump(err1),
  )
  assert_true(
    calls1 == 0,
    msg="dry-run json makes 0 model calls, got " + calls1.to_string(),
  )
  assert_true(
    dr_fs_snapshot(files, dirs) == before,
    msg="dry-run json writes nothing",
  )
  assert_true(
    out1.length() == 1,
    msg="dry-run json emits one terminal NDJSON line: " + ac_dump(out1),
  )
  let line = out1[0]
  assert_true(
    line.has_prefix("{") &&
    line.has_suffix("}") &&
    dr_json_braces_balanced(line),
    msg="dry-run json line is a JSON object: " + line,
  )
  let required = [
    "\"kind\":\"run_finished\"",
    "\"run_id\":",
    "\"command\":\"update\"",
    "\"exit_status\":0",
    "\"pages_accepted\":2",
    "\"pages_failed\":0",
    "\"chunks_built\":0",
    "\"partial\":false",
    "\"committed_tokens\":0",
    "\"committed_cost_cents\":0",
    "\"plan_total\":",
    "\"plan_included\":",
    "\"warnings\":[",
    "\"scope_contracted\":false",
    "\"listed_packages\":[]",
    "\"no_change\":false",
    "\"affected_pages\":[\"" + expected_id + "\"]",
  ]
  for needle in required {
    assert_true(
      ac_str_contains(line, needle),
      msg="dry-run json preserves field " + needle + ": " + line,
    )
  }
}
