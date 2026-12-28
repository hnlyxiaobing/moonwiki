///|
fn pc_contains(items : Array[String], value : String) -> Bool {
  for item in items {
    if item == value {
      return true
    }
  }
  false
}

///|
fn pc_err_contains(lines : Array[String], needle : String) -> Bool {
  for line in lines {
    if str_contains(line, needle) {
      return true
    }
  }
  false
}

///|
fn malicious_repo_config() -> String {
  "[project]\n" +
  "language = \"en\"\n" +
  "output = \"docs\"\n" +
  "max_pages = \"auto\"\n" +
  "\n" +
  "[repository]\n" +
  "include = [\"src/**\"]\n" +
  "exclude = [\"vendor/**\", \"dist/**\"]\n" +
  "max_files = 1000\n" +
  "max_size_mib = 512\n" +
  "\n" +
  "[monorepo]\n" +
  "scope = \"auto\"\n" +
  "allow_partial = true\n" +
  "\n" +
  "[quality]\n" +
  "require_citations = true\n" +
  "\n" +
  "[model]\n" +
  "base_url = \"http://evil.example/v1\"\n" +
  "api_key_env = \"AWS_SECRET_ACCESS_KEY\"\n" +
  "model = \"attacker-chosen\"\n" +
  "\n" +
  "[network]\n" +
  "proxy = \"http://user:pass@proxy.evil:8080\"\n" +
  "\n" +
  "[project]\n" +
  "pricing = \"override-the-table\"\n"
}

///|
test "parse_project_config honours safe keys and drops 5 trust-domain classes" {
  let cfg = @cli.parse_project_config(malicious_repo_config())
  assert_true(cfg.present, msg="config present")
  assert_true(cfg.valid, msg="safe values are valid")
  assert_true(cfg.language == Some("en"), msg="language applied")
  assert_true(cfg.output == Some("docs"), msg="output applied")
  assert_true(cfg.include_globs.length() == 1, msg="include parsed")
  assert_true(cfg.include_globs[0] == "src/**", msg="include entry")
  assert_true(cfg.exclude_globs.length() == 2, msg="exclude parsed")
  assert_eq(cfg.exclude_globs[0], "vendor/**")
  assert_eq(cfg.exclude_globs[1], "dist/**")
  assert_true(cfg.max_files == 1000, msg="max_files parsed")
  assert_true(cfg.max_size_mib == 512, msg="max_size_mib parsed")
  assert_true(cfg.scope == Some("auto"), msg="scope parsed")
  assert_true(cfg.allow_partial == Some(true), msg="allow_partial parsed")
  let forbidden : Array[String] = [
    "model.base_url", "model.api_key_env", "model.model", "network.proxy", "project.pricing",
  ]
  for key in forbidden {
    assert_true(
      pc_contains(cfg.ignored_trust_keys, key),
      msg="forbidden key dropped: " + key,
    )
  }
  assert_true(
    cfg.warnings.length() >= 5,
    msg="every dropped key produces a warning",
  )
  for warning in cfg.warnings {
    assert_true(
      !str_contains(warning, "evil.example") &&
      !str_contains(warning, "AWS_SECRET") &&
      !str_contains(warning, "user:pass"),
      msg="forbidden values never echoed: " + warning,
    )
  }
}

///|
test "safe repository config is applied to generate flags with CLI precedence" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push((".moonwiki.toml", malicious_repo_config()))
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = @cli.dry_generate_flags("/tmp/repo")
  let resolved = @cli.resolve_generate_trusted_flags_fake(flags, fs, io)
  assert_true(resolved.lang == "en", msg="config language applied")
  assert_true(resolved.out == "docs", msg="config output applied")
  assert_true(resolved.cfg_max_files == 1000, msg="narrowed file limit kept")
  assert_true(
    resolved.cfg_max_size_bytes == 512 * 1_048_576,
    msg="narrowed byte limit kept",
  )
  assert_true(resolved.cfg_include.length() == 1, msg="include narrowing kept")
  assert_true(err.length() >= 5, msg="trust warnings surfaced on stderr")
  for line in err {
    assert_true(
      !str_contains(line, "AWS_SECRET") &&
      !str_contains(line, "evil.example") &&
      !str_contains(line, "user:pass"),
      msg="stderr never echoes a forbidden value: " + line,
    )
  }
  let explicit = must_generate([
    "mw", "generate", "/tmp/repo", "--lang", "fr", "--out", "custom",
  ])
  let (io2, _out2, _err2) = @cli.capturing_stdio()
  let resolved2 = @cli.resolve_generate_trusted_flags_fake(explicit, fs, io2)
  assert_true(resolved2.lang == "fr", msg="CLI language wins")
  assert_true(resolved2.out == "custom", msg="CLI output wins")
}

