// L0 tests for the user-level trusted config (task: quick-start repair).

///|
fn uc_must_config(args : Array[String]) -> @cli.ConfigFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Config(f)) => f
    _ => abort("expected Config")
  }
}

///|
fn uc_must_generate(args : Array[String]) -> @cli.GenerateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Generate(f)) => f
    _ => abort("expected Generate")
  }
}

///|
fn uc_user_path() -> String {
  match @cli.user_config_path() {
    Some(p) => p
    None => abort("user home must be available in the test process")
  }
}

///|
fn uc_any_contains(lines : Array[String], needle : String) -> Bool {
  for line in lines {
    if line.contains(needle) {
      return true
    }
  }
  false
}

///|
test "--user set writes model keys to the user-level trusted config" {
  let (fs, files, dirs) = @cli.fake_file_system()
  let path = uc_user_path()
  let (io, out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_config_fake(
    uc_must_config([
      "mw", "config", "set", "--user", "model.base_url", "https://api.deepseek.com",
    ]),
    fs,
    io,
  )
  assert_true(@cli.exit_code_of(outcome) == 0, msg="set --user succeeds")
  let mut written = false
  for (p, content) in files {
    if p == path {
      written = true
      assert_true(
        content.contains("https://api.deepseek.com"),
        msg="the user config holds the base url",
      )
      assert_true(content.contains("[model]"), msg="the [model] section exists")
    }
  }
  assert_true(
    written,
    msg="the user-level file (not .moonwiki.toml) is written",
  )
  let mut touched_repo = false
  for (p, _) in files {
    if p == ".moonwiki.toml" {
      touched_repo = true
    }
  }
  assert_true(!touched_repo, msg="the repository config is untouched")
  let mut made_dir = false
  for d in dirs {
    if d.contains(".moonwiki") {
      made_dir = true
    }
  }
  assert_true(made_dir, msg="the user config directory is created")
  let _ = (out, err)
}

///|
test "user config supplies model defaults; explicit CLI flags win" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push(
    (
      uc_user_path(),
      "[model]\nprovider = \"openai-compatible\"\n" +
      "model = \"deepseek-chat\"\n" +
      "base_url = \"https://api.deepseek.com\"\n" +
      "token_env = \"DEEPSEEK_API_KEY\"\n",
    ),
  )
  let cfg = @cli.load_user_config_fake(fs)
  assert_true(cfg.present, msg="user config is loaded")
  let bare = uc_must_generate([
    "mw", "generate", "https://github.com/owner/repo",
  ])
  let filled = @cli.apply_user_config_to_generate_flags(bare, cfg)
  assert_true(filled.model == "deepseek-chat", msg="model default is applied")
  assert_true(
    filled.base_url == "https://api.deepseek.com",
    msg="base_url default is applied",
  )
  assert_true(
    filled.provider == "openai-compatible",
    msg="provider default is applied",
  )
  assert_true(
    filled.token_env == "DEEPSEEK_API_KEY",
    msg="token env NAME default is applied",
  )
  assert_true(
    !filled.token_env_explicit,
    msg="a configured token env is not a CLI flag, so it is never reused as a git credential",
  )
  let cli_token = uc_must_generate([
    "mw", "generate", "https://github.com/owner/repo", "--token-env", "MY_KEY",
  ])
  assert_true(
    @cli.apply_user_config_to_generate_flags(cli_token, cfg).token_env_explicit,
    msg="an explicit CLI --token-env keeps the legacy git fallback",
  )
  let explicit = uc_must_generate([
    "mw", "generate", "https://github.com/owner/repo", "--model", "cli-model", "--base-url",
    "http://localhost:1", "--token-env", "MY_KEY",
  ])
  let kept = @cli.apply_user_config_to_generate_flags(explicit, cfg)
  assert_true(kept.model == "cli-model", msg="CLI model wins")
  assert_true(kept.base_url == "http://localhost:1", msg="CLI base_url wins")
  assert_true(kept.token_env == "MY_KEY", msg="CLI token env wins")
}

///|
test "a platform-inferred token env is never explicit" {
  let (fs, _files, _dirs) = @cli.fake_file_system()
  let cfg = @cli.load_user_config_fake(fs)
  assert_true(!cfg.present, msg="no user config in the fake file system")
  let bare = uc_must_generate(["mw", "generate", "."])
  let filled = @cli.apply_user_config_to_generate_flags(bare, cfg)
  assert_true(
    !filled.token_env_explicit || filled.token_env.length() == 0,
    msg="an inferred name cannot be reused as a remote-git credential",
  )
}

