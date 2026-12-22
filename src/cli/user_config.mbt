// User-level trusted configuration (product-spec §6.2 defaults, architecture
// §9.1 trust boundary).
//
// The repository `.moonwiki.toml` is UNTRUSTED: it is cloned, committed and
// reviewed, so provider / base URL / proxy / credential keys are deliberately
// rejected there. But a real command line needs a *persistent* trusted source
// for those values, otherwise `mw generate <url>` (the documented quick start)
// can never work without repeating `--model --base-url --token-env` on every
// run, and `--token-env` has no "inferred by platform" default at all.
//
// This module owns the other half of the trust boundary: a config file under
// the user's home directory, outside any repository. It stores ONLY
// non-secret settings plus the NAME of the environment variable holding the
// token. The token value is never read here and never written to the file,
// argv, a URL, a log line or a report; the api assembly boundary still reads
// it from the named variable (see api/session/assembly_trusted.mbt).
//
// I/O goes through the injected FileSystem trait so L0 tests stay offline.

///|
/// User-level config file, relative to the user's home directory.
pub const USER_CONFIG_RELATIVE : String = ".moonwiki/config.toml"

///|
/// Keys accepted in the user-level trusted config. `model.token_env` is an
/// environment variable NAME, never a credential value.
let user_config_keys : Array[String] = [
  "model.provider", "model.model", "model.base_url", "model.token_env", "model.max_output_tokens",
  "model.response_timeout_ms",
]

///|
/// The user's home directory, normalised to forward slashes. `USERPROFILE` is
/// the Windows spelling; `HOME` covers POSIX. `None` when neither is set.
pub fn user_home() -> String? {
  let raw = match @env.get_env_var("USERPROFILE") {
    Some(v) => v
    None =>
      match @env.get_env_var("HOME") {
        Some(v) => v
        None => ""
      }
  }
  if raw.length() == 0 {
    return None
  }
  let unified = raw.replace_all(old="\\", new="/")
  if unified.has_suffix("/") {
    Some(unified[0:unified.length() - 1].to_owned())
  } else {
    Some(unified)
  }
}

///|
/// Absolute path of the user-level trusted config, or `None` when no home
/// directory can be determined.
pub fn user_config_path() -> String? {
  match user_home() {
    Some(home) => Some(home + "/" + USER_CONFIG_RELATIVE)
    None => None
  }
}

///|
/// Directory holding the user-level trusted config.
fn user_config_dir() -> String? {
  match user_home() {
    Some(home) => Some(home + "/.moonwiki")
    None => None
  }
}

///|
/// Resolved user-level trusted settings.
pub struct UserConfig {
  present : Bool
  path : String
  provider : String?
  model : String?
  base_url : String?
  token_env : String?
  max_output_tokens : String?
  response_timeout_ms : String?
  warnings : Array[String]
}

///|
pub fn empty_user_config() -> UserConfig {
  UserConfig::{
    present: false,
    path: "",
    provider: None,
    model: None,
    base_url: None,
    token_env: None,
    max_output_tokens: None,
    response_timeout_ms: None,
    warnings: [],
  }
}

///|
/// Concrete-FakeFileSystem seam for blackbox tests (an executable package does
/// not export its trait impls to blackbox test targets).
pub fn load_user_config_fake(fs : FakeFileSystem) -> UserConfig {
  load_user_config(fs)
}

///|
/// Read one `model.*` key from the user config text.
fn user_get(text : String, name : String) -> String? {
  match toml_get(text, "model", name) {
    Some(raw) => {
      let v = config_display_value(raw)
      if v.length() > 0 {
        Some(v)
      } else {
        None
      }
    }
    None => None
  }
}

///|
/// Load the user-level trusted config through the injected file system.
/// A missing file is a normal "no user config" state; an unreadable file is
/// reported as a warning rather than aborting the run.
pub fn[FS : FileSystem] load_user_config(fs : FS) -> UserConfig {
  let path = match user_config_path() {
    Some(p) => p
    None => return empty_user_config()
  }
  let text = match fs.read_file(path) {
    Ok(t) => t
    Err(NotFound) => return empty_user_config()
    Err(_) =>
      return {
        ..empty_user_config(),
        warnings: ["user config could not be read: " + path],
      }
  }
  UserConfig::{
    present: true,
    path,
    provider: user_get(text, "provider"),
    model: user_get(text, "model"),
    base_url: user_get(text, "base_url"),
    token_env: user_get(text, "token_env"),
    max_output_tokens: user_get(text, "max_output_tokens"),
    response_timeout_ms: user_get(text, "response_timeout_ms"),
    warnings: [],
  }
}

///|
/// Candidate token variable names for the platform-inferred default
/// (product-spec §6.2: `--token-env` defaults to "inferred by platform").
/// Only the NAME is inferred; the value is never read here.
pub fn infer_token_env() -> String {
  let candidates : Array[String] = [
    "DEEPSEEK_API_KEY", "OPENAI_API_KEY", "MOONWIKI_API_KEY", "ANTHROPIC_API_KEY",
    "GEMINI_API_KEY", "AZURE_OPENAI_API_KEY",
  ]
  for name in candidates {
    match @env.get_env_var(name) {
      Some(v) => if v.length() > 0 { return name }
      None => ()
    }
  }
  ""
}

