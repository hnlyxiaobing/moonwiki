// Repository project-config loading + trust-domain enforcement (task-7,
// product-spec §6.5, architecture §9.1).
//
// The repository .moonwiki.toml is UNTRUSTED input. This module:
//   * parses the TOML subset MoonWiki documents (sections, key = scalar, inline
//     string arrays, comments) without any third-party dependency;
//   * hands the flat list of dotted keys to the app:usecases trust-domain
//     classifier through the api:session wall, so only whitelisted safe
//     preferences are honoured;
//   * drops forbidden keys (model / network / pricing / credential) and unknown
//     keys with a warning, without ever using their values. A forbidden value is
//     never copied into the returned config and never printed;
//   * applies the safe values to the command flags with CLI-precedence
//     (a value the user set explicitly on the command line always wins).
//
// All I/O goes through the injected FileSystem trait so L0 tests stay
// deterministic. No network, no environment read, no clock.

///|
/// Trust-filtered repository config. Numeric limits keep their raw
/// repository-supplied values here; the assembly layer clamps them to the
/// built-in safety envelope (a repository may narrow limits, never widen them).
pub(all) struct RepoConfig {
  present : Bool
  /// False when a whitelisted key carried an invalid value (doctor reports it).
  valid : Bool
  language : String?
  output : String?
  max_pages : String?
  include_globs : Array[String]
  exclude_globs : Array[String]
  max_files : Int32
  max_size_mib : Int32
  scope : String?
  allow_partial : Bool?
  max_deep_packages : Int32?
  require_citations : Bool?
  require_mermaid_check : Bool?
  coverage_warn_below : String?
  /// Repository-supplied source-citation gate threshold (ADR-017). Only kept
  /// when it is at least 0.60; lower values are ignored with a warning so a
  /// repository config can never weaken the gate.
  min_source_citation_ratio : String?
  /// ADR-014 P-27 semantic filter switches (default false). When explicitly
  /// true, deterministic narrowing exclude globs are appended to the effective
  /// inventory excludes (exclude-only; a repository can never widen).
  exclude_tests : Bool?
  exclude_fixtures : Bool?
  exclude_archives : Bool?
  /// ADR-013 thin-package thresholds from `planner.*` (None = built-in default).
  thin_max_files : Int32?
  thin_max_bytes : Int64?
  applied_keys : Array[String]
  ignored_keys : Array[String]
  ignored_trust_keys : Array[String]
  warnings : Array[String]
}

///|
/// The repository config path (fixed by product-spec §6.5).
pub const PROJECT_CONFIG_PATH : String = ".moonwiki.toml"

///|
/// The user-maintained price table path (product-spec §6.5 / §10.2). It is a
/// separate, user-maintained file: a price table or pricing key inside
/// .moonwiki.toml is never accepted.
pub const PRICING_CONFIG_PATH : String = ".moonwiki/pricing.toml"

///|
/// An empty (absent) repository config.
pub fn empty_repo_config() -> RepoConfig {
  RepoConfig::{
    present: false,
    valid: true,
    language: None,
    output: None,
    max_pages: None,
    include_globs: [],
    exclude_globs: [],
    max_files: 0,
    max_size_mib: 0,
    scope: None,
    allow_partial: None,
    max_deep_packages: None,
    require_citations: None,
    require_mermaid_check: None,
    coverage_warn_below: None,
    min_source_citation_ratio: None,
    exclude_tests: None,
    exclude_fixtures: None,
    exclude_archives: None,
    thin_max_files: None,
    thin_max_bytes: None,
    applied_keys: [],
    ignored_keys: [],
    ignored_trust_keys: [],
    warnings: [],
  }
}

// ---------------------------------------------------------------------------
// Minimal TOML subset parser (sections + key = scalar / inline string array)
// ---------------------------------------------------------------------------

///|
fn pc_trim(s : String) -> String {
  s.trim().to_owned()
}

///|
/// Drop a trailing # comment while respecting double-quoted strings and
/// backslash escapes.
fn pc_strip_comment(line : String) -> String {
  let mut in_quote = false
  let mut escaped = false
  let mut out = ""
  for c in line {
    if in_quote {
      out = out + c.to_string()
      if escaped {
        escaped = false
      } else if c.to_int() == 92 {
        escaped = true
      } else if c.to_int() == 34 {
        in_quote = false
      }
    } else if c.to_int() == 34 {
      in_quote = true
      out = out + c.to_string()
    } else if c.to_int() == 35 {
      break
    } else {
      out = out + c.to_string()
    }
  }
  out
}

///|
/// First '=' outside a quoted string, or None.
fn pc_find_eq(line : String) -> Int32? {
  let mut in_quote = false
  let mut escaped = false
  let mut i = 0
  for c in line {
    if in_quote {
      if escaped {
        escaped = false
      } else if c.to_int() == 92 {
        escaped = true
      } else if c.to_int() == 34 {
        in_quote = false
      }
    } else if c.to_int() == 34 {
      in_quote = true
    } else if c.to_int() == 61 {
      return Some(i)
    }
    i = i + 1
  }
  None
}

///|
/// The payload of a double-quoted TOML basic string (minimal unescape of
/// backslash-quote and backslash-backslash).
fn pc_unquote(text : String) -> String {
  // Iterate by Char (not String::at, which yields a UInt16 code unit whose
  // to_string renders the decimal code point instead of the glyph).
  let mut out = ""
  let mut escaped = false
  for c in text {
    if escaped {
      out = out + c.to_string()
      escaped = false
    } else if c.to_int() == 92 {
      escaped = true
    } else {
      out = out + c.to_string()
    }
  }
  out
}