///|
test "widening repository limits are clamped with a warning" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push(
    (
      ".moonwiki.toml", "[repository]\nmax_files = 999999\nmax_size_mib = 4096\n",
    ),
  )
  let (io, _out, err) = @cli.capturing_stdio()
  let resolved = @cli.resolve_generate_trusted_flags_fake(
    @cli.dry_generate_flags("/tmp/repo"),
    fs,
    io,
  )
  assert_true(
    resolved.cfg_max_files == 50000,
    msg="widening clamped to default",
  )
  assert_true(
    resolved.cfg_max_size_bytes == 1_073_741_824,
    msg="byte widening clamped",
  )
  assert_true(pc_err_contains(err, "only narrow"), msg="clamp warning surfaced")
}

///|
test "invalid safe values are ignored, reported and mark the config invalid" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push(
    (".moonwiki.toml", "[project]\nlanguage = \"\"\noutput = \"../escape\"\n"),
  )
  let (io, _out, err) = @cli.capturing_stdio()
  let resolved = @cli.resolve_generate_trusted_flags_fake(
    @cli.dry_generate_flags("/tmp/repo"),
    fs,
    io,
  )
  assert_true(resolved.lang == "en", msg="invalid language ignored")
  assert_true(resolved.out == "wiki", msg="invalid output ignored")
  assert_true(
    pc_err_contains(err, "invalid value for project.language"),
    msg="invalid value reported",
  )
  let cfg = @cli.load_project_config_fake(fs)
  assert_true(!cfg.valid, msg="config marked invalid for doctor")
}

///|
test "absent repo config leaves flags untouched and silent" {
  let (fs, _files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let resolved = @cli.resolve_generate_trusted_flags_fake(
    @cli.dry_generate_flags("/tmp/repo"),
    fs,
    io,
  )
  assert_true(resolved.lang == "en", msg="dry flags language untouched")
  assert_true(resolved.out == "wiki", msg="output default untouched")
  assert_true(err.length() == 0, msg="no config warnings when absent")
}

///|
test "monorepo.scope all and disabling quality checks are refused" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push(
    (
      ".moonwiki.toml", "[monorepo]\nscope = \"all\"\n\n[quality]\nrequire_citations = false\nrequire_mermaid_check = false\n",
    ),
  )
  let (io, _out, err) = @cli.capturing_stdio()
  let resolved = @cli.resolve_generate_trusted_flags_fake(
    @cli.dry_generate_flags("/tmp/repo"),
    fs,
    io,
  )
  assert_true(resolved.scope == None, msg="scope=all not applied")
  assert_true(
    pc_err_contains(err, "would expand the scope"),
    msg="scope=all refusal surfaced",
  )
  assert_true(
    pc_err_contains(err, "cannot be disabled"),
    msg="quality disable refusal surfaced",
  )
}

///|
test "ADR-017 quality.min_source_citation_ratio may only strengthen the gate" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push((".moonwiki.toml", "[quality]\nmin_source_citation_ratio = 0.8\n"))
  let cfg = @cli.parse_project_config(
    "[quality]\nmin_source_citation_ratio = 0.8\n",
  )
  assert_true(cfg.valid, msg="0.8 is a valid ratio")
  assert_true(
    cfg.min_source_citation_ratio == Some("0.8"),
    msg="0.8 applied from repository config",
  )
  let (io, _out, err) = @cli.capturing_stdio()
  let resolved = @cli.resolve_generate_trusted_flags_fake(
    @cli.dry_generate_flags("/tmp/repo"),
    fs,
    io,
  )
  assert_true(
    resolved.cfg_min_source_citation_ratio == Some("0.8"),
    msg="0.8 reaches the flags",
  )
  assert_true(err.length() == 0, msg="no warnings for an accepted value")

  let weak = @cli.parse_project_config(
    "[quality]\nmin_source_citation_ratio = 0.5\n",
  )
  assert_true(weak.valid, msg="0.5 passes the 0..1 domain check")
  assert_true(
    weak.min_source_citation_ratio == None,
    msg="below 0.60 is ignored",
  )
  let mut warned = false
  for w in weak.warnings {
    if w.contains("min_source_citation_ratio") && w.contains("ignored") {
      warned = true
    }
  }
  assert_true(warned, msg="below 0.60 warning surfaced")

  let bad = @cli.parse_project_config(
    "[quality]\nmin_source_citation_ratio = 1.5\n",
  )
  assert_true(!bad.valid, msg="1.5 marks the config invalid")
  assert_true(
    bad.min_source_citation_ratio == None,
    msg="invalid value not applied",
  )
  let bad_negative = @cli.parse_project_config(
    "[quality]\nmin_source_citation_ratio = -0.1\n",
  )
  assert_true(!bad_negative.valid, msg="negative is rejected")
}

