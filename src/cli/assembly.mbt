// Entry-layer assembly: build the real `Session` from cli flags (task-10).
//
// `cli` may only consume `api:session` + `api:spi`; the concrete model adapter
// types and the trusted network/git configuration live behind the api factories
// (`@session.ModelDispatcher`, `@session.make_git_access`, ...). This module
// turns parsed flags into those trusted settings and opens the Session used by
// the real (non-test) command paths.
//
// Trust boundary (architecture §9.1): the repository `.moonwiki.toml` is
// loaded ONLY for its whitelisted safe preferences (language / output / scope /
// narrowing include-exclude-limits) and is filtered by the app:usecases
// trust-domain classifier: any provider / base URL / proxy / CA / credential /
// pricing key is ignored with a warning and never used. Provider / base URL /
// proxy / CA / token settings therefore come only from explicit CLI flags or
// the user-level trusted config (`~/.moonwiki/config.toml`, cli/user_config.mbt), and the credential itself is read
// from the environment by the api assembly boundary (`--token-env` names the
// variable, never the value). A credential therefore never enters argv, a URL, a
// log line or a report. The user-maintained price table
// (`.moonwiki/pricing.toml`) is a separate trusted file used only for cost
// accounting / `--max-cost`.
//
// A dry run needs no model: it opens the offline Session (recording fakes) and
// keeps the existing no-write behavior, while still using the real git access
// for the snapshot (a remote source may still be cloned, which is expected).

///|
/// Build trusted provider settings from the generate/update flags.
fn model_settings_of_flags(
  provider_flag : String,
  model : String,
  token_env : String,
  base_url_flag : String,
  proxy : String,
  no_proxy : Bool,
  ca_bundle : String,
  timeout_ms_flag : String,
  api_version : String,
  deployment : String,
  cfg_model_max_output_tokens : String,
  cfg_model_response_timeout_ms : String,
) -> Result[@session.ProviderSettings, CliOutcome] {
  let provider = resolve_provider(provider_flag)
  let kind = match @session.ProviderKind::parse(provider) {
    Ok(k) => k
    Err(msg) => return Err(ArgError(msg))
  }
  // Product-spec §10.1: no implicit default model. M2 loads no user-level model
  // config, so a real run must name the model explicitly.
  if model.length() == 0 {
    return Err(
      ArgError("--model is required for a real run (no built-in default model)"),
    )
  }
  let base_url = if base_url_flag.length() > 0 {
    base_url_flag
  } else if provider == "ollama" {
    // Local Ollama's conventional loopback endpoint; not a model or price
    // default and overridable with --base-url.
    "http://127.0.0.1:11434"
  } else {
    return Err(ArgError("--base-url is required for provider " + provider))
  }
  let mut network = @session.NetworkSettings::make(base_url)
  // `--no-proxy` means "this run disables the proxy": ignore the configured
  // proxy value entirely (the platform transport does not read HTTP_PROXY).
  if !no_proxy && proxy.length() > 0 {
    network = network.with_proxy(proxy)
  }
  if ca_bundle.length() > 0 {
    network = network.with_ca_bundle(ca_bundle)
  }
  // Response timeout precedence (ADR-037): explicit `--timeout-ms` > trusted
  // user config `model.response_timeout_ms` > built-in generation default
  // (300 000 ms). Connect/TLS keeps its short 15 000 ms platform default (capped
  // by the response timeout). Invalid values are configuration errors (exit 2).
  let effective_timeout = match
    resolve_response_timeout_ms(timeout_ms_flag, cfg_model_response_timeout_ms) {
    Ok(ms) => ms
    Err(message) => return Err(ArgError(message))
  }
  network = network.with_timeout_ms(effective_timeout)
  let mut settings = @session.ProviderSettings::make(kind, model, network)
  if token_env.length() > 0 {
    settings = settings.with_token_env(token_env)
  }
  if provider == "azure" {
    if api_version.length() == 0 {
      return Err(ArgError("--api-version is required for provider azure"))
    }
    settings = settings.with_azure(api_version, non_empty(deployment))
  }
  if cfg_model_max_output_tokens.length() > 0 {
    match parse_int32(cfg_model_max_output_tokens) {
      Ok(tokens) =>
        if tokens < 256 || tokens > 16_384 {
          return Err(
            ArgError(
              "model.max_output_tokens must be an integer in [256, 16384]",
            ),
          )
        } else {
          settings = settings.with_max_output_tokens(tokens)
        }
      Err(_) =>
        return Err(
          ArgError("model.max_output_tokens must be an integer in [256, 16384]"),
        )
    }
  }
  Ok(settings)
}