///|
/// Resolve the token env NAME with precedence:
/// explicit CLI flag > user-level trusted config > platform inference.
/// The returned Bool says whether the name came from the CLI: only then may it
/// be reused as a remote-git credential (legacy single-credential behaviour).
fn resolved_token_env(
  explicit : String,
  explicit_flag : Bool,
  cfg : UserConfig,
) -> (String, Bool) {
  if explicit.length() > 0 {
    return (explicit, explicit_flag)
  }
  match cfg.token_env {
    Some(v) => if v.length() > 0 { return (v, false) }
    None => ()
  }
  (infer_token_env(), false)
}

///|
/// Fill generate flags from the user-level trusted config. Every CLI-explicit
/// value wins (CLI > user config > built-in defaults).
pub fn apply_user_config_to_generate_flags(
  f : GenerateFlags,
  cfg : UserConfig,
) -> GenerateFlags {
  let mut out = f
  if out.provider.length() == 0 {
    match cfg.provider {
      Some(v) => if v.length() > 0 { out = { ..out, provider: v, } }
      None => ()
    }
  }
  if out.model.length() == 0 {
    match cfg.model {
      Some(v) => if v.length() > 0 { out = { ..out, model: v, } }
      None => ()
    }
  }
  if out.base_url.length() == 0 {
    match cfg.base_url {
      Some(v) => if v.length() > 0 { out = { ..out, base_url: v, } }
      None => ()
    }
  }
  let (token_env, token_env_explicit) = resolved_token_env(
    out.token_env,
    out.token_env_explicit,
    cfg,
  )
  let cfg_model_max_output_tokens = match cfg.max_output_tokens {
    Some(v) =>
      if v.length() > 0 {
        Some(v)
      } else {
        out.cfg_model_max_output_tokens
      }
    None => out.cfg_model_max_output_tokens
  }
  let cfg_model_response_timeout_ms = match cfg.response_timeout_ms {
    Some(v) =>
      if v.length() > 0 {
        Some(v)
      } else {
        out.cfg_model_response_timeout_ms
      }
    None => out.cfg_model_response_timeout_ms
  }
  {
    ..out,
    token_env,
    token_env_explicit,
    cfg_model_max_output_tokens,
    cfg_model_response_timeout_ms,
  }
}

///|
/// Fill update flags from the user-level trusted config (same precedence).
pub fn apply_user_config_to_update_flags(
  f : UpdateFlags,
  cfg : UserConfig,
) -> UpdateFlags {
  let mut out = f
  if out.provider.length() == 0 {
    match cfg.provider {
      Some(v) => if v.length() > 0 { out = { ..out, provider: v, } }
      None => ()
    }
  }
  if out.model.length() == 0 {
    match cfg.model {
      Some(v) => if v.length() > 0 { out = { ..out, model: v, } }
      None => ()
    }
  }
  if out.base_url.length() == 0 {
    match cfg.base_url {
      Some(v) => if v.length() > 0 { out = { ..out, base_url: v, } }
      None => ()
    }
  }
  let (token_env, token_env_explicit) = resolved_token_env(
    out.token_env,
    out.token_env_explicit,
    cfg,
  )
  let cfg_model_max_output_tokens = match cfg.max_output_tokens {
    Some(v) =>
      if v.length() > 0 {
        Some(v)
      } else {
        out.cfg_model_max_output_tokens
      }
    None => out.cfg_model_max_output_tokens
  }
  let cfg_model_response_timeout_ms = match cfg.response_timeout_ms {
    Some(v) =>
      if v.length() > 0 {
        Some(v)
      } else {
        out.cfg_model_response_timeout_ms
      }
    None => out.cfg_model_response_timeout_ms
  }
  {
    ..out,
    token_env,
    token_env_explicit,
    cfg_model_max_output_tokens,
    cfg_model_response_timeout_ms,
  }
}

///|
/// Read the user-level config text (empty when absent).
fn[FS : FileSystem] read_user_config_text(fs : FS) -> Result[String, FsError] {
  let path = match user_config_path() {
    Some(p) => p
    None => return Err(InvalidPath)
  }
  match fs.read_file(path) {
    Ok(t) => Ok(t)
    Err(NotFound) => Ok("")
    Err(e) => Err(e)
  }
}

///|
/// Persist one `model.*` key in the user-level trusted config.
pub fn[FS : FileSystem] write_user_config_value(
  fs : FS,
  name : String,
  value : String,
) -> Result[Unit, FsError] {
  let path = match user_config_path() {
    Some(p) => p
    None => return Err(InvalidPath)
  }
  let dir = match user_config_dir() {
    Some(d) => d
    None => return Err(InvalidPath)
  }
  match fs.mkdir_p(dir) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let text = match read_user_config_text(fs) {
    Ok(t) => t
    Err(e) => return Err(e)
  }
  fs.write_file(path, toml_set(text, "model", name, format_scalar(value)))
}