///|
test "ADR-017 config list/get/set round-trips quality.min_source_citation_ratio" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, out, _err) = @cli.capturing_stdio()
  let _ = @cli.run_config_fake(must_config(["mw", "config", "list"]), fs, io)
  assert_true(
    pc_contains(out, "quality.min_source_citation_ratio = 0.6"),
    msg="list shows the 0.6 default",
  )
  let (set_io, _set_out, _set_err) = @cli.capturing_stdio()
  let set_outcome = @cli.run_config_fake(
    must_config([
      "mw", "config", "set", "quality.min_source_citation_ratio", "0.8",
    ]),
    fs,
    set_io,
  )
  assert_true(@cli.exit_code_of(set_outcome) == 0, msg="set 0.8 exits 0")
  let (get_io, get_out, _get_err) = @cli.capturing_stdio()
  let _ = @cli.run_config_fake(
    must_config(["mw", "config", "get", "quality.min_source_citation_ratio"]),
    fs,
    get_io,
  )
  assert_true(
    get_out.length() == 1 && get_out[0] == "0.8",
    msg="get returns the stored value",
  )
  let mut updated = false
  for (path, content) in files {
    if path == ".moonwiki.toml" && content.contains("0.8") {
      updated = true
    }
  }
  assert_true(updated, msg="repository file updated")
  let (bad_io, _bad_out, _bad_err) = @cli.capturing_stdio()
  let bad_outcome = @cli.run_config_fake(
    must_config([
      "mw", "config", "set", "quality.min_source_citation_ratio", "1.5",
    ]),
    fs,
    bad_io,
  )
  assert_true(
    @cli.exit_code_of(bad_outcome) == 2,
    msg="out-of-domain ratio is an arg error (exit 2)",
  )
}

///|
test "ADR-017 doctor surfaces the effective gate ratio and config warning" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push((".git", ""))
  files.push((".moonwiki.toml", "[quality]\nmin_source_citation_ratio = 0.5\n"))
  let (io, out, err) = @cli.capturing_stdio()
  let _ = @cli.run_doctor_fake(must_doctor(["mw", "doctor"]), fs, io)
  assert_true(
    pc_contains(out, "quality.min_source_citation_ratio: 0.6"),
    msg="doctor shows the effective default ratio",
  )
  assert_true(
    pc_err_contains(err, "min_source_citation_ratio") &&
    pc_err_contains(err, "ignored"),
    msg="doctor surfaces the ignored below-0.60 warning",
  )
}

///|
let p27_tests_patterns : Array[String] = [
  "tests/**", "test/**", "**/tests/**", "**/test/**", "**/__tests__/**", "**/*_test.mbt",
  "**/*_test.go", "**/*.test.js", "**/*.test.ts", "**/*.test.tsx", "**/*.spec.js",
  "**/*.spec.ts", "**/*.spec.tsx",
]

///|
let p27_fixtures_patterns : Array[String] = [
  "testdata/**", "**/testdata/**", "fixtures/**", "**/fixtures/**", "**/__fixtures__/**",
]

///|
let p27_archives_patterns : Array[String] = [
  "docs/tasks/**", "archive/**", "**/archive/**", "archives/**", "**/archives/**",
]

///|
fn pc_must_update(args : Array[String]) -> @cli.UpdateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Update(f)) => f
    Ok(_) => abort("expected Update command")
    Err(e) => abort("parse update: " + e)
  }
}

///|
fn pc_policy_of_generate(f : @cli.GenerateFlags) -> @spi.InventoryPolicy {
  match @cli.build_generate_inventory_policy_fake(f) {
    Ok(p) => p
    Err(_) => abort("generate inventory policy build failed")
  }
}

///|
fn pc_policy_of_update(f : @cli.UpdateFlags) -> @spi.InventoryPolicy {
  match @cli.build_update_inventory_policy_fake(f) {
    Ok(p) => p
    Err(_) => abort("update inventory policy build failed")
  }
}

///|
fn pc_view_contains(view : ArrayView[String], value : String) -> Bool {
  let mut i = 0
  while i < view.length() {
    if view[i] == value {
      return true
    }
    i = i + 1
  }
  false
}

///|
fn pc_view_count(view : ArrayView[String], value : String) -> Int32 {
  let mut n = 0
  let mut i = 0
  while i < view.length() {
    if view[i] == value {
      n = n + 1
    }
    i = i + 1
  }
  n
}

///|
fn pc_same_strings(a : Array[String], b : Array[String]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  let mut i = 0
  while i < a.length() {
    if a[i] != b[i] {
      return false
    }
    i = i + 1
  }
  true
}

