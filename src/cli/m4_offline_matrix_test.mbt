///|
fn mx_src_text(lang : String, pkg : String, idx : Int32) -> String {
  let tag = pkg.replace_all(old="/", new="_")
  let buf = StringBuilder()
  if lang == "ts" {
    buf.write_string("// " + pkg + " module " + idx.to_string() + " helpers.\n")
    let mut k = 0
    while k < 12 {
      buf.write_string(
        "export function " +
        tag +
        "_fn_" +
        idx.to_string() +
        "_" +
        k.to_string() +
        "(value: number): number {\n  return value + " +
        k.to_string() +
        ";\n}\n",
      )
      k += 1
    }
  } else if lang == "rs" {
    buf.write_string("// " + pkg + " crate " + idx.to_string() + " helpers.\n")
    let mut k = 0
    while k < 12 {
      buf.write_string(
        "pub fn " +
        tag +
        "_fn_" +
        idx.to_string() +
        "_" +
        k.to_string() +
        "(value: i32) -> i32 {\n    value + " +
        k.to_string() +
        "\n}\n",
      )
      k += 1
    }
  } else if lang == "go" {
    let p = pkg.replace_all(old="/", new="")
    buf.write_string(
      "package " +
      p +
      "\n\n// " +
      pkg +
      " file " +
      idx.to_string() +
      " helpers.\n",
    )
    let mut k = 0
    while k < 12 {
      buf.write_string(
        "func Fn" +
        idx.to_string() +
        "X" +
        k.to_string() +
        "(value int) int {\n\treturn value + " +
        k.to_string() +
        "\n}\n\n",
      )
      k += 1
    }
  } else if lang == "py" {
    buf.write_string("# " + pkg + " module " + idx.to_string() + " helpers.\n")
    let mut k = 0
    while k < 12 {
      buf.write_string(
        "def " +
        tag +
        "_fn_" +
        idx.to_string() +
        "_" +
        k.to_string() +
        "(value):\n    return value + " +
        k.to_string() +
        "\n\n",
      )
      k += 1
    }
  } else if lang == "java" {
    buf.write_string(
      "package " +
      tag +
      ";\n\n// " +
      pkg +
      " java helper " +
      idx.to_string() +
      ".\npublic class Helper" +
      idx.to_string() +
      " {\n",
    )
    let mut k = 0
    while k < 12 {
      buf.write_string(
        "    public static int add" +
        k.to_string() +
        "(int value) {\n        return value + " +
        k.to_string() +
        ";\n    }\n",
      )
      k += 1
    }
    buf.write_string("}\n")
  } else {
    buf.write_string(
      "///| " + pkg + " moonbit helper " + idx.to_string() + ".\n",
    )
    let mut k = 0
    while k < 12 {
      buf.write_string(
        "///|\npub fn " +
        tag +
        "_fn_" +
        idx.to_string() +
        "_" +
        k.to_string() +
        "(value : Int) -> Int {\n  value + " +
        k.to_string() +
        "\n}\n\n",
      )
      k += 1
    }
  }
  buf.to_string()
}

///|
fn mx_entry_text(lang : String, pkg : String) -> String {
  if lang == "ts" {
    "// Entry point for " +
    pkg +
    ".\nexport function start_" +
    pkg.replace_all(old="/", new="_") +
    "(): number {\n  return 0;\n}\n"
  } else if lang == "rs" {
    "// Entry point for " +
    pkg +
    ".\nfn main() {\n    println!(\"" +
    pkg +
    "\");\n}\n"
  } else if lang == "go" {
    "package main\n\n// Entry point for " +
    pkg +
    ".\nfunc main() {\n\tprintln(\"" +
    pkg +
    "\")\n}\n"
  } else if lang == "py" {
    "# Entry point for " + pkg + ".\ndef main():\n    return \"" + pkg + "\"\n"
  } else if lang == "java" {
    "// Entry point for " +
    pkg +
    ".\npublic class Main {\n    public static void main(String[] args) {\n        System.out.println(\"" +
    pkg +
    "\");\n    }\n}\n"
  } else {
    "///| Entry point for " +
    pkg +
    ".\nfn main {\n  println(\"" +
    pkg +
    "\")\n}\n"
  }
}