///|
/// Split inline array text (already inside []), respecting quoted entries.
fn pc_array_items(text : String) -> Array[String] {
  let out : Array[String] = []
  let mut in_quote = false
  let mut escaped = false
  let mut current = ""
  for c in text {
    if in_quote {
      current = current + c.to_string()
      if escaped {
        escaped = false
      } else if c.to_int() == 92 {
        escaped = true
      } else if c.to_int() == 34 {
        in_quote = false
      }
    } else if c.to_int() == 34 {
      in_quote = true
      current = current + c.to_string()
    } else if c.to_int() == 44 {
      let item = pc_trim(pc_strip_quotes(current))
      if item.length() > 0 {
        out.push(item)
      }
      current = ""
    } else {
      current = current + c.to_string()
    }
  }
  let item = pc_trim(pc_strip_quotes(current))
  if item.length() > 0 {
    out.push(item)
  }
  out
}

///|
/// Strip a matching pair of double quotes from an already trimmed value.
fn pc_strip_quotes(text : String) -> String {
  let n = text.length()
  if n >= 2 && text.at(0).to_int() == 34 && text.at(n - 1).to_int() == 34 {
    pc_unquote(text[1:n - 1].to_owned())
  } else {
    text
  }
}

///|
/// Normalise a TOML value: a quoted string becomes its payload, an inline array
/// becomes its comma-joined items (the app value-domain validator consumes the
/// comma-joined spelling), anything else keeps its trimmed literal spelling.
fn pc_value(text : String) -> String {
  let trimmed = pc_trim(text)
  let n = trimmed.length()
  if n == 0 {
    return ""
  }
  if trimmed.at(0) == '[' && trimmed.at(n - 1) == ']' {
    let items = pc_array_items(trimmed[1:n - 1].to_owned())
    let mut out = ""
    let mut first = true
    for item in items {
      if !first {
        out = out + ","
      }
      first = false
      out = out + item
    }
    return out
  }
  pc_strip_quotes(trimmed)
}

///|
/// A section header: returns the inner section name (quotes stripped), or None
/// when the line is not a well-formed single-line header / is a nested table.
fn pc_section_header(line : String) -> String? {
  let n = line.length()
  if n < 2 || line.at(0) != '[' || line.at(n - 1) != ']' {
    return None
  }
  let inner = pc_trim(line[1:n - 1].to_owned())
  for c in inner {
    if c == '[' || c == ']' {
      return None
    }
  }
  Some(pc_strip_quotes(inner))
}

///|
fn pc_is_quoted_key_start(text : String) -> Bool {
  text.length() > 0 && text.at(0).to_int() == 34
}