///|
/// Resolve the effective response/header/generation timeout (ms) with
/// precedence: explicit `--timeout-ms` > user config
/// `model.response_timeout_ms` > built-in generation default (300 000 ms).
fn resolve_response_timeout_ms(
  timeout_ms_flag : String,
  cfg_model_response_timeout_ms : String,
) -> Result[Int32, String] {
  if timeout_ms_flag.length() > 0 {
    match parse_int32(timeout_ms_flag) {
      Ok(ms) =>
        if ms <= 0 {
          return Err("--timeout-ms must be a positive integer")
        } else if ms > 600_000 {
          return Err(
            "--timeout-ms timeout must be within 1..=600000 ms, got " +
            ms.to_string(),
          )
        } else {
          return Ok(ms)
        }
      Err(e) => return Err("--timeout-ms " + e)
    }
  }
  if cfg_model_response_timeout_ms.length() > 0 {
    match parse_int32(cfg_model_response_timeout_ms) {
      Ok(ms) =>
        if ms < 1 || ms > 600_000 {
          return Err(
            "model.response_timeout_ms must be an integer in [1, 600000]",
          )
        } else {
          return Ok(ms)
        }
      Err(_) =>
        return Err(
          "model.response_timeout_ms must be an integer in [1, 600000]",
        )
    }
  }
  Ok(@session.default_response_timeout_ms())
}

///|
/// Effective response timeout for already-resolved generate flags (shared by
/// startup output and preflight warnings).
pub fn effective_generate_timeout_ms(
  f : GenerateFlags,
) -> Result[Int32, String] {
  resolve_response_timeout_ms(
    match f.timeout_ms {
      Some(v) => v
      None => ""
    },
    match f.cfg_model_response_timeout_ms {
      Some(v) => v
      None => ""
    },
  )
}

///|
/// Effective response timeout for already-resolved update flags.
pub fn effective_update_timeout_ms(f : UpdateFlags) -> Result[Int32, String] {
  resolve_response_timeout_ms(
    match f.timeout_ms {
      Some(v) => v
      None => ""
    },
    match f.cfg_model_response_timeout_ms {
      Some(v) => v
      None => ""
    },
  )
}

///|
/// Stable startup/status suffix showing the effective layered timeouts and the
/// model latency profile (ADR-037).
pub fn model_timeout_status_fields(
  model : String,
  effective_response_timeout_ms : Int32,
) -> String {
  "timeout_ms=" +
  effective_response_timeout_ms.to_string() +
  ", connect_timeout_ms=" +
  @session.effective_connect_timeout_ms(effective_response_timeout_ms).to_string() +
  ", profile=" +
  @session.model_profile_label(model)
}

///|
/// Emit the actionable startup/preflight warning when the effective timeout is
/// shorter than the model profile recommendation (ADR-037).
pub fn emit_model_timeout_preflight_warning(
  model : String,
  effective_response_timeout_ms : Int32,
  io : Stdio,
) -> Unit {
  match
    @session.model_timeout_preflight_warning(
      model, effective_response_timeout_ms,
    ) {
    Some(warning) => io.err("warning: " + warning)
    None => ()
  }
}

///|
/// Build the concrete model provider from the generate flags (model, provider,
/// transport, credential env). Adapter construction performs no network I/O.
pub fn model_of_generate_flags(
  f : GenerateFlags,
) -> Result[@session.ModelDispatcher, CliOutcome] {
  model_of_generate_flags_with_tracker(f, None)
}

