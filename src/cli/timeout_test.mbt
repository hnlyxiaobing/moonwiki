// L0 tests for ADR-037 timeout layering, trusted timeout config precedence,
// startup visibility and model-profile preflight warnings.

///|
fn timeout_generate_flags(args : Array[String]) -> @cli.GenerateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Generate(f)) => f
    _ => abort("expected Generate flags")
  }
}

///|
test "ADR-037 default response timeout is 300s, CLI and config can override" {
  let bare = timeout_generate_flags(["mw", "generate", "."])
  match @cli.effective_generate_timeout_ms(bare) {
    Ok(ms) =>
      assert_true(
        ms == 300_000,
        msg="default timeout is 300000, got " + ms.to_string(),
      )
    Err(msg) => abort("default timeout error: " + msg)
  }
  let cli = timeout_generate_flags([
    "mw", "generate", ".", "--timeout-ms", "45000",
  ])
  match @cli.effective_generate_timeout_ms(cli) {
    Ok(ms) =>
      assert_true(ms == 45_000, msg="CLI timeout wins, got " + ms.to_string())
    Err(msg) => abort("cli timeout error: " + msg)
  }
  // Trusted user config supplies the default when --timeout-ms is absent; an
  // explicit CLI value still wins.
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push((uc_user_path(), "[model]\nresponse_timeout_ms = \"120000\"\n"))
  let (io, _out, _err) = @cli.capturing_stdio()
  let filled = @cli.resolve_generate_trusted_flags_fake(bare, fs, io)
  match @cli.effective_generate_timeout_ms(filled) {
    Ok(ms) =>
      assert_true(
        ms == 120_000,
        msg="config timeout applies, got " + ms.to_string(),
      )
    Err(msg) => abort("config timeout error: " + msg)
  }
  let filled_cli = @cli.resolve_generate_trusted_flags_fake(cli, fs, io)
  match @cli.effective_generate_timeout_ms(filled_cli) {
    Ok(ms) =>
      assert_true(
        ms == 45_000,
        msg="CLI overrides config, got " + ms.to_string(),
      )
    Err(msg) => abort("cli-over-config error: " + msg)
  }
}

///|
test "ADR-037 invalid timeout values are rejected with exit 2" {
  // A leading-dash negative value is rejected by the parser before this
  // point (covered by the config range tests); these reach model assembly.
  for bad in ["0", "abc", "600001"] {
    let flags = timeout_generate_flags([
      "mw", "generate", ".", "--provider", "openai-compatible", "--base-url", "http://127.0.0.1:9/v1",
      "--model", "m", "--timeout-ms", bad,
    ])
    match @cli.model_of_generate_flags(flags) {
      Ok(_) => abort("invalid --timeout-ms accepted: " + bad)
      Err(c) =>
        assert_true(
          @cli.exit_code_of(c) == 2,
          msg="invalid --timeout-ms must be exit 2: " + bad,
        )
    }
  }
  // A syntactically valid `--timeout-ms` parser result still rejects out of
  // range values through the config path (model.response_timeout_ms).
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push((uc_user_path(), "[model]\nresponse_timeout_ms = \"600001\"\n"))
  let (io, _out, _err) = @cli.capturing_stdio()
  let bare = timeout_generate_flags([
    "mw", "generate", ".", "--provider", "openai-compatible", "--base-url", "http://127.0.0.1:9/v1",
    "--model", "m",
  ])
  let resolved = @cli.resolve_generate_trusted_flags_fake(bare, fs, io)
  match @cli.model_of_generate_flags(resolved) {
    Ok(_) => abort("out-of-range config timeout accepted")
    Err(c) =>
      assert_true(
        @cli.exit_code_of(c) == 2,
        msg="invalid model.response_timeout_ms -> exit 2",
      )
  }
}

///|
test "ADR-037 model profiles and slow-model timeout warning" {
  assert_true(
    @session.model_profile_label("doubao-seed-2.1-pro") ==
    "doubao-seed-2.1-pro[slow]",
    msg="doubao profile is slow",
  )
  assert_true(
    @session.model_profile_label("deepseek-v4.1-flash-1214") ==
    "deepseek-v4.1-flash-1214[unverified]",
    msg="current model has an unverified safe profile",
  )
  assert_true(
    @session.model_profile_label("some-unseen-model") == "unknown[unverified]",
    msg="unknown model falls back safely",
  )
  match
    @session.model_timeout_preflight_warning("doubao-seed-2.1-pro", 30_000) {
    Some(warning) => {
      assert_true(warning.contains("doubao-seed-2.1-pro"), msg=warning)
      assert_true(warning.contains("300000"), msg=warning)
      assert_true(warning.contains("--timeout-ms"), msg=warning)
      assert_true(warning.contains("model.response_timeout_ms"), msg=warning)
    }
    None => abort("short timeout for slow model must warn")
  }
  match
    @session.model_timeout_preflight_warning("doubao-seed-2.1-pro", 300_000) {
    Some(warning) => abort("adequate timeout must not warn: " + warning)
    None => ()
  }
  match
    @session.model_timeout_preflight_warning("deepseek-v4.1-flash-1214", 30_000) {
    Some(warning) =>
      assert_true(warning.contains("deepseek-v4.1-flash-1214"), msg=warning)
    None => abort("generic short-timeout warning expected")
  }
}