///|
/// Apply one whitelisted key/value pair to the config. Returns the updated
/// config (record update; arrays are mutated in place because they are
/// reference values, struct fields themselves stay immutable) and false when the
/// value failed the domain check.
fn pc_apply_value(
  cfg : RepoConfig,
  key : String,
  value : String,
) -> (RepoConfig, Bool) {
  let mut out = cfg
  if key == "project.language" {
    out = { ..out, language: Some(value), }
  } else if key == "project.output" {
    out = { ..out, output: Some(value), }
  } else if key == "project.max_pages" {
    if value == "auto" {
      out = { ..out, max_pages: Some(value), }
    } else {
      match pc_parse_int32(value) {
        Some(v) =>
          if v > 0 {
            out = { ..out, max_pages: Some(value), }
          } else {
            out.warnings.push(
              "invalid project.max_pages (expected 'auto' or a positive integer)",
            )
            return (out, false)
          }
        None => {
          out.warnings.push(
            "invalid project.max_pages (expected 'auto' or a positive integer)",
          )
          return (out, false)
        }
      }
    }
  } else if key == "repository.include" {
    out = { ..out, include_globs: pc_split_list(value), }
  } else if key == "repository.exclude" {
    out = { ..out, exclude_globs: pc_split_list(value), }
  } else if key == "repository.max_files" {
    match pc_parse_int32(value) {
      Some(v) => out = { ..out, max_files: v, }
      None => {
        out.warnings.push("invalid repository.max_files (expected an integer)")
        return (out, false)
      }
    }
  } else if key == "repository.max_size_mib" {
    match pc_parse_int32(value) {
      Some(v) => out = { ..out, max_size_mib: v, }
      None => {
        out.warnings.push(
          "invalid repository.max_size_mib (expected an integer)",
        )
        return (out, false)
      }
    }
  } else if key == "monorepo.scope" {
    if value == "all" {
      out.warnings.push(
        "monorepo.scope=all from the repository config is ignored (it would expand the scope; pass --scope on the command line)",
      )
    } else {
      out = { ..out, scope: Some(value), }
    }
  } else if key == "monorepo.allow_partial" {
    if value == "true" {
      out = { ..out, allow_partial: Some(true), }
    }
  } else if key == "monorepo.max_deep_packages" {
    match pc_parse_int32(value) {
      Some(v) => out = { ..out, max_deep_packages: Some(v), }
      None => {
        out.warnings.push(
          "invalid monorepo.max_deep_packages (expected an integer)",
        )
        return (out, false)
      }
    }
  } else if key == "quality.require_citations" {
    if value == "false" {
      out.warnings.push(
        "quality.require_citations=false from the repository config is ignored (quality checks cannot be disabled from a repository)",
      )
    } else {
      out = { ..out, require_citations: Some(true), }
    }
  } else if key == "quality.require_mermaid_check" {
    if value == "false" {
      out.warnings.push(
        "quality.require_mermaid_check=false from the repository config is ignored (quality checks cannot be disabled from a repository)",
      )
    } else {
      out = { ..out, require_mermaid_check: Some(true), }
    }
  } else if key == "quality.coverage_warn_below" {
    out = { ..out, coverage_warn_below: Some(value), }
  } else if key == "quality.min_source_citation_ratio" {
    // ADR-017: a repository config may only strengthen the gate (>= 0.60);
    // anything lower is ignored with a warning and never weakens the default.
    match @session.parse_citation_ratio_bps(value) {
      Some(bps) =>
        if bps < 6000 {
          out.warnings.push(
            "quality.min_source_citation_ratio from the repository config is ignored (a repository config may only raise the gate to >= 0.60; pass --min-source-citation-ratio on the command line)",
          )
        } else {
          out = { ..out, min_source_citation_ratio: Some(value), }
        }
      None => {
        out.warnings.push(
          "invalid quality.min_source_citation_ratio (expected a ratio in [0, 1])",
        )
        return (out, false)
      }
    }
  } else if key == "filters.exclude_tests" {
    // ADR-014 P-27: explicit `false` is a legal override of the false default.
    if value == "true" {
      out = { ..out, exclude_tests: Some(true), }
    } else if value == "false" {
      out = { ..out, exclude_tests: Some(false), }
    } else {
      out.warnings.push(
        "invalid filters.exclude_tests (expected true or false)",
      )
      return (out, false)
    }
  } else if key == "filters.exclude_fixtures" {
    if value == "true" {
      out = { ..out, exclude_fixtures: Some(true), }
    } else if value == "false" {
      out = { ..out, exclude_fixtures: Some(false), }
    } else {
      out.warnings.push(
        "invalid filters.exclude_fixtures (expected true or false)",
      )
      return (out, false)
    }
  } else if key == "filters.exclude_archives" {
    if value == "true" {
      out = { ..out, exclude_archives: Some(true), }
    } else if value == "false" {
      out = { ..out, exclude_archives: Some(false), }
    } else {
      out.warnings.push(
        "invalid filters.exclude_archives (expected true or false)",
      )
      return (out, false)
    }
  } else if key == "planner.thin_max_files" {
    match pc_parse_int32(value) {
      Some(v) =>
        if v >= 0 && v <= 8 {
          out = { ..out, thin_max_files: Some(v), }
        } else {
          out.warnings.push(
            "invalid planner.thin_max_files (expected an integer in [0, 8])",
          )
          return (out, false)
        }
      None => {
        out.warnings.push(
          "invalid planner.thin_max_files (expected an integer in [0, 8])",
        )
        return (out, false)
      }
    }
  } else if key == "planner.thin_max_bytes" {
    match pc_parse_int64(value) {
      Some(v) =>
        if v >= 4096L && v <= 65_536L {
          out = { ..out, thin_max_bytes: Some(v), }
        } else {
          out.warnings.push(
            "invalid planner.thin_max_bytes (expected an integer in [4096, 65536])",
          )
          return (out, false)
        }
      None => {
        out.warnings.push(
          "invalid planner.thin_max_bytes (expected an integer in [4096, 65536])",
        )
        return (out, false)
      }
    }
  }
  (out, true)
}

///|
/// Parse the repository config text into a trust-filtered RepoConfig.
///
/// Line numbers are reported for malformed lines but the line content is never
/// echoed (a mis-parsed line could otherwise leak a credential value into a
/// log). Forbidden keys are reported by KEY only.
pub fn parse_project_config(text : String) -> RepoConfig {
  let base = { ..empty_repo_config(), present: true, }
  // Array fields are reference values: pushing to `warnings` mutates the array
  // shared with the final config value, so immutable struct fields stay final.
  let warnings = base.warnings
  let keys : Array[String] = []
  let values : Array[String] = []
  let mut section = ""
  let mut line_no = 0
  for raw in text.split("\n") {
    line_no = line_no + 1
    let line = pc_trim(pc_strip_comment(raw.to_owned()))
    if line.length() == 0 {
      continue
    }
    let mut is_header = false
    match pc_section_header(line) {
      Some(name) => {
        section = name
        is_header = true
      }
      None => ()
    }
    if is_header {
      continue
    }
    let eq = pc_find_eq(line)
    let pos = match eq {
      Some(p) => p
      None => -1
    }
    if pos < 0 {
      warnings.push(
        "invalid TOML line " +
        line_no.to_string() +
        " ignored (expected [section] or key = value)",
      )
      continue
    }
    let raw_key = pc_trim(line[0:pos].to_owned())
    if raw_key.length() == 0 {
      warnings.push(
        "invalid TOML line " + line_no.to_string() + " ignored (empty key)",
      )
      continue
    }
    let key = pc_strip_quotes(raw_key)
    if key.length() == 0 || pc_is_quoted_key_start(key) {
      warnings.push(
        "invalid TOML line " + line_no.to_string() + " ignored (empty key)",
      )
      continue
    }
    let full = if section.length() == 0 { key } else { section + "." + key }
    keys.push(full)
    values.push(pc_value(line[pos + 1:].to_owned()))
  }
  // Trust-domain scan (app:usecases through the api wall): only whitelisted
  // safe / narrowing keys survive; forbidden and unknown keys are dropped.
  let scan = @session.scan_repo_config_keys(keys)
  for warning in scan.warnings {
    warnings.push(warning)
  }
  let ignored_trust : Array[String] = []
  for finding in scan.findings {
    if finding.kind == "forbidden" {
      ignored_trust.push(finding.key)
    }
  }
  let mut out = {
    ..base,
    warnings,
    ignored_keys: scan.ignored,
    applied_keys: scan.applied,
    ignored_trust_keys: ignored_trust,
  }
  // Apply the whitelisted values in file order (duplicates already warned).
  let mut i = 0
  while i < keys.length() {
    let key = keys[i]
    let value = values[i]
    i = i + 1
    if !repo_config_key_applied(scan.applied, key) {
      continue
    }
    match @session.validate_config_value(key, value) {
      Err(message) => {
        out.warnings.push("invalid value for " + key + ": " + message)
        out = { ..out, valid: false, }
      }
      Ok(_) => {
        let (next, ok) = pc_apply_value(out, key, value)
        out = next
        if !ok {
          out = { ..out, valid: false, }
        }
      }
    }
  }
  out
}