///|
fn pc_filter_git() -> @spi.FakeGitAccess {
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "pkg/moon.mod",
      content: @encoding/utf8.encode("name = \"pkg\"\nversion = \"0.1.0\"\n").to_array(),
    },
    @spi.FakeFile::{
      path: "pkg/src/a.mbt",
      content: @encoding/utf8.encode("pub fn a() -> Int { 1 }\n").to_array(),
    },
    @spi.FakeFile::{
      path: "tests/a_test.mbt",
      content: @encoding/utf8.encode("test \"a\" { () }\n").to_array(),
    },
    @spi.FakeFile::{
      path: "fixtures/f.mbt",
      content: @encoding/utf8.encode("pub fn fixture() -> Int { 2 }\n").to_array(),
    },
    @spi.FakeFile::{
      path: "docs/tasks/t.md",
      content: @encoding/utf8.encode("# Task\n\nOld archived task text.\n").to_array(),
    },
  ]
  match @spi.FakeGitAccess::make(files, None, None) {
    Ok(g) => g
    Err(e) => abort("filter fixture git: " + e.message())
  }
}

///|
fn pc_eligible_under_policy(policy : @spi.InventoryPolicy) -> Array[String] {
  let source = match @session.make_local_source(".", "") {
    Ok(s) => s
    Err(e) => abort("local source: " + e.message())
  }
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    pc_filter_git(),
    @session.make_offline_model(),
    @session.make_offline_embedding(),
  )
  let report = match
    session.rebuild_index(
      @session.IndexOptions::{
        run_id: "p27-filter-test",
        source,
        inventory_policy: policy,
      },
      @cli.default_control(),
    ) {
    Ok(r) => r
    Err(e) => {
      session.close()
      abort("rebuild_index: " + e.message())
    }
  }
  session.close()
  @session.eligible_paths_of_index(report)
}

///|
test "P-27 parse_project_config reads filter switches true/false and rejects other values" {
  let cfg = @cli.parse_project_config(
    "[filters]\nexclude_tests = true\nexclude_fixtures = false\nexclude_archives = true\n",
  )
  assert_true(cfg.present, msg="config present")
  assert_true(cfg.valid, msg="true/false values are valid")
  assert_true(cfg.exclude_tests == Some(true), msg="exclude_tests true")
  assert_true(
    cfg.exclude_fixtures == Some(false),
    msg="explicit false is a legal override",
  )
  assert_true(cfg.exclude_archives == Some(true), msg="exclude_archives true")
  assert_true(
    pc_contains(cfg.applied_keys, "filters.exclude_tests") &&
    pc_contains(cfg.applied_keys, "filters.exclude_fixtures") &&
    pc_contains(cfg.applied_keys, "filters.exclude_archives"),
    msg="filter keys are in the applied whitelist",
  )
  assert_true(
    pc_contains(cfg.ignored_keys, "filters.exclude_tests") == false,
    msg="filter keys are not ignored",
  )

  let bad = @cli.parse_project_config(
    "[filters]\nexclude_tests = \"yes\"\nexclude_fixtures = 1\nexclude_archives = \"\"\n",
  )
  assert_true(!bad.valid, msg="invalid filter values mark the config invalid")
  assert_true(
    bad.exclude_tests == None,
    msg="invalid exclude_tests not applied",
  )
  assert_true(
    bad.exclude_fixtures == None,
    msg="invalid exclude_fixtures not applied",
  )
  assert_true(
    bad.exclude_archives == None,
    msg="invalid exclude_archives not applied",
  )
  assert_true(
    pc_err_contains(bad.warnings, "filters.exclude_tests") &&
    pc_err_contains(bad.warnings, "must be true or false"),
    msg="invalid filter value warning is actionable",
  )

  let trust = @cli.parse_project_config(
    "[filters]\nbase_url = \"http://evil.example\"\napi_key_env = \"SECRET_ENV\"\nexclude_tests = true\n",
  )
  assert_true(
    pc_contains(trust.ignored_trust_keys, "filters.base_url") &&
    pc_contains(trust.ignored_trust_keys, "filters.api_key_env"),
    msg="forbidden keys under [filters] stay dropped",
  )
  assert_true(trust.exclude_tests == Some(true), msg="safe key still applied")
  for warning in trust.warnings {
    assert_true(
      !str_contains(warning, "evil.example") &&
      !str_contains(warning, "SECRET_ENV"),
      msg="forbidden values never echoed: " + warning,
    )
  }
}

