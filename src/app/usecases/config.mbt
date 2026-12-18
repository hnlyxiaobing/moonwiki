// `validate_config` use case: trust-domain validation of configuration
// (architecture redlines §"信任域与安全").
//
// The repository's `.moonwiki.toml` must never carry connection / credential /
// pricing fields (`base_url`, `api_key_env`, `proxy`, `pricing`) — those may
// only originate from a user-level trusted config or explicit CLI arguments.
// The use-case layer does not parse TOML or read files: the caller injects a
// parsed key view. Zero model, zero network, zero clock.

///|
/// Top-level config keys forbidden in the repository `.moonwiki.toml`.
let forbidden_repo_keys : Array[String] = [
  "base_url", "api_key_env", "proxy", "pricing",
]

///|
/// Validate the trust-domain rules for the supplied config views. Returns a
/// report listing every forbidden key found in the repository config.
pub fn[G, M, E, P : @spi.ProgressSink, C : @spi.CancellationToken] validate_config(
  services : Services[G, M, E, P],
  options : ConfigOptions,
  cancel : C,
) -> Result[ConfigReport, UseCaseError] {
  if options.run_id.length() == 0 {
    return Err(InvalidInput("run_id must not be empty"))
  }
  match check_cancel(cancel) {
    Err(e) => return Err(e)
    _ => ()
  }
  emit_progress(
    services.progress,
    run_event("config.start", options.run_id, 0, "trust"),
  )
  let violations : Array[ConfigViolation] = []
  for key in options.repo_config.present_keys {
    if id_in(forbidden_repo_keys, key) {
      violations.push(ConfigViolation::{
        key,
        reason: "forbidden key in repository .moonwiki.toml (trust-domain): " +
        key,
      })
    }
  }
  // The user-level config is allowed to carry these keys (that is the trusted
  // origin); it is accepted for completeness but does not produce violations.
  let repo_ok = violations.length() == 0
  Ok(ConfigReport::{
    run_id: options.run_id,
    is_ok: repo_ok,
    violations,
    repo_ok,
  })
}

// ===========================================================================
// task-7: repository-config trust-domain scan + safe-value domain checks
//
// The repository \`.moonwiki.toml\` is untrusted input (architecture §9.1): the
// cli parses it, this module classifies every key, and only the whitelisted
// safe preferences are honoured. Forbidden keys (provider / credential /
// network / pricing) are never read into trusted settings -- the cli reports
// them as warnings and drops them. The classification is pure and unit-tested.
// ===========================================================================

///|
/// The fixed safe-key whitelist honoured from a repository config. The spelling
/// is the full dotted TOML key.
let safe_config_keys : Array[String] = [
  "project.language", "project.output", "project.max_pages", "monorepo.scope", "monorepo.allow_partial",
  "monorepo.max_deep_packages", "quality.require_citations", "quality.require_mermaid_check",
  "quality.coverage_warn_below", "quality.min_source_citation_ratio", "filters.exclude_tests",
  "filters.exclude_fixtures", "filters.exclude_archives", "planner.thin_max_files",
  "planner.thin_max_bytes",
]

///|
/// Parse a citation ratio in `[0, 1]` into integer basis points (0..10000).
///
/// Accepts decimal strings such as `0.6`, `1`, `1.0` or `.5`; rejects empty
/// strings, signs, non-digits, a second dot and values above 1. Fractional
/// digits beyond the fourth are truncated deterministically. Pure: no float.
pub fn parse_citation_ratio_bps(text : String) -> Int32? {
  let s = text.trim()
  if s.length() == 0 {
    return None
  }
  let mut whole : Int64 = 0L
  let mut frac : Int64 = 0L
  let mut frac_digits = 0
  let mut seen_dot = false
  let mut any_digit = false
  for c in s {
    if c == '.' {
      if seen_dot {
        return None
      }
      seen_dot = true
    } else if c >= '0' && c <= '9' {
      any_digit = true
      let d = (c.to_int() - '0'.to_int()).to_int64()
      if seen_dot {
        if frac_digits < 4 {
          frac = frac * 10L + d
          frac_digits = frac_digits + 1
        }
      } else {
        whole = whole * 10L + d
        if whole > 1L {
          return None
        }
      }
    } else {
      return None
    }
  }
  if !any_digit {
    return None
  }
  while frac_digits < 4 {
    frac = frac * 10L
    frac_digits = frac_digits + 1
  }
  let bps = whole * 10_000L + frac
  if bps < 0L || bps > 10_000L {
    None
  } else {
    Some(bps.to_int())
  }
}

///|
/// Keys honoured only when they narrow the built-in safety envelope.
let narrowing_config_keys : Array[String] = [
  "repository.include", "repository.exclude", "repository.max_files", "repository.max_size_mib",
]

///|
/// Key names that are always forbidden in a repository config, in any section.
let forbidden_config_key_names : Array[String] = [
  "base_url", "api_key_env", "api_key", "token_env", "proxy", "no_proxy", "ca_bundle",
  "auth", "pricing", "model", "models", "provider", "endpoint", "headers", "timeout_ms",
  "insecure", "verify_tls",
]