///|
fn repo_config_key_applied(applied : Array[String], key : String) -> Bool {
  for item in applied {
    if item == key {
      return true
    }
  }
  false
}

///|
fn pc_split_list(text : String) -> Array[String] {
  let out : Array[String] = []
  for part in text.split(",") {
    let item = pc_trim(part.to_owned())
    if item.length() > 0 {
      out.push(item)
    }
  }
  out
}

///|
fn pc_parse_int32(text : String) -> Int32? {
  if text.length() == 0 {
    return None
  }
  let mut n : Int32 = 0
  for c in text {
    if c < '0' || c > '9' {
      return None
    }
    n = n * 10 + (c.to_int() - '0'.to_int())
  }
  Some(n)
}

///|
fn pc_parse_int64(text : String) -> Int64? {
  if text.length() == 0 {
    return None
  }
  let mut n : Int64 = 0L
  for c in text {
    if c < '0' || c > '9' {
      return None
    }
    let digit = (c.to_int() - '0'.to_int()).to_int64()
    if n > (9_223_372_036_854_775_807L - digit) / 10L {
      return None
    }
    n = n * 10L + digit
  }
  Some(n)
}

///|
/// Read and parse the repository config through the injected file system. A
/// missing file is not an error (the config is optional); an unreadable file is
/// reported as a warning and treated as absent.
pub fn[FS : FileSystem] load_project_config(fs : FS) -> RepoConfig {
  load_project_config_at(fs, PROJECT_CONFIG_PATH)
}

///|
/// Same as [load_project_config] but for an explicit config path (used by the
/// read-only workspace commands to read each member's own untrusted
/// `.moonwiki.toml` under its member root, ADR-067).
pub fn[FS : FileSystem] load_project_config_at(
  fs : FS,
  path : String,
) -> RepoConfig {
  match fs.read_file(path) {
    Ok(text) => parse_project_config(text)
    Err(NotFound) => empty_repo_config()
    Err(_) => {
      let cfg = empty_repo_config()
      cfg.warnings.push(
        "could not read " +
        path +
        " (using built-in defaults; check permissions)",
      )
      cfg
    }
  }
}

// ---------------------------------------------------------------------------
// CLI-precedence application of safe values
// ---------------------------------------------------------------------------

///|
/// ADR-014 P-27 deterministic narrowing globs for `filters.exclude_tests`.
/// Exclude-only: these patterns can only remove files, never widen a run.
let filter_exclude_tests_patterns : Array[String] = [
  "tests/**", "test/**", "**/tests/**", "**/test/**", "**/__tests__/**", "**/*_test.mbt",
  "**/*_test.go", "**/*.test.js", "**/*.test.ts", "**/*.test.tsx", "**/*.spec.js",
  "**/*.spec.ts", "**/*.spec.tsx",
]

///|
/// ADR-014 P-27 deterministic narrowing globs for `filters.exclude_fixtures`.
let filter_exclude_fixtures_patterns : Array[String] = [
  "testdata/**", "**/testdata/**", "fixtures/**", "**/fixtures/**", "**/__fixtures__/**",
]

///|
/// ADR-014 P-27 deterministic narrowing globs for `filters.exclude_archives`.
let filter_exclude_archives_patterns : Array[String] = [
  "docs/tasks/**", "archive/**", "**/archive/**", "archives/**", "**/archives/**",
]

///|
fn pc_push_unique(items : Array[String], value : String) -> Unit {
  for item in items {
    if item == value {
      return
    }
  }
  items.push(value)
}

///|
/// The effective inventory excludes for a repository config: configured
/// excludes followed by the deterministic narrowing globs of every enabled
/// P-27 semantic filter switch, deduplicated in stable order.
fn repo_effective_excludes(cfg : RepoConfig) -> Array[String] {
  let out : Array[String] = []
  for pattern in cfg.exclude_globs {
    pc_push_unique(out, pattern)
  }
  if cfg.exclude_tests == Some(true) {
    for pattern in filter_exclude_tests_patterns {
      pc_push_unique(out, pattern)
    }
  }
  if cfg.exclude_fixtures == Some(true) {
    for pattern in filter_exclude_fixtures_patterns {
      pc_push_unique(out, pattern)
    }
  }
  if cfg.exclude_archives == Some(true) {
    for pattern in filter_exclude_archives_patterns {
      pc_push_unique(out, pattern)
    }
  }
  out
}