///|
test "ADR-037 startup line shows effective timeout and profile; short slow timeout warns" {
  let (session, _model) = fake_session()
  let (clock, _advance) = @cli.fake_clock(0L)
  let (io, _out, err, status) = @cli.capturing_stdio_with_status()
  let (fs, _files, _dirs) = @cli.fake_file_system()
  let f = timeout_generate_flags([
    "mw", "generate", ".", "--dry-run", "--model", "doubao-seed-2.1-pro", "--provider",
    "openai-compatible", "--base-url", "http://127.0.0.1:9/v1", "--timeout-ms", "30000",
  ])
  let outcome = @cli.run_generate_persist_human_fake(f, session, fs, io, clock)
  session.close()
  assert_true(@cli.exit_code_of(outcome) == 0, msg="dry-run succeeds")
  assert_true(status.length() > 0, msg="startup status rendered")
  assert_true(
    str_contains(status[0], "timeout_ms=30000") &&
    str_contains(status[0], "connect_timeout_ms=15000") &&
    str_contains(status[0], "profile=doubao-seed-2.1-pro[slow]"),
    msg="startup line carries effective timeout/profile: " + status[0],
  )
  let mut warned = false
  for line in err {
    if str_contains(line, "slow-response profile") &&
      str_contains(line, "300000") {
      warned = true
    }
  }
  assert_true(warned, msg="slow model with short timeout warns before start")
}

///|
test "ADR-037 trusted config timeout appears in the startup line" {
  let (session, _model) = fake_session()
  let (clock, _advance) = @cli.fake_clock(0L)
  let (io, _out, err, status) = @cli.capturing_stdio_with_status()
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push((uc_user_path(), "[model]\nresponse_timeout_ms = \"120000\"\n"))
  let bare = timeout_generate_flags([
    "mw", "generate", ".", "--dry-run", "--model", "deepseek-v4.1-flash-1214", "--provider",
    "openai-compatible", "--base-url", "http://127.0.0.1:9/v1",
  ])
  let (cfg_io, _co, _ce) = @cli.capturing_stdio()
  let resolved = @cli.resolve_generate_trusted_flags_fake(bare, fs, cfg_io)
  let outcome = @cli.run_generate_persist_human_fake(
    resolved, session, fs, io, clock,
  )
  session.close()
  assert_true(@cli.exit_code_of(outcome) == 0, msg="dry-run succeeds")
  assert_true(status.length() > 0, msg="startup status rendered")
  assert_true(
    str_contains(status[0], "timeout_ms=120000") &&
    str_contains(status[0], "profile=deepseek-v4.1-flash-1214[unverified]"),
    msg="config timeout visible at startup: " + status[0],
  )
  // 120000 is below the safe 300000 default, so the generic preflight warning
  // is emitted too (non-fatal).
  let mut warned = false
  for line in err {
    if str_contains(line, "below the safe generation default") {
      warned = true
    }
  }
  assert_true(warned, msg="short configured timeout warns once at startup")
}

///|
test "ADR-037 default startup line uses the 300s timeout" {
  let (session, _model) = fake_session()
  let (clock, _advance) = @cli.fake_clock(0L)
  let (io, _out, err, status) = @cli.capturing_stdio_with_status()
  let (fs, _files, _dirs) = @cli.fake_file_system()
  let f = @cli.dry_generate_flags(".")
  let outcome = @cli.run_generate_persist_human_fake(f, session, fs, io, clock)
  session.close()
  assert_true(@cli.exit_code_of(outcome) == 0, msg="dry-run succeeds")
  assert_true(
    status.length() > 0 &&
    str_contains(status[0], "timeout_ms=300000") &&
    str_contains(status[0], "connect_timeout_ms=15000") &&
    str_contains(status[0], "profile=unknown[unverified]"),
    msg="default startup line reflects the 300s timeout",
  )
  let mut unexpected_warning = false
  for line in err {
    if str_contains(line, "response timeout") {
      unexpected_warning = true
    }
  }
  assert_true(
    !unexpected_warning,
    msg="default timeout emits no timeout warning",
  )
}