///|
fn mx_test_text(lang : String, pkg : String) -> String {
  if lang == "ts" {
    "// Test for " +
    pkg +
    ".\nexport function test_" +
    pkg.replace_all(old="/", new="_") +
    "(): boolean {\n  return true;\n}\n"
  } else if lang == "rs" {
    "// Test for " +
    pkg +
    ".\nfn smoke_test() {\n    assert_eq!(1 + 1, 2);\n}\n"
  } else if lang == "go" {
    "package main\n\n// Test for " +
    pkg +
    ".\nfunc TestSmoke(t *testing.T) {\n\tif 1+1 != 2 {\n\t\tt.Fatal(\"bad\")\n\t}\n}\n"
  } else if lang == "py" {
    "# Test for " + pkg + ".\ndef test_smoke():\n    assert 1 + 1 == 2\n"
  } else if lang == "java" {
    "// Test for " +
    pkg +
    ".\npublic class SmokeTest {\n    public void smoke() {\n        assert 1 + 1 == 2;\n    }\n}\n"
  } else {
    "///| Test for " + pkg + ".\ntest \"smoke\" {\n  assert_true(true)\n}\n"
  }
}

///|
fn mx_files(ui_extra : String) -> Array[@spi.FakeFile] {
  let out : Array[@spi.FakeFile] = [
    ac_file(
      "README.md", "# Multi-language monorepo\n\nDeterministic fixture for the offline acceptance matrix with npm, Cargo, Go, Python, Gradle and MoonBit packages.\n",
    ),
    ac_file(
      "settings.gradle", "rootProject.name = 'root'\ninclude ':android:app', ':android:lib'\n",
    ),
  ]
  let pkgs : Array[(String, String, String, String)] = [
    (
      "web", "package.json", "ts", "{\n  \"name\": \"web\",\n  \"dependencies\": {\n    \"ui\": \"workspace:*\"\n  }\n}\n",
    ),
    ("ui", "package.json", "ts", "{\n  \"name\": \"ui\"\n}\n"),
    (
      "crates/app", "Cargo.toml", "rs", "[package]\nname = \"app\"\n\n[dependencies]\ncore-lib = { path = \"../core\" }\n",
    ),
    ("crates/core", "Cargo.toml", "rs", "[package]\nname = \"core-lib\"\n"),
    (
      "services/api", "go.mod", "go", "module example.com/api\n\ngo 1.21\n\nrequire example.com/lib v1.0.0\n\nreplace example.com/lib => ../lib\n",
    ),
    ("services/lib", "go.mod", "go", "module example.com/lib\n\ngo 1.21\n"),
    (
      "python/app", "pyproject.toml", "py", "[project]\nname = \"app\"\ndependencies = [\n  \"requests>=2.28\",\n  { path = \"../lib\" },\n]\n",
    ),
    ("python/lib", "pyproject.toml", "py", "[project]\nname = \"lib\"\n"),
    (
      "android/app", "build.gradle", "java", "dependencies {\n  implementation project(':android:lib')\n}\n",
    ),
    ("android/lib", "build.gradle", "java", "// Android library module\n"),
    (
      "mods/app", "moon.mod", "mbt", "name = \"demo/app\"\n\nimport {\n  \"demo/lib@0.1.0\",\n}\n",
    ),
    ("mods/lib", "moon.mod", "mbt", "name = \"demo/lib\"\n"),
  ]
  for e in pkgs {
    let root = e.0
    let manifest = e.1
    let lang = e.2
    let manifest_text = e.3
    out.push(ac_file(root + "/" + manifest, manifest_text))
    let ext = if lang == "ts" {
      ".ts"
    } else if lang == "rs" {
      ".rs"
    } else if lang == "go" {
      ".go"
    } else if lang == "py" {
      ".py"
    } else if lang == "java" {
      ".java"
    } else {
      ".mbt"
    }
    let mut i = 0
    while i < 6 {
      let mut body = mx_src_text(lang, root, i)
      if root == "ui" && i == 0 {
        body = body + ui_extra
      }
      out.push(ac_file(root + "/src/file_" + i.to_string() + ext, body))
      i += 1
    }
    let entry_name = if lang == "ts" {
      "src/index.ts"
    } else if lang == "java" {
      "src/Main.java"
    } else if lang == "mbt" {
      "src/main.mbt"
    } else {
      "src/main" + ext
    }
    out.push(ac_file(root + "/" + entry_name, mx_entry_text(lang, root)))
    let test_name = if lang == "ts" {
      "src/package.test.ts"
    } else if lang == "rs" {
      "src/test_smoke.rs"
    } else if lang == "go" {
      "src/smoke_test.go"
    } else if lang == "py" {
      "src/test_smoke.py"
    } else if lang == "java" {
      "src/test_Smoke.java"
    } else {
      "src/smoke_test.mbt"
    }
    out.push(ac_file(root + "/" + test_name, mx_test_text(lang, root)))
  }
  out
}