///|
/// Empty/effective inventory narrowing inputs of a repository config:
/// `(include_globs, effective_excludes, max_files_raw, max_bytes_raw)`.
/// Numeric values are raw repository values so the caller clamps them with
/// `clamp_inventory_flags` (a repository may narrow, never widen).
pub fn repo_config_inventory_parts(
  cfg : RepoConfig,
) -> (Array[String], Array[String], Int32, Int32) {
  (
    cfg.include_globs.copy(),
    repo_effective_excludes(cfg),
    cfg.max_files,
    repo_size_mib_to_bytes(cfg.max_size_mib),
  )
}

///|
/// Apply the trust-filtered repository config to generate flags. CLI-explicit
/// values (lang_set / out_set) always win; scope is only taken from the config
/// when the user passed no --scope. Inventory narrowing is stored raw and
/// clamped by the assembly layer.
pub fn apply_repo_config_to_generate_flags(
  f : GenerateFlags,
  cfg : RepoConfig,
) -> GenerateFlags {
  let mut out = f
  if !f.lang_set {
    match cfg.language {
      Some(language) => out = { ..out, lang: language, }
      None => ()
    }
  }
  if !f.out_set {
    match cfg.output {
      Some(output) => out = { ..out, out: output, }
      None => ()
    }
  }
  if f.scope == None {
    match cfg.scope {
      Some(scope) => out = { ..out, scope: Some(scope), }
      None => ()
    }
  }
  if cfg.allow_partial == Some(true) {
    out = { ..out, allow_partial: true, }
  }
  {
    ..out,
    cfg_include: cfg.include_globs,
    cfg_exclude: repo_effective_excludes(cfg),
    cfg_max_files: cfg.max_files,
    cfg_max_size_bytes: repo_size_mib_to_bytes(cfg.max_size_mib),
    cfg_max_pages: cfg.max_pages,
    cfg_max_deep_packages: cfg.max_deep_packages,
    cfg_require_citations: cfg.require_citations,
    cfg_require_mermaid_check: cfg.require_mermaid_check,
    cfg_coverage_warn_below: cfg.coverage_warn_below,
    cfg_min_source_citation_ratio: cfg.min_source_citation_ratio,
    cfg_thin_max_files: cfg.thin_max_files,
    cfg_thin_max_bytes: cfg.thin_max_bytes,
  }
}

///|
/// Convert a repository-supplied MiB limit into bytes for the frozen Int32
/// inventory DTO. Values that would overflow are saturated to the Int32 ceiling
/// (the clamp step then narrows them back to the 1 GiB default with a warning),
/// so no silent truncation to a *smaller* limit can happen.
fn repo_size_mib_to_bytes(mib : Int32) -> Int32 {
  if mib <= 0 {
    0
  } else if mib > 2_047 {
    2_147_483_647
  } else {
    mib * 1_048_576
  }
}

///|
/// Apply the trust-filtered repository config to update flags (same precedence
/// rules; update has no output directory of its own).
pub fn apply_repo_config_to_update_flags(
  f : UpdateFlags,
  cfg : RepoConfig,
) -> UpdateFlags {
  let mut out = f
  if !f.lang_set {
    match cfg.language {
      Some(language) => out = { ..out, lang: language, }
      None => ()
    }
  }
  if f.scope == None {
    match cfg.scope {
      Some(scope) => out = { ..out, scope: Some(scope), }
      None => ()
    }
  }
  if cfg.allow_partial == Some(true) {
    out = { ..out, allow_partial: true, }
  }
  {
    ..out,
    cfg_include: cfg.include_globs,
    cfg_exclude: repo_effective_excludes(cfg),
    cfg_max_files: cfg.max_files,
    cfg_max_size_bytes: repo_size_mib_to_bytes(cfg.max_size_mib),
    cfg_max_pages: cfg.max_pages,
    cfg_max_deep_packages: cfg.max_deep_packages,
    cfg_require_citations: cfg.require_citations,
    cfg_require_mermaid_check: cfg.require_mermaid_check,
    cfg_coverage_warn_below: cfg.coverage_warn_below,
    cfg_min_source_citation_ratio: cfg.min_source_citation_ratio,
    cfg_thin_max_files: cfg.thin_max_files,
    cfg_thin_max_bytes: cfg.thin_max_bytes,
  }
}

///|
/// Report the trust-domain / parse warnings of a repository config on stderr.
/// Warnings never contain a forbidden value (the scan reports keys only).
pub fn report_project_config_warnings(cfg : RepoConfig, io : Stdio) -> Unit {
  for warning in cfg.warnings {
    io.err("warning: config: " + warning)
  }
}

///|
/// Default inventory limits (product-spec §6.5): 50_000 files.
pub const DEFAULT_MAX_FILES : Int32 = 50000

///|
/// Default inventory byte limit (1 GiB, product-spec §6.5).
pub const DEFAULT_MAX_BYTES : Int64 = 1_073_741_824L

///|
/// `--allow-large-repo` file-count ceiling. Only the explicit CLI flag may widen
/// the default limit (architecture §9.1: repository config can only narrow).
pub const ALLOW_LARGE_REPO_MAX_FILES : Int32 = 1_000_000

///|
/// `--allow-large-repo` byte ceiling (the Int32 maximum representable by the
/// frozen `@spi.InventoryPolicy` DTO, ~2 GiB).
pub const ALLOW_LARGE_REPO_MAX_BYTES : Int32 = 2_147_483_647