///|
/// Build the real model dispatcher with optional `--reasoning-effort` override
/// and an optional non-SPI `reasoning_tokens` tracker fed by the adapter
/// callback (ADR-043). `model_of_generate_flags` delegates with `None` tracker.
fn model_of_generate_flags_with_tracker(
  f : GenerateFlags,
  tracker : @session.ReasoningTracker?,
) -> Result[@session.ModelDispatcher, CliOutcome] {
  let mut settings = match
    model_settings_of_flags(
      f.provider,
      f.model,
      f.token_env,
      f.base_url,
      f.proxy,
      f.no_proxy,
      f.ca_bundle,
      match f.timeout_ms {
        Some(v) => v
        None => ""
      },
      f.api_version,
      f.deployment,
      match f.cfg_model_max_output_tokens {
        Some(v) => v
        None => ""
      },
      match f.cfg_model_response_timeout_ms {
        Some(v) => v
        None => ""
      },
    ) {
    Ok(s) => s
    Err(c) => return Err(c)
  }
  if f.reasoning_effort.length() > 0 {
    match @session.ProviderKind::parse(resolve_provider(f.provider)) {
      Ok(@session.ProviderKind::OpenAiCompatible) => ()
      _ =>
        return Err(
          ArgError(
            "--reasoning-effort is only supported for provider openai-compatible",
          ),
        )
    }
    settings = settings.with_reasoning_effort(f.reasoning_effort)
  }
  let made = match tracker {
    Some(t) =>
      @session.ModelDispatcher::make(settings, on_reasoning_tokens=fn(
        rt : Int32,
      ) {
        t.note_callback(rt)
      })
    None => @session.ModelDispatcher::make(settings)
  }
  match made {
    Ok(m) => Ok(m)
    Err(e) => Err(SessionFailed(e))
  }
}

///|
/// Build the trusted remote-git settings from the flags. `--proxy` /
/// `--ca-bundle` are reused for the source transport; the credential env is
/// `--source-token-env` when given (separate source credential, recommended for
/// private repositories) and falls back to `--token-env` for compatibility.
fn remote_settings_of_flags(f : GenerateFlags) -> @session.RemoteSettings {
  let mut remote = @session.RemoteSettings::none()
  if !f.no_proxy && f.proxy.length() > 0 {
    remote = remote.with_proxy(f.proxy)
  }
  if f.ca_bundle.length() > 0 {
    remote = remote.with_ca_bundle(f.ca_bundle)
  }
  let source_token_env = if f.source_token_env.length() > 0 {
    f.source_token_env
  } else if f.token_env_explicit {
    // Legacy single-credential behaviour applies only to an explicitly named
    // token variable. A platform-inferred model token name must never be sent
    // to the remote git host as a credential.
    f.token_env
  } else {
    ""
  }
  if source_token_env.length() > 0 {
    remote = remote.with_token_env(source_token_env)
  }
  remote
}

///|
/// Attach the default user-level model response cache to a real Session
/// unless `--no-cache` was passed. Cache preparation failures are non-fatal:
/// the run continues without cache and the warning is printed once.
fn[G, M, E] enable_model_cache_for_run(
  session : @session.Session[G, M, E],
  identity : @session.ModelCacheIdentity,
  no_cache : Bool,
  io : Stdio,
) -> @session.Session[G, M, E] {
  if no_cache {
    return session
  }
  match @session.Session::with_model_cache(session, identity, None) {
    Ok(cached) => cached
    Err(e) => {
      io.err("warning: model response cache disabled: " + e.message())
      session
    }
  }
}

///|
/// Attach the default user-level deterministic fact/compile cache to a real
/// Session unless `--no-cache` was passed (ADR-033 Phase 4). Preparation
/// failures are non-fatal: the run continues without the cache and the warning
/// is printed once.
fn[G, M, E] enable_deterministic_cache_for_run(
  session : @session.Session[G, M, E],
  no_cache : Bool,
  io : Stdio,
) -> @session.Session[G, M, E] {
  if no_cache {
    return session
  }
  match @session.Session::with_deterministic_cache(session, None) {
    Ok(cached) => cached
    Err(e) => {
      io.err("warning: deterministic cache disabled: " + e.message())
      session
    }
  }
}

// ===========================================================================
// Trusted project context resolution (task-7)
//
// The entry layer owns the I/O: it reads the repository config and the user
// price table through the injected FileSystem, prints trust warnings, and
// resolves the safe values into the flags (CLI-explicit values always win).
// The pure trust-domain rules live in app:usecases / api:session.
// ===========================================================================