///|
test "user config never stores a token value and rejects unknown keys" {
  let (fs, _files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_config_fake(
    uc_must_config([
      "mw", "config", "set", "--user", "model.token_env", "sk-secret",
    ]),
    fs,
    io,
  )
  assert_true(@cli.exit_code_of(outcome) == 2, msg="a token value is refused")
  assert_true(
    uc_any_contains(err, "environment variable NAME"),
    msg="the error explains only the NAME may be stored",
  )
  let (io2, _out2, err2) = @cli.capturing_stdio()
  let bad = @cli.run_config_fake(
    uc_must_config(["mw", "config", "set", "--user", "model.api_key", "leak"]),
    fs,
    io2,
  )
  assert_true(
    @cli.exit_code_of(bad) == 2,
    msg="only whitelisted keys are settable",
  )
  assert_true(
    uc_any_contains(err2, "refusing to write"),
    msg="unknown keys are refused with a trust-domain message",
  )
}

///|
test "repo-config refusal now points at an existing --user command" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push((".moonwiki.toml", "[project]\nlanguage = \"en\"\n"))
  let (io, _out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_config_fake(
    uc_must_config(["mw", "config", "set", "model.model", "deepseek-chat"]),
    fs,
    io,
  )
  assert_true(
    @cli.exit_code_of(outcome) == 2,
    msg="repo config stays untrusted",
  )
  assert_true(
    uc_any_contains(err, "--user"),
    msg="the hint names a command that actually exists",
  )
}

///|
test "ADR-022 user config declares model.max_output_tokens capability" {
  let (fs, _files, _dirs) = @cli.fake_file_system()
  let (io, _out, _err) = @cli.capturing_stdio()
  let outcome = @cli.run_config_fake(
    uc_must_config([
      "mw", "config", "set", "--user", "model.max_output_tokens", "8192",
    ]),
    fs,
    io,
  )
  assert_true(@cli.exit_code_of(outcome) == 0, msg="capability key is settable")
  let cfg = @cli.load_user_config_fake(fs)
  assert_true(
    cfg.max_output_tokens == Some("8192"),
    msg="user config carries the declared output limit",
  )
  let filled = @cli.apply_user_config_to_generate_flags(
    uc_must_generate(["mw", "generate", "."]),
    cfg,
  )
  assert_true(
    filled.cfg_model_max_output_tokens == Some("8192"),
    msg="flags receive the trusted capability declaration",
  )
  // Out-of-range values are rejected at write time (exit 2).
  let (io_bad, _ob, err_bad) = @cli.capturing_stdio()
  let bad = @cli.run_config_fake(
    uc_must_config([
      "mw", "config", "set", "--user", "model.max_output_tokens", "99",
    ]),
    fs,
    io_bad,
  )
  assert_true(
    @cli.exit_code_of(bad) == 2,
    msg="out-of-range output capability is rejected",
  )
  assert_true(
    uc_any_contains(err_bad, "256, 16384"),
    msg="error states the accepted range",
  )
}

///|
test "ADR-022 --strict-quality is parsed for generate and update" {
  match @cli.parse_args(["mw", "generate", ".", "--strict-quality"]) {
    Ok(@cli.Command::Generate(f)) =>
      assert_true(f.strict_quality, msg="generate strict-quality parsed")
    _ => abort("expected generate flags")
  }
  match @cli.parse_args(["mw", "update", ".", "--strict-quality"]) {
    Ok(@cli.Command::Update(f)) =>
      assert_true(f.strict_quality, msg="update strict-quality parsed")
    _ => abort("expected update flags")
  }
  match @cli.parse_args(["mw", "generate", "."]) {
    Ok(@cli.Command::Generate(f)) =>
      assert_true(!f.strict_quality, msg="generate default is advisory")
    _ => abort("expected generate flags")
  }
}

///|
test "ADR-037 model.response_timeout_ms is a trusted additive key" {
  let (fs, _files, _dirs) = @cli.fake_file_system()
  let (io, _out, _err) = @cli.capturing_stdio()
  let ok = @cli.run_config_fake(
    uc_must_config([
      "mw", "config", "set", "--user", "model.response_timeout_ms", "120000",
    ]),
    fs,
    io,
  )
  assert_true(@cli.exit_code_of(ok) == 0, msg="timeout key is settable")
  let cfg = @cli.load_user_config_fake(fs)
  assert_true(
    cfg.response_timeout_ms == Some("120000"),
    msg="user config carries the response timeout",
  )
  let filled = @cli.apply_user_config_to_generate_flags(
    uc_must_generate(["mw", "generate", "."]),
    cfg,
  )
  assert_true(
    filled.cfg_model_response_timeout_ms == Some("120000"),
    msg="generate flags receive the trusted timeout",
  )
  let updated = @cli.apply_user_config_to_update_flags(
    match @cli.parse_args(["mw", "update", "."]) {
      Ok(@cli.Command::Update(f)) => f
      _ => abort("expected Update")
    },
    cfg,
  )
  assert_true(
    updated.cfg_model_response_timeout_ms == Some("120000"),
    msg="update flags receive the trusted timeout",
  )
  assert_true(
    @cli.parse_args([
      "mw", "config", "set", "--user", "model.response_timeout_ms", "0",
    ])
    is Ok(_),
    msg="parse itself stays lexical",
  )
  let (io_bad, _ob, err_bad) = @cli.capturing_stdio()
  let bad = @cli.run_config_fake(
    uc_must_config([
      "mw", "config", "set", "--user", "model.response_timeout_ms", "0",
    ]),
    fs,
    io_bad,
  )
  assert_true(
    @cli.exit_code_of(bad) == 2,
    msg="out-of-range response timeout is rejected with exit 2",
  )
  assert_true(
    uc_any_contains(err_bad, "model.response_timeout_ms"),
    msg="error names the trusted key",
  )
  let (io_big, _obig, _ebig) = @cli.capturing_stdio()
  let too_big = @cli.run_config_fake(
    uc_must_config([
      "mw", "config", "set", "--user", "model.response_timeout_ms", "600001",
    ]),
    fs,
    io_big,
  )
  assert_true(
    @cli.exit_code_of(too_big) == 2,
    msg="timeout above the platform cap is rejected",
  )
  let (io_text, _ot, _et) = @cli.capturing_stdio()
  let not_int = @cli.run_config_fake(
    uc_must_config([
      "mw", "config", "set", "--user", "model.response_timeout_ms", "soon",
    ]),
    fs,
    io_text,
  )
  assert_true(
    @cli.exit_code_of(not_int) == 2,
    msg="non-integer response timeout is rejected",
  )
}