///|
/// Clamp the raw repository-supplied inventory limits to the built-in safety
/// envelope and emit a warning per clamped value. Used by the assembly layer
/// before the flags reach the generate options.
pub fn clamp_inventory_flags(
  files : Int32,
  bytes : Int32,
  io : Stdio,
) -> (Int32, Int32) {
  if bytes < 0 {
    return (DEFAULT_MAX_FILES, 1_073_741_824)
  }
  let (clamped_files, clamped_bytes, warnings) = @session.narrow_inventory_limits(
    files,
    bytes.to_int64(),
    DEFAULT_MAX_FILES,
    DEFAULT_MAX_BYTES,
  )
  for warning in warnings {
    io.err("warning: config: " + warning)
  }
  let clamped_bytes_i32 = if clamped_bytes > 2_147_483_647L {
    2_147_483_647
  } else {
    clamped_bytes.to_int()
  }
  (clamped_files, clamped_bytes_i32)
}

// ===========================================================================
// config list | get | set (task-7 safe keys + trust-domain refusal)
// ===========================================================================

///|
/// The settable/getable safe repository-config keys, in display order
/// (product-spec §6.5 safe subset; trust-domain restricted keys are never here).
let config_key_order : Array[String] = [
  "project.language", "project.output", "project.max_pages", "repository.include",
  "repository.exclude", "repository.max_files", "repository.max_size_mib", "monorepo.scope",
  "monorepo.allow_partial", "monorepo.max_deep_packages", "quality.require_citations",
  "quality.require_mermaid_check", "quality.coverage_warn_below", "quality.min_source_citation_ratio",
  "filters.exclude_tests", "filters.exclude_fixtures", "filters.exclude_archives",
  "planner.thin_max_files", "planner.thin_max_bytes",
]

///|
fn config_key_known(key : String) -> Bool {
  for known in config_key_order {
    if known == key {
      return true
    }
  }
  false
}

///|
fn join_comma(items : Array[String]) -> String {
  let mut out = ""
  let mut first = true
  for item in items {
    if !first {
      out = out + ","
    }
    first = false
    out = out + item
  }
  out
}

///|
/// The effective value of one safe key: the trust-filtered repository config
/// value when present, the documented default otherwise.
fn config_effective_value(cfg : RepoConfig, key : String) -> String {
  if key == "project.language" {
    match cfg.language {
      Some(v) => v
      None => "zh"
    }
  } else if key == "project.output" {
    match cfg.output {
      Some(v) => v
      None => "wiki"
    }
  } else if key == "project.max_pages" {
    match cfg.max_pages {
      Some(v) => v
      None => "auto"
    }
  } else if key == "repository.include" {
    join_comma(cfg.include_globs)
  } else if key == "repository.exclude" {
    join_comma(cfg.exclude_globs)
  } else if key == "repository.max_files" {
    if cfg.max_files > 0 {
      cfg.max_files.to_string()
    } else {
      DEFAULT_MAX_FILES.to_string()
    }
  } else if key == "repository.max_size_mib" {
    if cfg.max_size_mib > 0 {
      cfg.max_size_mib.to_string()
    } else {
      "1024"
    }
  } else if key == "monorepo.scope" {
    match cfg.scope {
      Some(v) => v
      None => "auto"
    }
  } else if key == "monorepo.allow_partial" {
    if cfg.allow_partial == Some(true) {
      "true"
    } else {
      "false"
    }
  } else if key == "monorepo.max_deep_packages" {
    match cfg.max_deep_packages {
      Some(v) => v.to_string()
      None => "8"
    }
  } else if key == "quality.require_citations" {
    if cfg.require_citations == Some(false) {
      "false"
    } else {
      "true"
    }
  } else if key == "quality.require_mermaid_check" {
    if cfg.require_mermaid_check == Some(false) {
      "false"
    } else {
      "true"
    }
  } else if key == "quality.coverage_warn_below" {
    match cfg.coverage_warn_below {
      Some(v) => v
      None => "0.9"
    }
  } else if key == "quality.min_source_citation_ratio" {
    match cfg.min_source_citation_ratio {
      Some(v) => v
      None => "0.6"
    }
  } else if key == "filters.exclude_tests" {
    if cfg.exclude_tests == Some(true) {
      "true"
    } else {
      "false"
    }
  } else if key == "filters.exclude_fixtures" {
    if cfg.exclude_fixtures == Some(true) {
      "true"
    } else {
      "false"
    }
  } else if key == "filters.exclude_archives" {
    if cfg.exclude_archives == Some(true) {
      "true"
    } else {
      "false"
    }
  } else if key == "planner.thin_max_files" {
    match cfg.thin_max_files {
      Some(v) => v.to_string()
      None => "1"
    }
  } else if key == "planner.thin_max_bytes" {
    match cfg.thin_max_bytes {
      Some(v) => v.to_string()
      None => "4096"
    }
  } else {
    ""
  }
}