///|
/// Report a pricing-table resolution problem (never a credential value).
fn warn_pricing(io : Stdio, message : String) -> Unit {
  io.err("warning: pricing: " + message)
}

///|
/// Resolve the trusted generate context: repository-config safe values (CLI
/// precedence), inventory narrowing clamp and the user price table price used
/// for cost accounting / --max-cost.
pub fn[FS : FileSystem] resolve_generate_trusted_flags(
  f : GenerateFlags,
  fs : FS,
  io : Stdio,
) -> GenerateFlags {
  // User-level trusted config first (model/provider/base_url/token-env NAME),
  // then the UNTRUSTED repository config for its whitelisted safe preferences.
  // An explicit CLI flag always wins over either source.
  let user = load_user_config(fs)
  for warning in user.warnings {
    io.err("warning: config: " + warning)
  }
  if f.verbose && user.present {
    io.err("config: using user-level trusted config " + user.path)
  }
  let f = apply_user_config_to_generate_flags(f, user)
  let cfg = load_project_config(fs)
  report_project_config_warnings(cfg, io)
  let mut out = apply_repo_config_to_generate_flags(f, cfg)
  let load = load_pricing_table(fs, PRICING_CONFIG_PATH)
  for warning in load.warnings {
    warn_pricing(io, warning)
  }
  match load.table {
    Some(table) =>
      match @session.pricing_price_per_1k(table, out.model) {
        Some(price) => {
          out = { ..out, price_per_1k: Some(price), }
          if out.max_cost != None || out.verbose {
            let model = if out.model.length() == 0 {
              "(none)"
            } else {
              out.model
            }
            io.err(
              "pricing: using " +
              @session.pricing_provenance(table) +
              " model=" +
              model,
            )
          }
        }
        None =>
          if out.max_cost != None {
            let model = if out.model.length() == 0 {
              "(none)"
            } else {
              out.model
            }
            warn_pricing(
              io,
              "no price row for model " + model + " in " + PRICING_CONFIG_PATH,
            )
          }
      }
    None => ()
  }
  let (max_files, max_bytes) = clamp_inventory_flags(
    out.cfg_max_files,
    out.cfg_max_size_bytes,
    io,
  )
  let (max_files, max_bytes) = if out.allow_large_repo {
    (ALLOW_LARGE_REPO_MAX_FILES, ALLOW_LARGE_REPO_MAX_BYTES)
  } else {
    (max_files, max_bytes)
  }
  { ..out, cfg_max_files: max_files, cfg_max_size_bytes: max_bytes, }
}

///|
/// Resolve the trusted update context (same rules as generate; update has no
/// output directory of its own).
pub fn[FS : FileSystem] resolve_update_trusted_flags(
  f : UpdateFlags,
  fs : FS,
  io : Stdio,
) -> UpdateFlags {
  let user = load_user_config(fs)
  for warning in user.warnings {
    io.err("warning: config: " + warning)
  }
  if f.verbose && user.present {
    io.err("config: using user-level trusted config " + user.path)
  }
  let f = apply_user_config_to_update_flags(f, user)
  let cfg = load_project_config(fs)
  report_project_config_warnings(cfg, io)
  let mut out = apply_repo_config_to_update_flags(f, cfg)
  let load = load_pricing_table(fs, PRICING_CONFIG_PATH)
  for warning in load.warnings {
    warn_pricing(io, warning)
  }
  match load.table {
    Some(table) =>
      match @session.pricing_price_per_1k(table, out.model) {
        Some(price) => {
          out = { ..out, price_per_1k: Some(price), }
          if out.max_cost != None || out.verbose {
            let model = if out.model.length() == 0 {
              "(none)"
            } else {
              out.model
            }
            io.err(
              "pricing: using " +
              @session.pricing_provenance(table) +
              " model=" +
              model,
            )
          }
        }
        None =>
          if out.max_cost != None {
            let model = if out.model.length() == 0 {
              "(none)"
            } else {
              out.model
            }
            warn_pricing(
              io,
              "no price row for model " + model + " in " + PRICING_CONFIG_PATH,
            )
          }
      }
    None => ()
  }
  let (max_files, max_bytes) = clamp_inventory_flags(
    out.cfg_max_files,
    out.cfg_max_size_bytes,
    io,
  )
  let (max_files, max_bytes) = if out.allow_large_repo {
    (ALLOW_LARGE_REPO_MAX_FILES, ALLOW_LARGE_REPO_MAX_BYTES)
  } else {
    (max_files, max_bytes)
  }
  { ..out, cfg_max_files: max_files, cfg_max_size_bytes: max_bytes, }
}