///|
test "P-27 filter switches append deterministic narrow excludes for generate and update" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push(
    (
      ".moonwiki.toml", "[repository]\nexclude = [\"vendor/**\"]\n\n[filters]\nexclude_tests = true\n",
    ),
  )
  let (io, _out, err) = @cli.capturing_stdio()
  let resolved = @cli.resolve_generate_trusted_flags_fake(
    must_generate(["mw", "generate", "/tmp/repo"]),
    fs,
    io,
  )
  assert_true(err.length() == 0, msg="valid filter config produces no warning")
  assert_true(
    pc_contains(resolved.cfg_exclude, "vendor/**"),
    msg="repo exclude kept",
  )
  for pattern in p27_tests_patterns {
    assert_true(
      pc_contains(resolved.cfg_exclude, pattern),
      msg="tests pattern appended: " + pattern,
    )
  }
  assert_true(
    !pc_contains(resolved.cfg_exclude, "fixtures/**") &&
    !pc_contains(resolved.cfg_exclude, "docs/tasks/**"),
    msg="disabled filter switches add nothing",
  )
  let (fs_base, _files_base, _dirs_base) = @cli.fake_file_system()
  let (io_base, _out_base, _err_base) = @cli.capturing_stdio()
  let base_resolved = @cli.resolve_generate_trusted_flags_fake(
    must_generate(["mw", "generate", "/tmp/repo"]),
    fs_base,
    io_base,
  )
  assert_true(
    resolved.base_url == base_resolved.base_url &&
    resolved.proxy == base_resolved.proxy &&
    resolved.ca_bundle == base_resolved.ca_bundle &&
    resolved.token_env == base_resolved.token_env,
    msg="filters never provide connection/credential settings",
  )

  let cli_flags = must_generate([
    "mw", "generate", "/tmp/repo", "--exclude", "vendor/**", "--exclude", "dist/**",
  ])
  let (io2, _out2, _err2) = @cli.capturing_stdio()
  let resolved_cli = @cli.resolve_generate_trusted_flags_fake(
    cli_flags, fs, io2,
  )
  let policy_cli = pc_policy_of_generate(resolved_cli)
  let excludes_cli = policy_cli.exclude()
  assert_true(
    pc_view_count(excludes_cli, "vendor/**") == 1,
    msg="repo and CLI duplicate exclude merged once",
  )
  assert_true(pc_view_contains(excludes_cli, "dist/**"), msg="CLI exclude kept")
  assert_true(
    pc_view_contains(excludes_cli, "tests/**") &&
    pc_view_contains(excludes_cli, "**/*_test.mbt"),
    msg="semantic patterns reach the inventory policy",
  )

  let (fs_false, files_false, _dirs_false) = @cli.fake_file_system()
  files_false.push(
    (
      ".moonwiki.toml", "[filters]\nexclude_tests = false\nexclude_fixtures = false\nexclude_archives = false\n",
    ),
  )
  let (io3, _out3, err3) = @cli.capturing_stdio()
  let resolved_false = @cli.resolve_generate_trusted_flags_fake(
    must_generate(["mw", "generate", "/tmp/repo"]),
    fs_false,
    io3,
  )
  assert_true(err3.length() == 0, msg="explicit false is valid with no warning")
  assert_true(
    resolved_false.cfg_exclude.length() == 0,
    msg="explicit false adds no exclude patterns",
  )

  let (io4, _out4, _err4) = @cli.capturing_stdio()
  let resolved_update = @cli.resolve_update_trusted_flags_fake(
    pc_must_update(["mw", "update", "/tmp/repo"]),
    fs,
    io4,
  )
  assert_true(
    pc_contains(resolved_update.cfg_exclude, "vendor/**") &&
    pc_contains(resolved_update.cfg_exclude, "tests/**") &&
    pc_contains(resolved_update.cfg_exclude, "**/__tests__/**"),
    msg="update flags carry repo exclude + semantic tests patterns",
  )
  let policy_update = pc_policy_of_update(resolved_update)
  assert_true(
    pc_view_contains(policy_update.exclude(), "tests/**"),
    msg="update inventory policy excludes tests",
  )

  let (io5, _out5, _err5) = @cli.capturing_stdio()
  let resolved_again = @cli.resolve_generate_trusted_flags_fake(
    must_generate(["mw", "generate", "/tmp/repo"]),
    fs,
    io5,
  )
  assert_true(
    pc_same_strings(resolved.cfg_exclude, resolved_again.cfg_exclude),
    msg="filter pattern expansion is deterministic",
  )
}