///|
fn mx_session(
  fixture : Array[@spi.FakeFile],
) -> @session.Session[
  @spi.FakeGitAccess,
  @spi.RecordingModelProvider,
  @spi.RecordingEmbeddingProvider,
] {
  let git = match @spi.FakeGitAccess::make(fixture, None, None) {
    Ok(value) => value
    Err(e) => abort("fixture git: " + e.message())
  }
  @session.Session::open(
    @session.SessionConfig::make("deterministic", "deterministic", "en"),
    git,
    @spi.RecordingModelProvider::make(ac_caps(), []),
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
}

///|
fn mx_generate_flags(extra : Array[String]) -> @cli.GenerateFlags {
  let args = [
    "mw", "generate", ".", "--out", "wiki", "--model", "deterministic", "--provider",
    "deterministic", "--generator", "deterministic", "--planning", "deterministic",
    "--no-cache", "--source-links", "none",
  ]
  for item in extra {
    args.push(item)
  }
  match @cli.parse_args(args) {
    Ok(@cli.Command::Generate(f)) => f
    Ok(_) => abort("expected Generate command")
    Err(e) => abort("parse generate: " + e)
  }
}

///|
fn mx_update_flags(extra : Array[String]) -> @cli.UpdateFlags {
  let args = [
    "mw", "update", ".", "--model", "deterministic", "--provider", "deterministic",
    "--generator", "deterministic", "--planning", "deterministic", "--no-cache",
    "--source-links", "none",
  ]
  for item in extra {
    args.push(item)
  }
  match @cli.parse_args(args) {
    Ok(@cli.Command::Update(f)) => f
    Ok(_) => abort("expected Update command")
    Err(e) => abort("parse update: " + e)
  }
}

///|
fn mx_validate_strict() -> @cli.ValidateFlags {
  match @cli.parse_args(["mw", "validate", ".", "--out", "wiki", "--strict"]) {
    Ok(@cli.Command::Validate(f)) => f
    Ok(_) => abort("expected Validate command")
    Err(e) => abort("parse validate: " + e)
  }
}

///|
fn mx_fs_snapshot(
  files : Array[(String, String)],
  dirs : Array[String],
) -> String {
  let pairs : Array[(String, String)] = []
  for pair in files {
    pairs.push(pair)
  }
  pairs.sort_by(fn(a : (String, String), b : (String, String)) -> Int32 {
    a.0.compare(b.0)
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
fn mx_set_file(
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
fn mx_first_page_path(files : Array[(String, String)]) -> String {
  for (path, content) in files {
    if path.has_prefix("wiki/") &&
      path.has_suffix(".md") &&
      !path.has_suffix("/SUMMARY.md") &&
      !path.has_suffix("/coverage.md") &&
      !path.has_suffix("/wiki.md") &&
      content.has_prefix("---\n") &&
      !@cli.is_directory_index_content(content) {
      return path
    }
  }
  abort("no generated page markdown found")
}

///|
fn mx_changed_page_ids(
  before_text : String,
  after_text : String,
) -> Array[String] {
  let before = match @session.parse_workspace_state(before_text) {
    Ok(value) => value
    Err(e) => abort("before state parse: " + e.message())
  }
  let after = match @session.parse_workspace_state(after_text) {
    Ok(value) => value
    Err(e) => abort("after state parse: " + e.message())
  }
  let hashes : Map[String, String] = Map([])
  for page in before.pages {
    let hash = match page.last_generated_hash {
      Some(value) => value
      None => ""
    }
    hashes[page.page_id] = hash
  }
  let changed : Array[String] = []
  for page in after.pages {
    let old = match hashes.get(page.page_id) {
      Some(value) => value
      None => ""
    }
    let current = match page.last_generated_hash {
      Some(value) => value
      None => ""
    }
    if old != current {
      changed.push(page.page_id)
    }
  }
  changed.sort()
  changed
}

///|
fn mx_seed_config(files : Array[(String, String)]) -> Unit {
  files.push((".moonwiki.toml", "[project]\nmax_pages = 30\n"))
}

///|
fn mx_resolved_update_flags(
  fs : @cli.FakeFileSystem,
  extra : Array[String],
) -> @cli.UpdateFlags {
  let (io, _out, _err) = @cli.capturing_stdio()
  @cli.resolve_update_trusted_flags_fake(mx_update_flags(extra), fs, io)
}

///|
test "M4 offline matrix: multi-language monorepo generate strict validate and artifacts" {
  let fixture = mx_files("")
  let session = mx_session(fixture)
  let (fs, files, _dirs) = @cli.fake_file_system()
  mx_seed_config(files)
  let (io, _out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_generate_persist_fake(
    mx_generate_flags(["--max-pages", "30"]),
    session,
    fs,
    io,
  )
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="generate exit 0, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  for
    path in [
      "wiki/SUMMARY.md", "wiki/report.json", "wiki/coverage.md", "wiki/coverage.json",
      ".moonwiki/scope.json", ".moonwiki/state.json", ".moonwiki/index/chunks.jsonl",
      ".moonwiki/index/manifest.json", ".moonwiki/index/bm25/manifest.json",
    ] {
    assert_true(ac_has_file(files, path), msg="missing artifact " + path)
  }
  let pages = ac_page_files(files, "wiki")
  assert_true(
    pages.length() == 12,
    msg="twelve package pages: " + pages.length().to_string(),
  )
  let mut with_mermaid = 0
  let mut with_sources = 0
  for content in pages {
    if ac_str_contains(content, "```mermaid") {
      with_mermaid = with_mermaid + 1
    }
    if ac_str_contains(content, "**本节来源**") ||
      ac_str_contains(content, "Sources for this section") {
      with_sources = with_sources + 1
    }
  }
  assert_true(with_mermaid == 12, msg="every page carries a mermaid diagram")
  assert_true(with_sources == 12, msg="every page carries section sources")
  let report = match ac_find(files, "wiki/report.json") {
    Some(content) => content
    None => abort("report.json missing")
  }
  assert_true(
    ac_str_contains(
      report, "\"package_visibility\":{\"recognized\":12,\"deep\":12,\"thin\":0,\"listed\":0,\"visible\":12,\"percent_bps\":10000,\"complete\":true}",
    ),
    msg="package visibility complete: " + report[:1200].to_owned(),
  )
  assert_true(
    ac_str_contains(report, "\"scope_contracted\":false"),
    msg="full run is not contracted",
  )
  assert_true(ac_str_contains(report, "\"failed\":[]"), msg="no failed pages")
  let scope = match ac_find(files, ".moonwiki/scope.json") {
    Some(content) => content
    None => abort("scope.json missing")
  }
  assert_true(
    ac_str_contains(
      scope, "\"selected_packages\":[\"android/app\",\"android/lib\",\"crates/app\",\"crates/core\",\"mods/app\",\"mods/lib\",\"python/app\",\"python/lib\",\"services/api\",\"services/lib\",\"ui\",\"web\"]",
    ),
    msg="scope lists all twelve package roots in order: " + scope,
  )
  assert_true(
    ac_str_contains(scope, "\"contracted\":false"),
    msg="scope not contracted",
  )
  let coverage_json = match ac_find(files, "wiki/coverage.json") {
    Some(content) => content
    None => abort("coverage.json missing")
  }
  assert_true(
    ac_str_contains(coverage_json, "\"schema_version\":1") &&
    ac_str_contains(coverage_json, "\"graph_analyzed_code_ratio_bps\""),
    msg="coverage.json carries schema and graph ratio",
  )
  let coverage_md = match ac_find(files, "wiki/coverage.md") {
    Some(content) => content
    None => abort("coverage.md missing")
  }
  assert_true(
    ac_str_contains(coverage_md, "# Coverage") &&
    ac_str_contains(coverage_md, "## Scope"),
    msg="coverage.md carries title and scope section",
  )
  let (vio, vout, verr) = @cli.capturing_stdio()
  let strict = @cli.run_validate_fake(mx_validate_strict(), fs, session, vio)
  assert_true(
    @cli.exit_code_of(strict) == 0,
    msg="strict validate exit 0, got " +
      @cli.exit_code_of(strict).to_string() +
      " out=" +
      ac_dump(vout) +
      " err=" +
      ac_dump(verr),
  )
  assert_true(
    ac_lines_contain(vout, "is_ok: true"),
    msg="strict validate reports is_ok: true",
  )
  session.close()
}

///|
test "M4 offline matrix: scope contraction and single-file deterministic runs" {
  let fixture = mx_files("")
  let contract_session = mx_session(fixture)
  let (cfs, cfiles, _cdirs) = @cli.fake_file_system()
  mx_seed_config(cfiles)
  let (cio, _cout, cerr) = @cli.capturing_stdio()
  let contracted = @cli.run_generate_persist_fake(
    mx_generate_flags(["--max-pages", "4", "--allow-partial"]),
    contract_session,
    cfs,
    cio,
  )
  assert_true(
    @cli.exit_code_of(contracted) == 0,
    msg="contracted generate exit 0, err=" + ac_dump(cerr),
  )
  let report = match ac_find(cfiles, "wiki/report.json") {
    Some(content) => content
    None => abort("contracted report missing")
  }
  assert_true(
    ac_str_contains(report, "\"scope_contracted\":true"),
    msg="report marks scope contraction",
  )
  let coverage_md = match ac_find(cfiles, "wiki/coverage.md") {
    Some(content) => content
    None => abort("contracted coverage.md missing")
  }
  assert_true(
    ac_str_contains(coverage_md, "## 范围说明"),
    msg="coverage.md explains scope contraction",
  )
  let coverage_json = match ac_find(cfiles, "wiki/coverage.json") {
    Some(content) => content
    None => abort("contracted coverage.json missing")
  }
  assert_true(
    ac_str_contains(coverage_json, "\"scope_contracted\":true"),
    msg="coverage.json records scope_contracted",
  )
  let scope = match ac_find(cfiles, ".moonwiki/scope.json") {
    Some(content) => content
    None => abort("contracted scope.json missing")
  }
  assert_true(
    ac_str_contains(scope, "\"contracted\":true"),
    msg="scope.json records contracted true",
  )
  let (cvio, cvout, cverr) = @cli.capturing_stdio()
  let contract_strict = @cli.run_validate_fake(
    mx_validate_strict(),
    cfs,
    contract_session,
    cvio,
  )
  assert_true(
    @cli.exit_code_of(contract_strict) == 0,
    msg="contracted strict validate exit 0, out=" +
      ac_dump(cvout) +
      " err=" +
      ac_dump(cverr),
  )
  contract_session.close()

  let single_session = mx_session(fixture)
  let (sfs, sfiles, _sdirs) = @cli.fake_file_system()
  mx_seed_config(sfiles)
  let (sio, _sout, serr) = @cli.capturing_stdio()
  let single = @cli.run_generate_persist_fake(
    mx_generate_flags(["--single-file"]),
    single_session,
    sfs,
    sio,
  )
  assert_true(
    @cli.exit_code_of(single) == 0,
    msg="single-file generate exit 0, err=" + ac_dump(serr),
  )
  let merged = match ac_find(sfiles, "wiki/wiki.md") {
    Some(content) => content
    None => abort("wiki/wiki.md missing")
  }
  assert_true(
    ac_str_contains(merged, "# MoonWiki") &&
    ac_str_contains(merged, "## Contents"),
    msg="single-file carries title and TOC",
  )
  assert_true(
    ac_str_contains(merged, "```mermaid"),
    msg="single-file preserves mermaid diagrams",
  )
  for
    path in [
      "wiki/report.json", "wiki/coverage.json", ".moonwiki/scope.json", ".moonwiki/state.json",
    ] {
    assert_true(ac_has_file(sfiles, path), msg="single-file run wrote " + path)
  }
  single_session.close()
}

///|
test "M4 offline matrix: dry-run matches real dependency-closure update and manual edits" {
  let initial_fixture = mx_files("")
  let changed_ui = "\nexport function ui_extra_alpha(): number { return 77; }\n"
  let changed_fixture = mx_files(changed_ui)
  let (fs, files, dirs) = @cli.fake_file_system()
  mx_seed_config(files)
  let initial = mx_session(initial_fixture)
  let (gio, _gout, gerr) = @cli.capturing_stdio()
  let generated = @cli.run_generate_persist_fake(
    mx_generate_flags(["--max-pages", "30"]),
    initial,
    fs,
    gio,
  )
  assert_true(
    @cli.exit_code_of(generated) == 0,
    msg="initial generate exit 0, err=" + ac_dump(gerr),
  )
  initial.close()
  let state_initial = match ac_find(files, ".moonwiki/state.json") {
    Some(content) => content
    None => abort("state.json missing after generate")
  }
  let before_dry = mx_fs_snapshot(files, dirs)
  let dry_session = mx_session(changed_fixture)
  let (dio, dout, derr) = @cli.capturing_stdio()
  let dry = @cli.run_update_persist_fake(
    mx_resolved_update_flags(fs, ["--dry-run", "--json"]),
    dry_session,
    fs,
    dio,
  )
  assert_true(
    @cli.exit_code_of(dry) == 0,
    msg="dry-run exit 0, got " +
      @cli.exit_code_of(dry).to_string() +
      " err=" +
      ac_dump(derr),
  )
  assert_true(
    mx_fs_snapshot(files, dirs) == before_dry,
    msg="dry-run writes no file or directory",
  )
  assert_true(
    ac_lines_contain(dout, "\"no_change\":false"),
    msg="dry-run reports no_change false",
  )
  assert_true(
    ac_lines_contain(dout, "\"affected_pages\":[\"ui\",\"web\"]"),
    msg="dry-run previews dependency-closure pages ui and web: " + ac_dump(dout),
  )
  assert_true(
    ac_lines_contain(dout, "\"scope_contracted\":false"),
    msg="dry-run plan is not contracted: " + ac_dump(dout),
  )
  dry_session.close()
  let update_session = mx_session(changed_fixture)
  let (uio, uout, uerr) = @cli.capturing_stdio()
  let updated = @cli.run_update_persist_fake(
    mx_resolved_update_flags(fs, []),
    update_session,
    fs,
    uio,
  )
  assert_true(
    @cli.exit_code_of(updated) == 0,
    msg="real update exit 0, got " +
      @cli.exit_code_of(updated).to_string() +
      " err=" +
      ac_dump(uerr),
  )
  assert_true(
    ac_lines_contain(uout, "no_change: false") &&
    ac_lines_contain(uout, "regenerated: 2") &&
    ac_lines_contain(uout, "preserved: 10"),
    msg="real update matches dry-run affected count: " + ac_dump(uout),
  )
  let state_updated = match ac_find(files, ".moonwiki/state.json") {
    Some(content) => content
    None => abort("state.json missing after update")
  }
  let changed_ids = mx_changed_page_ids(state_initial, state_updated)
  assert_true(
    changed_ids.length() == 1 && changed_ids[0] == "ui",
    msg="only the changed package page hash differs (web regenerated with identical deterministic bytes): " +
      changed_ids.join(","),
  )
  update_session.close()
  let nochange_session = mx_session(changed_fixture)
  let (nio, nout, nerr) = @cli.capturing_stdio()
  let nochange = @cli.run_update_persist_fake(
    mx_resolved_update_flags(fs, []),
    nochange_session,
    fs,
    nio,
  )
  assert_true(
    @cli.exit_code_of(nochange) == 0,
    msg="no-change update exit 0, err=" + ac_dump(nerr),
  )
  assert_true(
    ac_lines_contain(nout, "no_change: true") &&
    ac_lines_contain(nout, "regenerated: 0"),
    msg="no-change update reports zero regenerated: " + ac_dump(nout),
  )
  let state_nochange = match ac_find(files, ".moonwiki/state.json") {
    Some(content) => content
    None => abort("state.json missing after no-change update")
  }
  assert_true(
    state_nochange == state_updated,
    msg="no-change update keeps state byte-identical",
  )
  nochange_session.close()
  let page_path = mx_first_page_path(files)
  let page_before = match ac_find(files, page_path) {
    Some(content) => content
    None => abort("page missing: " + page_path)
  }
  let marker = "MANUAL_REVIEW_MARKER_XYZ"
  mx_set_file(files, page_path, page_before + "\n\n" + marker + "\n")
  let manual_session = mx_session(changed_fixture)
  let (mio, mout, merr) = @cli.capturing_stdio()
  let manual = @cli.run_update_persist_fake(
    mx_resolved_update_flags(fs, []),
    manual_session,
    fs,
    mio,
  )
  assert_true(
    @cli.exit_code_of(manual) == 0,
    msg="manual edit update exit 0, err=" + ac_dump(merr),
  )
  assert_true(
    ac_lines_contain(mout, "needs_review: 1"),
    msg="manual edit reported for review: " + ac_dump(mout),
  )
  assert_true(
    ac_lines_contain(merr, "manual edit preserved"),
    msg="warning names preserved manual edit: " + ac_dump(merr),
  )
  let page_manual = match ac_find(files, page_path) {
    Some(content) => content
    None => abort("page missing after manual update")
  }
  assert_true(
    ac_str_contains(page_manual, marker),
    msg="manual edit content preserved",
  )
  let state_manual = match ac_find(files, ".moonwiki/state.json") {
    Some(content) => content
    None => abort("state.json missing after manual update")
  }
  assert_true(
    ac_str_contains(state_manual, "\"pending_regeneration\":true") &&
    ac_str_contains(state_manual, "\"complete\":false"),
    msg="manual page stays pending in state",
  )
  manual_session.close()
  let force_session = mx_session(changed_fixture)
  let (fio, fout, ferr) = @cli.capturing_stdio()
  let forced = @cli.run_update_persist_fake(
    mx_resolved_update_flags(fs, ["--force"]),
    force_session,
    fs,
    fio,
  )
  assert_true(
    @cli.exit_code_of(forced) == 0,
    msg="forced update exit 0, err=" + ac_dump(ferr),
  )
  assert_true(
    ac_lines_contain(fout, "needs_review: 0"),
    msg="force clears manual review: " + ac_dump(fout),
  )
  let page_forced = match ac_find(files, page_path) {
    Some(content) => content
    None => abort("page missing after forced update")
  }
  assert_true(
    !ac_str_contains(page_forced, marker),
    msg="--force overwrites the manual edit",
  )
  force_session.close()
}