///|
/// True when `key` is a permitted user-level trusted key.
pub fn user_config_key_known(key : String) -> Bool {
  for known in user_config_keys {
    if known == key {
      return true
    }
  }
  false
}

///|
/// `mw config --user ...`: read/write the user-level trusted config.
pub fn[FS : FileSystem] run_config_user(
  f : ConfigFlags,
  fs : FS,
  io : Stdio,
) -> CliOutcome {
  let cfg = load_user_config(fs)
  for warning in cfg.warnings {
    io.err("warning: config: " + warning)
  }
  if f.action == "list" {
    let values : Array[(String, String?)] = [
      ("model.provider", cfg.provider),
      ("model.model", cfg.model),
      ("model.base_url", cfg.base_url),
      ("model.token_env", cfg.token_env),
      ("model.max_output_tokens", cfg.max_output_tokens),
      ("model.response_timeout_ms", cfg.response_timeout_ms),
    ]
    if f.json {
      let pairs : Array[(String, String)] = [
        ("kind", json_string("config")),
        ("action", json_string("list")),
        ("scope", json_string("user")),
      ]
      for (key, value) in values {
        match value {
          Some(v) => pairs.push((key, json_string(v)))
          None => pairs.push((key, json_string("")))
        }
      }
      io.out(json_object(pairs))
    } else {
      for (key, value) in values {
        match value {
          Some(v) => io.out(key + " = " + v)
          None => io.out(key + " = ")
        }
      }
    }
    return Ok
  }
  if f.action == "get" {
    let k = match f.key {
      Some(s) => s
      None => {
        let c = ArgError("config get requires a key")
        report_outcome(c, io)
        return c
      }
    }
    if !user_config_key_known(k) {
      let c = ArgError(
        "unknown user config key: " +
        k +
        " (settable keys: " +
        join_comma(user_config_keys) +
        ")",
      )
      report_outcome(c, io)
      return c
    }
    let name = match split_key(k) {
      Some(pair) => pair.1
      None => k
    }
    let text = match read_user_config_text(fs) {
      Ok(t) => t
      Err(e) => return fs_fail(e, io)
    }
    let v = match user_get(text, name) {
      Some(x) => x
      None => ""
    }
    if f.json {
      io.out(
        json_object([
          ("kind", json_string("config")),
          ("action", json_string("get")),
          ("key", json_string(k)),
          ("value", json_string(v)),
        ]),
      )
    } else {
      io.out(v)
    }
    return Ok
  }
  // set
  let k = match f.key {
    Some(s) => s
    None => {
      let c = ArgError("config set requires a key")
      report_outcome(c, io)
      return c
    }
  }
  let v = match f.value {
    Some(s) => s
    None => {
      let c = ArgError("config set requires a value")
      report_outcome(c, io)
      return c
    }
  }
  if !user_config_key_known(k) {
    let c = ArgError(
      "refusing to write " +
      k +
      " into user config (only " +
      join_comma(user_config_keys) +
      " are trusted user-level keys; a credential value is never stored)",
    )
    report_outcome(c, io)
    return c
  }
  if v.length() == 0 {
    let c = ArgError("config value must not be empty")
    report_outcome(c, io)
    return c
  }
  // A token value must never be persisted: only the NAME of the variable.
  if k == "model.token_env" && (v.has_prefix("sk-") || v.contains(" ")) {
    let c = ArgError(
      "model.token_env takes an environment variable NAME, never a token value",
    )
    report_outcome(c, io)
    return c
  }
  if k == "model.max_output_tokens" {
    match parse_int32(v) {
      Ok(tokens) =>
        if tokens < 256 || tokens > 16_384 {
          let c = ArgError(
            "model.max_output_tokens must be an integer in [256, 16384]",
          )
          report_outcome(c, io)
          return c
        }
      Err(_) => {
        let c = ArgError(
          "model.max_output_tokens must be an integer in [256, 16384]",
        )
        report_outcome(c, io)
        return c
      }
    }
  }
  if k == "model.response_timeout_ms" {
    match parse_int32(v) {
      Ok(ms) =>
        if ms < 1 || ms > 600_000 {
          let c = ArgError(
            "model.response_timeout_ms must be an integer in [1, 600000]",
          )
          report_outcome(c, io)
          return c
        }
      Err(_) => {
        let c = ArgError(
          "model.response_timeout_ms must be an integer in [1, 600000]",
        )
        report_outcome(c, io)
        return c
      }
    }
  }
  let name = match split_key(k) {
    Some(pair) => pair.1
    None => k
  }
  match write_user_config_value(fs, name, v) {
    Err(e) => return fs_fail(e, io)
    Ok(_) => ()
  }
  if f.json {
    io.out(
      json_object([
        ("kind", json_string("config")),
        ("action", json_string("set")),
        ("scope", json_string("user")),
        ("key", json_string(k)),
        ("value", json_string(v)),
      ]),
    )
  }
  Ok
}