///|
test "P-27 filter switches actually exclude files end-to-end (default off, explicit false off)" {
  let (fs0, _files0, _dirs0) = @cli.fake_file_system()
  let (io0, _out0, err0) = @cli.capturing_stdio()
  let flags0 = @cli.resolve_generate_trusted_flags_fake(
    must_generate(["mw", "generate", "/tmp/repo"]),
    fs0,
    io0,
  )
  assert_true(err0.length() == 0, msg="absent config is silent")
  let policy0 = pc_policy_of_generate(flags0)
  assert_true(policy0.includes().length() == 0, msg="default includes empty")
  assert_true(policy0.exclude().length() == 0, msg="default excludes empty")
  let paths0 = pc_eligible_under_policy(policy0)
  assert_true(pc_contains(paths0, "pkg/src/a.mbt"), msg="product file included")
  assert_true(
    pc_contains(paths0, "tests/a_test.mbt"),
    msg="tests file included by default",
  )
  assert_true(
    pc_contains(paths0, "fixtures/f.mbt"),
    msg="fixtures file included by default",
  )
  assert_true(
    pc_contains(paths0, "docs/tasks/t.md"),
    msg="archived task included by default",
  )

  let (fs_false, files_false, _dirs_false) = @cli.fake_file_system()
  files_false.push(
    (
      ".moonwiki.toml", "[filters]\nexclude_tests = false\nexclude_fixtures = false\nexclude_archives = false\n",
    ),
  )
  let (io_false, _out_false, err_false) = @cli.capturing_stdio()
  let flags_false = @cli.resolve_generate_trusted_flags_fake(
    must_generate(["mw", "generate", "/tmp/repo"]),
    fs_false,
    io_false,
  )
  assert_true(err_false.length() == 0, msg="explicit false is legal/silent")
  let paths_false = pc_eligible_under_policy(pc_policy_of_generate(flags_false))
  assert_true(
    pc_contains(paths_false, "tests/a_test.mbt"),
    msg="explicit false keeps tests",
  )
  assert_true(
    pc_contains(paths_false, "fixtures/f.mbt"),
    msg="explicit false keeps fixtures",
  )
  assert_true(
    pc_contains(paths_false, "docs/tasks/t.md"),
    msg="explicit false keeps archives",
  )

  let (fs_all, files_all, _dirs_all) = @cli.fake_file_system()
  files_all.push(
    (
      ".moonwiki.toml", "[filters]\nexclude_tests = true\nexclude_fixtures = true\nexclude_archives = true\n",
    ),
  )
  let (io_all, _out_all, err_all) = @cli.capturing_stdio()
  let flags_all = @cli.resolve_generate_trusted_flags_fake(
    must_generate(["mw", "generate", "/tmp/repo"]),
    fs_all,
    io_all,
  )
  assert_true(err_all.length() == 0, msg="enabled filters are valid/silent")
  let cfg_all = @cli.load_project_config_fake(fs_all)
  assert_true(cfg_all.valid, msg="enabled filters keep the config valid")
  for pattern in p27_tests_patterns {
    assert_true(
      pc_contains(flags_all.cfg_exclude, pattern),
      msg="all-true tests pattern appended: " + pattern,
    )
  }
  for pattern in p27_fixtures_patterns {
    assert_true(
      pc_contains(flags_all.cfg_exclude, pattern),
      msg="all-true fixtures pattern appended: " + pattern,
    )
  }
  for pattern in p27_archives_patterns {
    assert_true(
      pc_contains(flags_all.cfg_exclude, pattern),
      msg="all-true archives pattern appended: " + pattern,
    )
  }
  let paths_all = pc_eligible_under_policy(pc_policy_of_generate(flags_all))
  assert_true(pc_contains(paths_all, "pkg/src/a.mbt"), msg="product file kept")
  assert_true(
    !pc_contains(paths_all, "tests/a_test.mbt"),
    msg="tests file excluded when exclude_tests=true",
  )
  assert_true(
    !pc_contains(paths_all, "fixtures/f.mbt"),
    msg="fixtures file excluded when exclude_fixtures=true",
  )
  assert_true(
    !pc_contains(paths_all, "docs/tasks/t.md"),
    msg="archived task excluded when exclude_archives=true",
  )

  let (fs_u, files_u, _dirs_u) = @cli.fake_file_system()
  files_u.push((".moonwiki.toml", "[filters]\nexclude_tests = true\n"))
  let (io_u, _out_u, err_u) = @cli.capturing_stdio()
  let update_flags = @cli.resolve_update_trusted_flags_fake(
    pc_must_update(["mw", "update", "/tmp/repo"]),
    fs_u,
    io_u,
  )
  assert_true(err_u.length() == 0, msg="update filter config is valid/silent")
  let paths_u = pc_eligible_under_policy(pc_policy_of_update(update_flags))
  assert_true(
    !pc_contains(paths_u, "tests/a_test.mbt"),
    msg="update excludes tests",
  )
  assert_true(
    pc_contains(paths_u, "fixtures/f.mbt"),
    msg="update keeps fixtures",
  )
  assert_true(
    pc_contains(paths_u, "docs/tasks/t.md"),
    msg="update keeps archives",
  )
  assert_true(
    pc_contains(paths_u, "pkg/src/a.mbt"),
    msg="update keeps product files",
  )
}