///|
/// `config list | get | set | pricing`. The repo `.moonwiki.toml` is the only
/// file touched by list/get/set; forbidden trust-domain keys (base_url /
/// api_key_env / proxy / CA / provider / model / pricing) are refused with exit
/// code 2 on write. Safe values are domain-checked with the app:usecases rules.
pub fn[FS : FileSystem] run_config(
  f : ConfigFlags,
  fs : FS,
  io : Stdio,
) -> CliOutcome {
  if f.action == "pricing" {
    return run_config_pricing(f, fs, io)
  }
  if f.user {
    return run_config_user(f, fs, io)
  }
  let text = match read_config_text(fs) {
    Ok(t) => t
    Err(e) => return fs_fail(e, io)
  }
  match f.action {
    "list" => {
      let cfg = load_project_config(fs)
      for warning in cfg.warnings {
        io.err("warning: config: " + warning)
      }
      if f.json {
        let pairs : Array[(String, String)] = [
          ("kind", json_string("config")),
          ("action", json_string("list")),
        ]
        for key in config_key_order {
          pairs.push((key, json_string(config_effective_value(cfg, key))))
        }
        io.out(json_object(pairs))
      } else {
        for key in config_key_order {
          io.out(key + " = " + config_effective_value(cfg, key))
        }
      }
      Ok
    }
    "get" => {
      let k = match f.key {
        Some(s) => s
        None => {
          let c = ArgError("config get requires a key")
          report_outcome(c, io)
          return c
        }
      }
      let (section, name) = match split_key(k) {
        Some(pair) => pair
        None => {
          let c = ArgError("key must be section.key, e.g. project.language")
          report_outcome(c, io)
          return c
        }
      }
      if !config_key_known(k) {
        let c = ArgError(
          "unknown config key: " +
          k +
          " (settable keys: " +
          join_comma(config_key_order) +
          ")",
        )
        report_outcome(c, io)
        return c
      }
      match toml_get(text, section, name) {
        Some(raw) => {
          let v = config_display_value(raw)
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
          Ok
        }
        None => {
          let c = ArgError("config key not found: " + k)
          report_outcome(c, io)
          c
        }
      }
    }
    "set" => {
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
      let (section, name) = match split_key(k) {
        Some(pair) => pair
        None => {
          let c = ArgError("key must be section.key, e.g. project.language")
          report_outcome(c, io)
          return c
        }
      }
      // Trust-domain redline: never write these into the repository config.
      let kind = @session.config_key_kind(k)
      if kind == "forbidden" {
        let hint = if user_config_key_known(k) {
          "set it with CLI flags, or 'mw config set --user " + k + "'"
        } else {
          "set it with CLI flags (this key has no persisted user-level value)"
        }
        let c = ArgError(
          "refusing to write " +
          k +
          " into repo config (" +
          @session.config_key_reason(k) +
          "); " +
          hint,
        )
        report_outcome(c, io)
        return c
      }
      if !config_key_known(k) {
        let c = ArgError(
          "unknown config key: " +
          k +
          " (settable keys: " +
          join_comma(config_key_order) +
          ")",
        )
        report_outcome(c, io)
        return c
      }
      match @session.validate_config_value(k, v) {
        Err(message) => {
          let c = ArgError(message)
          report_outcome(c, io)
          return c
        }
        Ok(_) => ()
      }
      let raw_value = if config_is_array_key(k) {
        format_toml_array(v)
      } else {
        format_scalar(v)
      }
      let new_text = toml_set(text, section, name, raw_value)
      match write_config_text(fs, new_text) {
        Err(e) => return fs_fail(e, io)
        Ok(_) => ()
      }
      if f.json {
        io.out(
          json_object([
            ("kind", json_string("config")),
            ("action", json_string("set")),
            ("key", json_string(k)),
            ("value", json_string(v)),
          ]),
        )
      } else {
        io.out("set " + k + " = " + v)
      }
      Ok
    }
    other => {
      let c = ArgError("unknown config action: " + other)
      report_outcome(c, io)
      c
    }
  }
}

// ===========================================================================
// doctor: environment diagnosis (product-spec §6.1)
// ===========================================================================

///|
/// Credential environment variables doctor checks for PRESENCE only. The value
/// is never read into this function, stored, or printed.
let doctor_token_envs : Array[String] = [
  "OPENAI_API_KEY", "ANTHROPIC_API_KEY", "GEMINI_API_KEY", "AZURE_OPENAI_API_KEY",
  "GITHUB_TOKEN", "MOONWIKI_TOKEN",
]

///|
/// Detect the platform from the conventional environment (entry zone only).
fn doctor_platform() -> String {
  match @env.get_env_var("OS") {
    Some(os) => if os == "Windows_NT" { "windows" } else { "posix" }
    None => "posix"
  }
}

///|
/// True when the array contains the value (small helper for doctor output).
fn has_string(items : Array[String], value : String) -> Bool {
  for item in items {
    if item == value {
      return true
    }
  }
  false
}

///|
/// Encode a string array as a JSON array literal (doctor diagnostics).
fn json_array_strings(items : Array[String]) -> String {
  let mut out = "["
  let mut first = true
  for item in items {
    if !first {
      out = out + ","
    }
    first = false
    out = out + json_string(item)
  }
  out = out + "]"
  out
}