///|
/// ADR-010 §B parameter preflight for the real generate/update entrypoints.
///
/// The page output protocol is PageJson only: Markdown exists solely as its
/// rendering product and `--output-format markdown` is retired. This check runs
/// before any trust-config read, output-path resolution, git access, credential
/// lookup, workspace recovery or session/model assembly, so the refusal
/// (exit 2) can neither be pre-empted by a credential/repository error nor
/// trigger a model call, artifact write or publish recovery. The wording stays
/// aligned with `@session.with_output_format`.
fn markdown_output_format_precheck(format : String) -> CliOutcome? {
  if format == "markdown" {
    Some(
      ArgError(
        "Markdown 仅作为 PageJson 的渲染产物存在，已退役为独立输出协议；请使用默认的 --output-format json（或省略该参数）。",
      ),
    )
  } else {
    None
  }
}

///|
/// The real `mw generate` path: assemble the Session and drive the persisting
/// runner. A dry run uses the offline model (no network, no writes) but the
/// real git access for the snapshot.
///
/// Presentation wiring (plan SF-03): `--json` keeps the machine NDJSON channel
/// with an injected clock (every event carries a `ts`); the human path renders
/// milestone lines on the status channel unless `--no-progress` suppresses
/// them. Both clocks are presentation-layer only.
pub fn run_generate_cli(f : GenerateFlags, io : Stdio) -> Int32 {
  // ADR-010 §B parameter preflight: refuse the retired Markdown output protocol
  // before any trust-config read, path resolution, git access, credential
  // lookup, workspace recovery or model/session assembly.
  match markdown_output_format_precheck(f.output_format) {
    Some(c) => {
      report_outcome(c, io)
      return exit_code_of(c)
    }
    None => ()
  }
  let clock = RunClock::real()
  // Trusted project context first (task-7): repo config safe values with CLI
  // precedence + trust warnings, then the user price table for --max-cost.
  let f = resolve_generate_trusted_flags(f, real_file_system(), io)
  // Resolve --out before anything touches the workspace: an absolute (drive)
  // output directory becomes the publish root, with a strictly relative
  // artifact prefix so the portable path rules stay intact.
  let (f, workspace_root) = match
    resolve_output_target_for_source_links(f.out, f.source_links) {
    Ok(target) => ({ ..f, out: target.out, }, target.workspace_root)
    Err(message) => {
      let c = ArgError(message)
      report_outcome(c, io)
      return exit_code_of(c)
    }
  }
  let root = match f.source {
    Some(s) => s
    None => {
      let c = ArgError("generate requires a source argument")
      report_outcome(c, io)
      return exit_code_of(c)
    }
  }
  // ADR-015: `--scope changed` (CLI flag or monorepo.scope=changed from the
  // repository config) is a real incremental scope. Route to the same state-v1
  // incremental update path as `mw update`, after the trusted flags, output
  // resolution and argument prechecks have run. Incompatible layouts fail here
  // (exit 2) before any git access, model session or artifact write.
  if is_generate_scope_changed(f) {
    match scope_changed_generate_precheck(f, Some(workspace_root)) {
      Some(c) => {
        report_outcome(c, io)
        return exit_code_of(c)
      }
      None => ()
    }
    return run_update_cli_resolved(update_flags_of_generate(f), io, clock)
  }
  let source = match
    build_source_spec(root, f.subdir, f.branch, f.tag, f.commit_ref) {
    Ok(s) => s
    Err(c) => {
      report_outcome(c, io)
      return exit_code_of(c)
    }
  }
  let git_access = match
    @session.make_git_access(source, remote_settings_of_flags(f)) {
    Ok(g) => g
    Err(e) => {
      io.err("error: " + e.message())
      return exit_code_of_session_error(e)
    }
  }
  let config = @session.SessionConfig::make(
    resolve_model(f.model),
    resolve_provider(f.provider),
    f.lang,
  ).with_network(non_empty(f.base_url), non_empty(f.token_env))
  if f.dry_run {
    let session = @session.Session::open(
      config,
      git_access,
      @session.make_offline_model(),
      @session.make_offline_embedding(),
    ).with_git_cli_snapshot_metadata(git_access)
    let outcome = if f.json {
      run_generate(f, session, io, make_json_control_clocked(io.out, clock))
    } else if f.no_progress {
      run_generate(f, session, io, make_control())
    } else {
      run_generate_clocked(
        f,
        session,
        io,
        make_human_control(io.status, clock),
        Some(clock),
      )
    }
    close_session(session)
    exit_code_of(outcome)
  } else if f.generator == "deterministic" {
    // ADR-033 Phase 3: deterministic mode is zero-model and relaxes the
    // model/provider prechecks (no model_of_generate_flags call).
    let session = @session.Session::open(
      config,
      git_access,
      @session.make_offline_model(),
      @session.make_offline_embedding(),
    ).with_git_cli_snapshot_metadata(git_access)
    let session = enable_deterministic_cache_for_run(session, f.no_cache, io)
    let outcome = if f.json {
      run_generate_persist_at(
        f,
        session,
        real_file_system(),
        io,
        make_json_control_clocked(io.out, clock),
        workspace_root,
      )
    } else if f.no_progress {
      run_generate_persist_at(
        f,
        session,
        real_file_system(),
        io,
        make_control(),
        workspace_root,
      )
    } else {
      run_generate_persist_at_clocked(
        f,
        session,
        real_file_system(),
        io,
        make_human_control(io.status, clock),
        workspace_root,
        Some(clock),
      )
    }
    close_session(session)
    exit_code_of(outcome)
  } else {
    let reasoning_tracker = @session.make_reasoning_tracker()
    let model = match
      model_of_generate_flags_with_tracker(f, Some(reasoning_tracker)) {
      Ok(m) => m
      Err(c) => {
        report_outcome(c, io)
        return exit_code_of(c)
      }
    }
    let concurrency = match resolve_concurrency_flag(f.concurrency) {
      Ok(value) => value
      Err(message) => {
        let outcome = ArgError(message)
        report_outcome(outcome, io)
        return exit_code_of(outcome)
      }
    }
    let page_worker = if f.generator == "llm" && concurrency > 1 {
      match model.page_worker() {
        Ok(runner) => Some(runner)
        Err(e) => {
          io.err("error: " + e.message())
          return exit_code_of_session_error(e)
        }
      }
    } else {
      None
    }
    let cache_identity = model.cache_identity()
    let session = @session.Session::open(
      config,
      git_access,
      model,
      @session.make_offline_embedding(),
    ).with_git_cli_snapshot_metadata(git_access)
    let session = match page_worker {
      Some(runner) => @session.Session::with_page_worker(session, runner)
      None => session
    }
    let session = @session.Session::with_reasoning_tracker(
      session, reasoning_tracker,
    )
    // Real assembly root: provider-retry backoff uses platform:local's blocking
    // sleep (app/** never reads a clock or blocks).
    let session = @session.inject_real_sleeper(session)
    let session = enable_model_cache_for_run(
      session,
      cache_identity,
      f.no_cache,
      io,
    )
    let session = enable_deterministic_cache_for_run(session, f.no_cache, io)
    let outcome = if f.json {
      run_generate_persist_at(
        f,
        session,
        real_file_system(),
        io,
        make_json_control_clocked(io.out, clock),
        workspace_root,
      )
    } else if f.no_progress {
      run_generate_persist_at(
        f,
        session,
        real_file_system(),
        io,
        make_control(),
        workspace_root,
      )
    } else {
      run_generate_persist_at_clocked(
        f,
        session,
        real_file_system(),
        io,
        make_human_control(io.status, clock),
        workspace_root,
        Some(clock),
      )
    }
    close_session(session)
    exit_code_of(outcome)
  }
}

