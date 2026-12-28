///|
fn cli_url_host_lower(url : String) -> String {
  let lowered = url.to_lower()
  let rest = if lowered.has_prefix("https://") {
    url[8:].to_owned()
  } else if lowered.has_prefix("http://") {
    url[7:].to_owned()
  } else {
    url
  }
  let mut end = 0
  while end < rest.length() {
    let c = rest.at(end)
    if c == '/' || c == '?' || c == '#' {
      break
    }
    end = end + 1
  }
  let mut authority = rest[:end].to_owned()
  match authority.find("@") {
    Some(pos) => authority = authority[pos + 1:].to_owned()
    None => ()
  }
  let host = if authority.has_prefix("[") {
    match authority.find("]") {
      Some(close) => authority[1:close].to_owned()
      None => authority
    }
  } else {
    match authority.find(":") {
      Some(colon) => authority[:colon].to_owned()
      None => authority
    }
  }
  host.to_lower()
}

///|
fn warn_plaintext_model_http(
  base_url : String,
  token_env : String,
  io : Stdio,
) -> Unit {
  let lower = base_url.to_lower()
  if !lower.has_prefix("http://") {
    return
  }
  let host = cli_url_host_lower(base_url)
  let loopback = host == "localhost" ||
    host == "127.0.0.1" ||
    host == "::1" ||
    host.has_prefix("127.")
  if loopback {
    return
  }
  let mut has_credential = false
  if token_env.length() > 0 {
    match @env.get_env_var(token_env) {
      Some(value) => if value.length() > 0 { has_credential = true }
      None => ()
    }
  }
  if has_credential {
    io.err(
      "warning: plaintext HTTP to a non-loopback model host with a bearer token; pass --allow-insecure-http intentionally and prefer https://",
    )
  }
}

///|
fn env_first_nonempty(names : Array[String]) -> String {
  for name in names {
    match @env.get_env_var(name) {
      Some(value) => {
        let trimmed = value.trim().to_owned()
        if trimmed.length() > 0 {
          return trimmed
        }
      }
      None => ()
    }
  }
  ""
}

///|
fn env_proxy_for_url(url : String) -> String {
  let lower = url.to_lower()
  if lower.has_prefix("https://") {
    env_first_nonempty(["https_proxy", "HTTPS_PROXY", "all_proxy", "ALL_PROXY"])
  } else {
    env_first_nonempty(["http_proxy", "HTTP_PROXY", "all_proxy", "ALL_PROXY"])
  }
}

///|
fn env_no_proxy_hosts() -> String {
  env_first_nonempty(["no_proxy", "NO_PROXY"])
}