///|
/// Environment diagnosis (product-spec §6.1): git repository presence, project
/// config validity + trust filtering, price table status, credential env-var
/// PRESENCE (never the value), workspace writability probe, platform and cwd.
///
/// The decision logic (what is a failing vs warning check) lives in
/// app:usecases and is reached through the api:session wall; this runner only
/// collects primitive facts and formats them. Failures map to exit code 2.
pub fn[FS : FileSystem] run_doctor(
  f : DoctorFlags,
  fs : FS,
  io : Stdio,
) -> CliOutcome {
  let git_repo = fs.exists(".git")
  let cfg = load_project_config(fs)
  let pricing = load_pricing_table(fs, PRICING_CONFIG_PATH)
  for warning in pricing.warnings {
    io.err("warning: pricing: " + warning)
  }
  let token_present : Array[String] = []
  let token_missing : Array[String] = []
  for name in doctor_token_envs {
    if @env.get_env_var(name) != None {
      token_present.push(name)
    } else {
      token_missing.push(name)
    }
  }
  // Writability probe: creating the tool directory is the least invasive
  // portable check (idempotent, inside the tool's own namespace). Capacity /
  // free-space reporting is not exposed by the entry-zone FileSystem trait (a
  // documented limitation).
  let workspace_writable = match fs.mkdir_p(".moonwiki") {
    Ok(_) => true
    Err(_) => false
  }
  let cwd = match @env.current_dir() {
    Some(c) => c
    None => "."
  }
  let pricing_models = match pricing.table {
    Some(table) => @session.pricing_model_names(table)
    None => []
  }
  let pricing_updated_at = match pricing.table {
    Some(table) => table.updated_at
    None => ""
  }
  let input = @session.DiagnosticInput::{
    git_repository: git_repo,
    project_config_present: cfg.present,
    project_config_ok: cfg.valid,
    project_config_warnings: cfg.warnings,
    project_config_ignored: cfg.ignored_trust_keys,
    pricing_present: pricing.present,
    pricing_models,
    pricing_updated_at,
    token_envs_present: token_present,
    token_envs_missing: token_missing,
    workspace_writable,
    platform: doctor_platform(),
    cwd,
  }
  let report = @session.diagnose_environment(input)
  // Surface repository-config warnings (for example ADR-017's ignored
  // below-0.60 citation gate ratio) so doctor diagnoses a weakened-attempt
  // config without ever echoing forbidden values.
  report_project_config_warnings(cfg, io)
  let effective_min_ratio = config_effective_value(
    cfg, "quality.min_source_citation_ratio",
  )
  let effective_exclude_tests = config_effective_value(
    cfg, "filters.exclude_tests",
  )
  let effective_exclude_fixtures = config_effective_value(
    cfg, "filters.exclude_fixtures",
  )
  let effective_exclude_archives = config_effective_value(
    cfg, "filters.exclude_archives",
  )
  let effective_thin_max_files = config_effective_value(
    cfg, "planner.thin_max_files",
  )
  let effective_thin_max_bytes = config_effective_value(
    cfg, "planner.thin_max_bytes",
  )
  let github_token = has_string(token_present, "GITHUB_TOKEN")
  let openai_key = has_string(token_present, "OPENAI_API_KEY")
  if f.json {
    let pairs : Array[(String, String)] = [
      ("kind", json_string("doctor")),
      ("git_repo", json_bool(git_repo)),
      ("github_token", json_bool(github_token)),
      ("openai_api_key", json_bool(openai_key)),
      ("offline", json_bool(true)),
      ("project_config", json_bool(cfg.present)),
      ("project_config_ok", json_bool(cfg.valid)),
      ("min_source_citation_ratio", json_string(effective_min_ratio)),
      ("exclude_tests", json_bool(effective_exclude_tests == "true")),
      ("exclude_fixtures", json_bool(effective_exclude_fixtures == "true")),
      ("exclude_archives", json_bool(effective_exclude_archives == "true")),
      ("thin_max_files", json_string(effective_thin_max_files)),
      ("thin_max_bytes", json_string(effective_thin_max_bytes)),
      ("pricing", json_bool(pricing.present)),
      ("pricing_models", json_array_strings(pricing_models)),
      ("credentials_present", json_array_strings(token_present)),
      ("workspace_writable", json_bool(workspace_writable)),
      ("platform", json_string(doctor_platform())),
      ("failures", report.failures.to_string()),
      ("warnings", report.warnings.to_string()),
    ]
    io.out(json_object(pairs))
  } else {
    io.out("doctor: environment checks")
    io.out("")
    if git_repo {
      io.out("git_repo: yes")
    } else {
      io.out("git_repo: no (run from inside a git repository)")
    }
    io.out("github_token: " + (if github_token { "set" } else { "missing" }))
    io.out("openai_api_key: " + (if openai_key { "set" } else { "missing" }))
    io.out("quality.min_source_citation_ratio: " + effective_min_ratio)
    io.out("filters.exclude_tests: " + effective_exclude_tests)
    io.out("filters.exclude_fixtures: " + effective_exclude_fixtures)
    io.out("filters.exclude_archives: " + effective_exclude_archives)
    io.out("planner.thin_max_files: " + effective_thin_max_files)
    io.out("planner.thin_max_bytes: " + effective_thin_max_bytes)
    for check in report.checks {
      // The git repository presence already has its compatibility line above
      // when it passes; a failure is printed with its actionable message.
      if check.name == "git_repository" && check.status == "ok" {
        continue
      }
      if check.status == "ok" {
        io.out(check.name + ": ok (" + check.message + ")")
      } else if check.status == "warn" {
        io.out(check.name + ": warn (" + check.message + ")")
      } else {
        io.err(check.name + ": FAIL (" + check.message + ")")
      }
    }
  }
  if report.failures > 0 {
    let c = ArgError(
      "doctor found " +
      report.failures.to_string() +
      " blocking problem(s); fix the FAIL checks above",
    )
    report_outcome(c, io)
    c
  } else {
    if !f.json {
      io.out("")
      io.out("doctor: ok (warnings: " + report.warnings.to_string() + ")")
    }
    Ok
  }
}
