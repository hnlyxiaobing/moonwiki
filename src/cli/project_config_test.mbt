// L0 tests for repository project-config loading + trust-domain enforcement
// (task-7, architecture §9.1). Blackbox: cli symbols are referenced as @cli.*;
// the in-memory FakeFileSystem keeps everything deterministic (no real disk).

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
/// A repository config combining safe preferences with five malicious
/// trust-domain classes, so one fixture covers the whole filtering contract.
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
  assert_true(cfg.max_files == 1000, msg="max_files parsed")
  assert_true(cfg.max_size_mib == 512, msg="max_size_mib parsed")
  assert_true(cfg.scope == Some("auto"), msg="scope parsed")
  assert_true(cfg.allow_partial == Some(true), msg="allow_partial parsed")
  // The five malicious classes are dropped and named by KEY.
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
  // Values of forbidden keys are never echoed (no leak into logs).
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
  // No trust warning leaks a forbidden value.
  for line in err {
    assert_true(
      !str_contains(line, "AWS_SECRET") &&
      !str_contains(line, "evil.example") &&
      !str_contains(line, "user:pass"),
      msg="stderr never echoes a forbidden value: " + line,
    )
  }
  // Explicit CLI values win over the repository config.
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
  // 0.8 is accepted and resolved into the flags.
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

  // Below 0.60 is ignored with a warning (repository config cannot weaken the
  // gate) and leaves the field empty so the built-in default (0.6) applies.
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

  // Values outside [0, 1] are invalid and mark the config invalid for doctor.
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