///|
/// The real `mw update` path: assemble the Session and drive the incremental,
/// state-v1 based update runner (AC-4). The runner reads the persisted
/// workspace state, regenerates only the invalidated pages and publishes the
/// whole artifact group transactionally (state last). A dry run keeps the
/// historical zero-write, zero-model behaviour.
pub fn run_update_cli(f : UpdateFlags, io : Stdio) -> Int32 {
  // ADR-010 §B parameter preflight: refuse the retired Markdown output protocol
  // before any trust-config read, path resolution, git access, credential
  // lookup, workspace recovery or model/session assembly.
  match markdown_output_format_precheck(f.output_format) {
    Some(c) => {
      report_outcome(c, io)
      return exit_code_of(c)
    }
    None => ()
  }
  let clock = RunClock::real()
  let f = resolve_update_trusted_flags(f, real_file_system(), io)
  run_update_cli_resolved(f, io, clock)
}

///|
/// [`run_update_cli`] after trusted flags have been resolved and the Markdown
/// preflight has passed. Shared with the ADR-015 `generate --scope changed`
/// route so both entry points use the identical incremental pipeline.
fn run_update_cli_resolved(
  f : UpdateFlags,
  io : Stdio,
  clock : RunClock,
) -> Int32 {
  let root = match f.source {
    Some(s) => s
    None => {
      let c = ArgError("update requires a source argument")
      report_outcome(c, io)
      return exit_code_of(c)
    }
  }
  let source = match
    build_source_spec(root, f.subdir, f.branch, f.tag, f.commit_ref) {
    Ok(s) => s
    Err(c) => {
      report_outcome(c, io)
      return exit_code_of(c)
    }
  }
  let git_access = match
    @session.make_git_access(
      source,
      remote_settings_of_flags(generate_flags_of_update(f)),
    ) {
    Ok(g) => g
    Err(e) => {
      io.err("error: " + e.message())
      return exit_code_of_session_error(e)
    }
  }
  let config = @session.SessionConfig::make(
    resolve_model(f.model),
    resolve_provider(f.provider),
    f.lang,
  ).with_network(non_empty(f.base_url), non_empty(f.token_env))
  // Recover an interrupted publish before this run touches the workspace
  // (task-14). Snapshot recovery happens before the Session is opened so an
  // unsafe workspace is refused before any provider work; the persist runner
  // repeats the (idempotent) recovery under the workspace lock before it
  // stages the incremental artifact group. A dry run keeps its "no writes"
  // contract.
  if !f.dry_run {
    match recover_workspace_seam(real_file_system(), ".", io) {
      Ok(_) => ()
      Err(c) => return exit_code_of(c)
    }
  }
  if f.dry_run {
    let session = @session.Session::open(
      config,
      git_access,
      @session.make_offline_model(),
      @session.make_offline_embedding(),
    ).with_git_cli_snapshot_metadata(git_access)
    // ADR-015: a `--scope changed` dry run goes through the incremental
    // persistence runner so the trusted-state gate applies identically (still
    // zero writes, zero model calls).
    let outcome = if f.scope == Some("changed") {
      if f.json {
        run_update_persist_at(
          f,
          session,
          real_file_system(),
          io,
          make_json_control_clocked(io.out, clock),
          ".",
        )
      } else if f.no_progress {
        run_update_persist_at(
          f,
          session,
          real_file_system(),
          io,
          make_control(),
          ".",
        )
      } else {
        run_update_persist_at_clocked(
          f,
          session,
          real_file_system(),
          io,
          make_human_control(io.status, clock),
          ".",
          Some(clock),
        )
      }
    } else if f.json {
      run_update(f, session, io, make_json_control_clocked(io.out, clock))
    } else if f.no_progress {
      run_update(f, session, io, make_control())
    } else {
      run_update_clocked(
        f,
        session,
        io,
        make_human_control(io.status, clock),
        Some(clock),
      )
    }
    close_session(session)
    exit_code_of(outcome)
  } else if f.generator == "deterministic" {
    // ADR-033 Phase 3: deterministic update is zero-model and relaxes the
    // model/provider prechecks.
    let session = @session.Session::open(
      config,
      git_access,
      @session.make_offline_model(),
      @session.make_offline_embedding(),
    ).with_git_cli_snapshot_metadata(git_access)
    let session = enable_deterministic_cache_for_run(session, f.no_cache, io)
    let outcome = if f.json {
      run_update_persist_at(
        f,
        session,
        real_file_system(),
        io,
        make_json_control_clocked(io.out, clock),
        ".",
      )
    } else if f.no_progress {
      run_update_persist_at(
        f,
        session,
        real_file_system(),
        io,
        make_control(),
        ".",
      )
    } else {
      run_update_persist_at_clocked(
        f,
        session,
        real_file_system(),
        io,
        make_human_control(io.status, clock),
        ".",
        Some(clock),
      )
    }
    close_session(session)
    exit_code_of(outcome)
  } else {
    let generate_flags = generate_flags_of_update(f)
    let reasoning_tracker = @session.make_reasoning_tracker()
    let model = match
      model_of_generate_flags_with_tracker(
        generate_flags,
        Some(reasoning_tracker),
      ) {
      Ok(m) => m
      Err(c) => {
        report_outcome(c, io)
        return exit_code_of(c)
      }
    }
    let concurrency = match
      resolve_concurrency_flag(generate_flags.concurrency) {
      Ok(value) => value
      Err(message) => {
        let outcome = ArgError(message)
        report_outcome(outcome, io)
        return exit_code_of(outcome)
      }
    }
    let page_worker = if generate_flags.generator == "llm" && concurrency > 1 {
      match model.page_worker() {
        Ok(runner) => Some(runner)
        Err(e) => {
          io.err("error: " + e.message())
          return exit_code_of_session_error(e)
        }
      }
    } else {
      None
    }
    let cache_identity = model.cache_identity()
    let session = @session.Session::open(
      config,
      git_access,
      model,
      @session.make_offline_embedding(),
    ).with_git_cli_snapshot_metadata(git_access)
    let session = match page_worker {
      Some(runner) => @session.Session::with_page_worker(session, runner)
      None => session
    }
    let session = @session.Session::with_reasoning_tracker(
      session, reasoning_tracker,
    )
    let session = @session.inject_real_sleeper(session)
    let session = enable_model_cache_for_run(
      session,
      cache_identity,
      f.no_cache,
      io,
    )
    let session = enable_deterministic_cache_for_run(session, f.no_cache, io)
    // Task-5: real incremental update — read the state v1 baseline, regenerate
    // only the invalidated pages and publish the whole artifact group through
    // the durable transaction (state last).
    let outcome = if f.json {
      run_update_persist_at(
        f,
        session,
        real_file_system(),
        io,
        make_json_control_clocked(io.out, clock),
        ".",
      )
    } else if f.no_progress {
      run_update_persist_at(
        f,
        session,
        real_file_system(),
        io,
        make_control(),
        ".",
      )
    } else {
      run_update_persist_at_clocked(
        f,
        session,
        real_file_system(),
        io,
        make_human_control(io.status, clock),
        ".",
        Some(clock),
      )
    }
    close_session(session)
    exit_code_of(outcome)
  }
}