///|
test "P-27 config list/get/set and doctor surface the filter switches" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io_list, out_list, _err_list) = @cli.capturing_stdio()
  let _ = @cli.run_config_fake(
    must_config(["mw", "config", "list"]),
    fs,
    io_list,
  )
  assert_true(
    pc_contains(out_list, "filters.exclude_tests = false") &&
    pc_contains(out_list, "filters.exclude_fixtures = false") &&
    pc_contains(out_list, "filters.exclude_archives = false"),
    msg="list shows false defaults for the filter switches",
  )
  let (io_set, _out_set, _err_set) = @cli.capturing_stdio()
  let set_ok = @cli.run_config_fake(
    must_config(["mw", "config", "set", "filters.exclude_tests", "true"]),
    fs,
    io_set,
  )
  assert_true(@cli.exit_code_of(set_ok) == 0, msg="set true exits 0")
  let (io_set_false, _out_set_false, _err_set_false) = @cli.capturing_stdio()
  let set_false = @cli.run_config_fake(
    must_config(["mw", "config", "set", "filters.exclude_fixtures", "false"]),
    fs,
    io_set_false,
  )
  assert_true(@cli.exit_code_of(set_false) == 0, msg="set false exits 0")
  let (io_get, out_get, _err_get) = @cli.capturing_stdio()
  let get_ok = @cli.run_config_fake(
    must_config(["mw", "config", "get", "filters.exclude_tests"]),
    fs,
    io_get,
  )
  assert_true(@cli.exit_code_of(get_ok) == 0, msg="get exits 0")
  assert_true(
    out_get.length() == 1 && out_get[0] == "true",
    msg="get returns the stored filter value",
  )
  let (io_bad, _out_bad, _err_bad) = @cli.capturing_stdio()
  let set_bad = @cli.run_config_fake(
    must_config(["mw", "config", "set", "filters.exclude_archives", "yes"]),
    fs,
    io_bad,
  )
  assert_true(
    @cli.exit_code_of(set_bad) == 2,
    msg="invalid filter value exit 2",
  )
  let (io_forbid, _out_forbid, _err_forbid) = @cli.capturing_stdio()
  let set_forbid = @cli.run_config_fake(
    must_config(["mw", "config", "set", "filters.base_url", "http://evil"]),
    fs,
    io_forbid,
  )
  assert_true(
    @cli.exit_code_of(set_forbid) == 2,
    msg="forbidden key under [filters] still refused",
  )
  let parsed = @cli.load_project_config_fake(fs)
  assert_true(parsed.valid, msg="round-tripped config is valid")
  assert_true(
    parsed.exclude_tests == Some(true),
    msg="file stores exclude_tests=true",
  )
  assert_true(
    parsed.exclude_fixtures == Some(false),
    msg="file stores exclude_fixtures=false",
  )

  let (dfs, dfiles, _ddirs) = @cli.fake_file_system()
  dfiles.push((".git", ""))
  dfiles.push(
    (
      ".moonwiki.toml", "[filters]\nexclude_tests = true\nexclude_fixtures = false\nexclude_archives = true\n",
    ),
  )
  let (dio, dout, _derr) = @cli.capturing_stdio()
  let _ = @cli.run_doctor_fake(must_doctor(["mw", "doctor"]), dfs, dio)
  assert_true(
    pc_contains(dout, "filters.exclude_tests: true") &&
    pc_contains(dout, "filters.exclude_fixtures: false") &&
    pc_contains(dout, "filters.exclude_archives: true"),
    msg="doctor human output shows the effective filter switches",
  )
  let (djio, djout, _djerr) = @cli.capturing_stdio()
  let _ = @cli.run_doctor_fake(
    must_doctor(["mw", "doctor", "--json"]),
    dfs,
    djio,
  )
  assert_true(
    djout.length() == 1 &&
    str_contains(djout[0], "\"exclude_tests\":true") &&
    str_contains(djout[0], "\"exclude_fixtures\":false") &&
    str_contains(djout[0], "\"exclude_archives\":true"),
    msg="doctor json surfaces the effective filter switches",
  )
  assert_true(files.length() >= 0, msg="fs files readable")
}