///|
fn model_settings_of_flags(
  provider_flag : String,
  model : String,
  token_env : String,
  base_url_flag : String,
  proxy : String,
  no_proxy : Bool,
  allow_insecure_http : Bool,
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
  if model.length() == 0 {
    return Err(
      ArgError("--model is required for a real run (no built-in default model)"),
    )
  }
  let base_url = if base_url_flag.length() > 0 {
    base_url_flag
  } else if provider == "ollama" {
    "http://127.0.0.1:11434"
  } else {
    return Err(ArgError("--base-url is required for provider " + provider))
  }
  let mut network = @session.NetworkSettings::make(base_url)
  let effective_proxy = if no_proxy {
    ""
  } else if proxy.length() > 0 {
    proxy
  } else {
    env_proxy_for_url(base_url)
  }
  if effective_proxy.length() > 0 {
    network = network.with_proxy(effective_proxy)
  }
  if !no_proxy {
    let no_proxy_hosts = env_no_proxy_hosts()
    if no_proxy_hosts.length() > 0 {
      network = network.with_no_proxy(no_proxy_hosts)
    }
  }
  if allow_insecure_http {
    network = network.with_allow_insecure_http()
  }
  if ca_bundle.length() > 0 {
    network = network.with_ca_bundle(ca_bundle)
  }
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
pub fn model_of_generate_flags(
  f : GenerateFlags,
) -> Result[@session.ModelDispatcher, CliOutcome] {
  model_of_generate_flags_with_tracker(f, None)
}

///|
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
      f.allow_insecure_http,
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
fn remote_settings_of_flags(f : GenerateFlags) -> @session.RemoteSettings {
  let mut remote = @session.RemoteSettings::none()
  let source_url = match f.source {
    Some(value) => value
    None => ""
  }
  let effective_proxy = if f.no_proxy {
    ""
  } else if f.proxy.length() > 0 {
    f.proxy
  } else {
    env_proxy_for_url(source_url)
  }
  if effective_proxy.length() > 0 {
    remote = remote.with_proxy(effective_proxy)
  }
  if !f.no_proxy {
    let no_proxy_hosts = env_no_proxy_hosts()
    if no_proxy_hosts.length() > 0 {
      remote = remote.with_no_proxy(no_proxy_hosts)
    }
  }
  if f.ca_bundle.length() > 0 {
    remote = remote.with_ca_bundle(f.ca_bundle)
  }
  let source_token_env = if f.source_token_env.length() > 0 {
    f.source_token_env
  } else if f.token_env_explicit {
    f.token_env
  } else {
    ""
  }
  if source_token_env.length() > 0 {
    remote = remote.with_token_env(source_token_env)
  }
  if f.source_username.length() > 0 {
    remote = remote.with_username(f.source_username)
  }
  remote
}

///|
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

///|
fn warn_pricing(io : Stdio, message : String) -> Unit {
  io.err("warning: pricing: " + message)
}

///|
pub fn[FS : FileSystem] resolve_generate_trusted_flags(
  f : GenerateFlags,
  fs : FS,
  io : Stdio,
) -> GenerateFlags {
  let user = load_user_config(fs)
  for warning in user.warnings {
    io.err("warning: config: " + warning)
  }
  if f.verbose && user.present {
    io.err("config: using user-level trusted config " + user.path)
  }
  let f = apply_user_config_to_generate_flags(f, user)
  match f.source {
    Some(source) => warn_repo_config_location(fs, source, io)
    None => ()
  }
  let cfg = load_project_config(fs)
  report_project_config_warnings(cfg, io)
  let mut out = apply_repo_config_to_generate_flags(f, cfg)
  warn_plaintext_model_http(out.base_url, out.token_env, io)
  if out.ca_bundle.length() == 0 {
    match env_first_nonempty(["MOONWIKI_CA_BUNDLE"]) {
      value if value.length() > 0 => out = { ..out, ca_bundle: value, }
      _ => ()
    }
  }
  if out.ca_bundle.length() > 0 {
    out = {
      ..out,
      ca_bundle: merge_ca_bundle_with_system(fs, out.ca_bundle, io),
    }
  }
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
  match f.source {
    Some(source) => warn_repo_config_location(fs, source, io)
    None => ()
  }
  let cfg = load_project_config(fs)
  report_project_config_warnings(cfg, io)
  let mut out = apply_repo_config_to_update_flags(f, cfg)
  warn_plaintext_model_http(out.base_url, out.token_env, io)
  if out.ca_bundle.length() == 0 {
    match env_first_nonempty(["MOONWIKI_CA_BUNDLE"]) {
      value if value.length() > 0 => out = { ..out, ca_bundle: value, }
      _ => ()
    }
  }
  if out.ca_bundle.length() > 0 {
    out = {
      ..out,
      ca_bundle: merge_ca_bundle_with_system(fs, out.ca_bundle, io),
    }
  }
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
pub fn run_generate_cli(f : GenerateFlags, io : Stdio) -> Int32 {
  match markdown_output_format_precheck(f.output_format) {
    Some(c) => {
      report_outcome(c, io)
      return exit_code_of(c)
    }
    None => ()
  }
  let clock = RunClock::real()
  let f = resolve_generate_trusted_flags(f, real_file_system(), io)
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
pub fn run_update_cli(f : UpdateFlags, io : Stdio) -> Int32 {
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
  } else if f.generator == "deterministic" {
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