///|
/// The real `mw index rebuild` path: assemble a model-free Session and write
/// the BM25 index artifacts (`chunks.jsonl` + `manifest.json`).
pub fn run_rebuild_index_cli(f : IndexFlags, io : Stdio) -> Int32 {
  let source = match source_of(f.source, f.subdir) {
    Ok(s) => s
    Err(c) => {
      report_outcome(c, io)
      return exit_code_of(c)
    }
  }
  let git_access = match
    @session.make_git_access(source, @session.RemoteSettings::none()) {
    Ok(g) => g
    Err(e) => {
      io.err("error: " + e.message())
      return exit_code_of_session_error(e)
    }
  }
  let session = @session.Session::open(
    @session.SessionConfig::make("", "openai-compatible", "zh"),
    git_access,
    @session.make_offline_model(),
    @session.make_offline_embedding(),
  ).with_git_cli_snapshot_metadata(git_access)
  let outcome = if f.json {
    run_rebuild_index_persist(
      f,
      session,
      real_file_system(),
      io,
      make_json_control_clocked(io.out, RunClock::real()),
    )
  } else {
    run_rebuild_index_persist(
      f,
      session,
      real_file_system(),
      io,
      make_control(),
    )
  }
  close_session(session)
  exit_code_of(outcome)
}