///|
/// Sections that are always forbidden in a repository config (entire section
/// ignored: connection / credential / price data may only originate from the
/// user-level trusted configuration or explicit CLI flags).
let forbidden_config_sections : Array[String] = [
  "model", "network", "pricing", "providers",
]

///|
fn config_key_in(list : Array[String], key : String) -> Bool {
  for item in list {
    if item == key {
      return true
    }
  }
  false
}

///|
/// The last dot-separated segment of a key (\`a.b.c\` -> \`c\`).
fn config_last_segment(key : String) -> String {
  let mut out = ""
  let mut current = ""
  for c in key {
    if c == '.' {
      out = current
      current = ""
    } else {
      current = current + c.to_string()
    }
  }
  if current.length() > 0 {
    out = current
  }
  out
}

///|
/// The first dot-separated segment of a key (\`a.b.c\` -> \`a\`).
fn config_first_segment(key : String) -> String {
  let mut out = ""
  for c in key {
    if c == '.' {
      break
    }
    out = out + c.to_string()
  }
  out
}

///|
/// Classify one repository-config key under the trust-domain rules.
pub fn classify_config_key(key : String) -> ConfigKeyFinding {
  let section = config_first_segment(key)
  if config_key_in(forbidden_config_sections, section) {
    return ConfigKeyFinding::{
      key,
      kind: "forbidden",
      reason: "section [" +
      section +
      "] is not allowed in the repository .moonwiki.toml (trust domain: provider/network/pricing)",
    }
  }
  let name = config_last_segment(key)
  if config_key_in(forbidden_config_key_names, name) {
    return ConfigKeyFinding::{
      key,
      kind: "forbidden",
      reason: "key " +
      name +
      " is not allowed in the repository .moonwiki.toml (trust domain: connection/credential/pricing)",
    }
  }
  if config_key_in(safe_config_keys, key) {
    return ConfigKeyFinding::{
      key,
      kind: "safe",
      reason: "safe project preference",
    }
  }
  if config_key_in(narrowing_config_keys, key) {
    return ConfigKeyFinding::{
      key,
      kind: "narrow",
      reason: "honoured only when it narrows the built-in safety envelope",
    }
  }
  ConfigKeyFinding::{
    key,
    kind: "unknown",
    reason: "unknown/unsupported key ignored",
  }
}

///|
/// Scan the parsed keys of a repository config. The result is deterministic in
/// the input order; \`ignored\` covers both forbidden and unknown keys so the cli
/// can report every dropped line.
pub fn scan_repo_config_keys(keys : Array[String]) -> ConfigScan {
  let findings : Array[ConfigKeyFinding] = []
  let applied : Array[String] = []
  let ignored : Array[String] = []
  let warnings : Array[String] = []
  let seen : Array[String] = []
  for key in keys {
    if config_key_in(seen, key) {
      warnings.push("duplicate config key ignored: " + key)
      continue
    }
    seen.push(key)
    let finding = classify_config_key(key)
    findings.push(finding)
    if finding.kind == "safe" || finding.kind == "narrow" {
      applied.push(key)
    } else {
      ignored.push(key)
      warnings.push("ignored " + finding.kind + " config key: " + key)
    }
  }
  ConfigScan::{ findings, applied, ignored, warnings, }
}

///|
fn config_digit(c : Char) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn config_digits_only(value : String) -> Bool {
  if value.length() == 0 {
    return false
  }
  for c in value {
    if !config_digit(c) {
      return false
    }
  }
  true
}

///|
fn config_has_backslash(path : String) -> Bool {
  for c in path {
    if c.to_int() == 92 {
      return true
    }
  }
  false
}

///|
fn config_has_dotdot(path : String) -> Bool {
  for part in path.split("/") {
    if part.trim().to_owned() == ".." {
      return true
    }
  }
  false
}

///|
/// True when \`path\` is a portable workspace-relative output path: non-empty,
/// forward slashes only, no absolute/drive prefix and no \`..\` segment.
fn config_portable_relative_path(path : String) -> Bool {
  if path.length() == 0 {
    return false
  }
  if path.at(0) == '/' || config_has_backslash(path) {
    return false
  }
  if path.length() >= 2 && path.at(1) == ':' {
    return false
  }
  !config_has_dotdot(path)
}

///|
fn config_safe_array_entry(entry : String) -> Bool {
  if entry.length() == 0 {
    return false
  }
  if entry.at(0) == '/' || config_has_backslash(entry) {
    return false
  }
  !config_has_dotdot(entry)
}