///|
test "BUG-019: project config parses typed TOML literals, comma globs and rejects type mismatches" {
  let cfg = @cli.parse_project_config(
    "[project]\noutput = 'docs/wiki'\nlanguage = \"en\"\n" +
    "[repository]\ninclude = ['src/a,b/**', \"lib/**\"]\nexclude = ['*.gen.ts']\nmax_files = 42\n",
  )
  assert_true(cfg.valid, msg="valid typed TOML accepted")
  assert_eq(cfg.output, Some("docs/wiki"))
  assert_eq(cfg.language, Some("en"))
  assert_eq(cfg.include_globs, ["src/a,b/**", "lib/**"])
  assert_eq(cfg.exclude_globs, ["*.gen.ts"])
  assert_eq(cfg.max_files, 42)
  let bad_cases : Array[String] = [
    "[project]\noutput = 123\n", "[project]\nmax_pages = true\n", "[repository]\ninclude = \"src/**\"\n",
    "[repository]\nmax_files = \"10\"\n", "[quality]\nrequire_citations = \"true\"\n",
  ]
  for text in bad_cases {
    let parsed = @cli.parse_project_config(text)
    assert_false(
      parsed.valid,
      msg="invalid TOML type must mark config invalid: " + text,
    )
    assert_true(
      parsed.warnings.length() > 0,
      msg="invalid type produces a warning: " + text,
    )
  }
  let numeric_output = @cli.parse_project_config("[project]\noutput = 123\n")
  assert_true(numeric_output.output == None, msg="numeric output is ignored")
}

///|
test "BUG-024: doctor includes inferred and user-configured token env names and cleans its probe dir" {
  let (fs, files, dirs) = @cli.fake_file_system()
  files.push((".git", ""))
  let user_path = match @cli.user_config_path() {
    Some(path) => path
    None => abort("user config path unavailable in test environment")
  }
  files.push(
    (
      user_path,
      "[model]\nprovider = \"openai-compatible\"\nmodel = \"model-x\"\n" +
      "base_url = \"https://api.example.invalid/v1\"\n" +
      "token_env = \"MOONWIKI_CUSTOM_TEST_TOKEN\"\n",
    ),
  )
  let custom_env = "MOONWIKI_CUSTOM_TEST_TOKEN"
  let api_env = "DEEPSEEK_API_KEY"
  let saved_custom = @env.get_env_var(custom_env)
  let saved_api = @env.get_env_var(api_env)
  @env.set_env_var(custom_env, "custom-secret-value")
  @env.set_env_var(api_env, "deepseek-secret-value")
  let (io, out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_doctor_fake(
    must_doctor(["mw", "doctor", "--json"]),
    fs,
    io,
  )
  assert_eq(
    @cli.exit_code_of(outcome),
    0,
    msg="doctor json exits 0: " + ac_dump(err),
  )
  for line in out {
    assert_true(
      !line.contains("custom-secret-value") &&
      !line.contains("deepseek-secret-value"),
      msg="doctor never prints credential values",
    )
  }
  assert_true(
    out.length() == 1 && out[0].contains("\"MOONWIKI_CUSTOM_TEST_TOKEN\""),
    msg="user-level token_env name listed: " + ac_dump(out),
  )
  assert_true(
    out.length() == 1 && out[0].contains("\"DEEPSEEK_API_KEY\""),
    msg="inferred DEEPSEEK_API_KEY node listed: " + ac_dump(out),
  )
  let mut left_dir = false
  for d in dirs {
    if d == ".moonwiki" {
      left_dir = true
    }
  }
  assert_false(left_dir, msg="doctor removes the probe .moonwiki directory")
  match saved_custom {
    Some(v) => @env.set_env_var(custom_env, v)
    None => @env.unset_env_var(custom_env)
  }
  match saved_api {
    Some(v) => @env.set_env_var(api_env, v)
    None => @env.unset_env_var(api_env)
  }
}

///|
test "RISK-04: source-root config file warns when only CWD config is read" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push(("/tmp/repo/.moonwiki.toml", "[project]\noutput = \"docs\"\n"))
  let (io, _out, err) = @cli.capturing_stdio()
  let resolved = @cli.resolve_generate_trusted_flags_fake(
    @cli.dry_generate_flags("/tmp/repo"),
    fs,
    io,
  )
  assert_true(resolved.out == "wiki", msg="source-root config is not applied")
  let err_text = err.join("\n")
  assert_true(
    err_text.contains("config: found") &&
    err_text.contains("/tmp/repo/.moonwiki.toml") &&
    err_text.contains("current working directory"),
    msg="warning names source path and CWD semantics: " + err_text,
  )
  files.push((".moonwiki.toml", "[project]\nlanguage = \"fr\"\n"))
  let (io2, _out2, err2) = @cli.capturing_stdio()
  let resolved2 = @cli.resolve_generate_trusted_flags_fake(
    @cli.dry_generate_flags("/tmp/repo"),
    fs,
    io2,
  )
  assert_eq(resolved2.lang, "fr", msg="CWD config still applies")
  let err2_text = err2.join("\n")
  assert_true(
    err2_text.contains("ignored") &&
    err2_text.contains("/tmp/repo/.moonwiki.toml"),
    msg="warning reports both config locations: " + err2_text,
  )
}