///|
/// Validate the value domain of one whitelisted repository-config key.
///
/// The cli parser hands over the raw TOML scalar/array as a string (array items
/// comma-joined); only values that pass this domain check reach the trusted
/// settings. Every rejection is a \`Result\` (never a panic), and the message is
/// actionable.
pub fn validate_config_value(
  key : String,
  value : String,
) -> Result[Unit, String] {
  let trimmed = value.trim().to_owned()
  if key == "project.language" {
    if trimmed.length() == 0 || trimmed.length() > 16 {
      return Err("project.language must be a short non-empty language tag")
    }
    return Ok(())
  }
  if key == "project.output" {
    if !config_portable_relative_path(trimmed) {
      return Err(
        "project.output must be a portable workspace-relative path (no absolute path, drive prefix or '..')",
      )
    }
    return Ok(())
  }
  if key == "project.max_pages" {
    if trimmed == "auto" || config_digits_only(trimmed) {
      return Ok(())
    }
    return Err("project.max_pages must be 'auto' or a positive integer")
  }
  if key == "repository.include" || key == "repository.exclude" {
    for item in trimmed.split(",") {
      let entry = item.trim().to_owned()
      if entry.length() == 0 {
        continue
      }
      if !config_safe_array_entry(entry) {
        return Err(
          key +
          " entry must be a repository-relative glob without '..' or an absolute path",
        )
      }
    }
    return Ok(())
  }
  if key == "repository.max_files" ||
    key == "repository.max_size_mib" ||
    key == "monorepo.max_deep_packages" {
    if config_digits_only(trimmed) {
      return Ok(())
    }
    return Err(key + " must be a positive integer")
  }
  if key == "monorepo.scope" {
    if trimmed.length() == 0 {
      return Err("monorepo.scope must not be empty")
    }
    if trimmed == "auto" ||
      trimmed == "all" ||
      trimmed == "changed" ||
      trimmed.has_prefix("packages:") ||
      trimmed.has_prefix("exclude:") {
      return Ok(())
    }
    return Err(
      "monorepo.scope must be auto | all | changed | packages:<list> | exclude:<list>",
    )
  }
  if key == "monorepo.allow_partial" ||
    key == "quality.require_citations" ||
    key == "quality.require_mermaid_check" ||
    key == "filters.exclude_tests" ||
    key == "filters.exclude_fixtures" ||
    key == "filters.exclude_archives" {
    if trimmed == "true" || trimmed == "false" {
      return Ok(())
    }
    return Err(key + " must be true or false")
  }
  if key == "quality.coverage_warn_below" {
    let mut dots = 0
    let mut digits = 0
    for c in trimmed {
      if c == '.' {
        dots = dots + 1
      } else if config_digit(c) {
        digits = digits + 1
      } else {
        return Err("quality.coverage_warn_below must be a ratio in [0, 1]")
      }
    }
    if dots > 1 || digits == 0 {
      return Err("quality.coverage_warn_below must be a ratio in [0, 1]")
    }
    return Ok(())
  }
  if key == "quality.min_source_citation_ratio" {
    match parse_citation_ratio_bps(trimmed) {
      Some(_) => return Ok(())
      None =>
        return Err(
          "quality.min_source_citation_ratio must be a ratio in [0, 1]",
        )
    }
  }
  if key == "planner.thin_max_files" {
    if config_digits_only(trimmed) {
      match config_parse_int64(trimmed) {
        Some(v) => if v >= 0L && v <= 8L { return Ok(()) }
        None => ()
      }
    }
    return Err("planner.thin_max_files must be an integer in [0, 8]")
  }
  if key == "planner.thin_max_bytes" {
    if config_digits_only(trimmed) {
      match config_parse_int64(trimmed) {
        Some(v) => if v >= 4096L && v <= 65_536L { return Ok(()) }
        None => ()
      }
    }
    return Err("planner.thin_max_bytes must be an integer in [4096, 65536]")
  }
  Err("unknown config key: " + key)
}

///|
/// Parse a non-empty decimal digit string into an Int64 (None on overflow or
/// any non-digit character). Deterministic, pure.
fn config_parse_int64(text : String) -> Int64? {
  if text.length() == 0 {
    return None
  }
  let mut acc : Int64 = 0L
  for c in text {
    if c < '0' || c > '9' {
      return None
    }
    let digit = (c.to_int() - '0'.to_int()).to_int64()
    if acc > (9_223_372_036_854_775_807L - digit) / 10L {
      return None
    }
    acc = acc * 10L + digit
  }
  Some(acc)
}

///|
/// Clamp the repository-supplied inventory limits to the built-in safety
/// envelope (architecture §9.1: a repository may narrow limits, never widen
/// them). Returns the effective limits plus one warning per clamped value.
pub fn narrow_inventory_limits(
  requested_files : Int32,
  requested_bytes : Int64,
  default_files : Int32,
  default_bytes : Int64,
) -> (Int32, Int64, Array[String]) {
  let warnings : Array[String] = []
  let files = if requested_files <= 0 {
    default_files
  } else if requested_files > default_files {
    warnings.push(
      "repository.max_files may only narrow the limit; using the built-in default",
    )
    default_files
  } else {
    requested_files
  }
  let bytes = if requested_bytes <= 0L {
    default_bytes
  } else if requested_bytes > default_bytes {
    warnings.push(
      "repository.max_size_mib may only narrow the limit; using the built-in default",
    )
    default_bytes
  } else {
    requested_bytes
  }
  (files, bytes, warnings)
}
