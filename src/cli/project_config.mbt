///|
pub(all) struct RepoConfig {
  present : Bool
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
  min_source_citation_ratio : String?
  exclude_tests : Bool?
  exclude_fixtures : Bool?
  exclude_archives : Bool?
  thin_max_files : Int32?
  thin_max_bytes : Int64?
  applied_keys : Array[String]
  ignored_keys : Array[String]
  ignored_trust_keys : Array[String]
  warnings : Array[String]
}

///|
pub const PROJECT_CONFIG_PATH : String = ".moonwiki.toml"

///|
pub const PRICING_CONFIG_PATH : String = ".moonwiki/pricing.toml"

///|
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

///|
fn pc_trim(s : String) -> String {
  s.trim().to_owned()
}

///|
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
fn pc_entry_shape(key : String) -> String {
  if key == "project.language" ||
    key == "project.output" ||
    key == "monorepo.scope" {
    "string"
  } else if key == "project.max_pages" {
    "max_pages"
  } else if key == "repository.include" || key == "repository.exclude" {
    "string_array"
  } else if key == "repository.max_files" ||
    key == "repository.max_size_mib" ||
    key == "monorepo.max_deep_packages" ||
    key == "planner.thin_max_files" ||
    key == "planner.thin_max_bytes" {
    "integer"
  } else if key == "monorepo.allow_partial" ||
    key == "quality.require_citations" ||
    key == "quality.require_mermaid_check" ||
    key == "filters.exclude_tests" ||
    key == "filters.exclude_fixtures" ||
    key == "filters.exclude_archives" {
    "boolean"
  } else if key == "quality.coverage_warn_below" ||
    key == "quality.min_source_citation_ratio" {
    "ratio"
  } else {
    "unknown"
  }
}

///|
fn pc_apply_typed_entry(
  out : RepoConfig,
  key : String,
  entry : @session.TomlEntryView,
) -> (RepoConfig, Bool) {
  let shape = pc_entry_shape(key)
  if shape == "string_array" {
    if entry.kind != "array" {
      let next = out
      next.warnings.push(
        "invalid value for " +
        key +
        ": " +
        key +
        " must be an array of repository-relative glob strings",
      )
      return (next, false)
    }
    let items = match entry.strings {
      Some(values) => values
      None => {
        let next = out
        next.warnings.push(
          "invalid value for " +
          key +
          ": " +
          key +
          " must be an array of repository-relative glob strings",
        )
        return (next, false)
      }
    }
    for item in items {
      match @session.validate_config_value(key, item) {
        Err(message) => {
          let next = out
          next.warnings.push("invalid value for " + key + ": " + message)
          return (next, false)
        }
        Ok(_) => ()
      }
    }
    if key == "repository.include" {
      ({ ..out, include_globs: items, }, true)
    } else {
      ({ ..out, exclude_globs: items, }, true)
    }
  } else if shape == "integer" {
    if entry.kind != "integer" {
      let next = out
      next.warnings.push(
        "invalid value for " + key + ": " + key + " must be an integer",
      )
      return (next, false)
    }
    match @session.validate_config_value(key, entry.text) {
      Err(message) => {
        let next = out
        next.warnings.push("invalid value for " + key + ": " + message)
        (next, false)
      }
      Ok(_) => pc_apply_value(out, key, entry.text)
    }
  } else if shape == "boolean" {
    if entry.kind != "boolean" {
      let next = out
      next.warnings.push(
        "invalid value for " + key + ": " + key + " must be true or false",
      )
      return (next, false)
    }
    match @session.validate_config_value(key, entry.text) {
      Err(message) => {
        let next = out
        next.warnings.push("invalid value for " + key + ": " + message)
        (next, false)
      }
      Ok(_) => pc_apply_value(out, key, entry.text)
    }
  } else if shape == "string" || shape == "max_pages" || shape == "ratio" {
    let kind_ok = if shape == "string" {
      entry.kind == "string"
    } else if shape == "max_pages" {
      entry.kind == "string" || entry.kind == "integer"
    } else {
      entry.kind == "string" || entry.kind == "float" || entry.kind == "integer"
    }
    if !kind_ok {
      let next = out
      next.warnings.push(
        "invalid value for " +
        key +
        ": expected " +
        (if shape == "string" {
          "a string"
        } else if shape == "max_pages" {
          "'auto' or a positive integer"
        } else {
          "a ratio in [0, 1]"
        }),
      )
      return (next, false)
    }
    match @session.validate_config_value(key, entry.text) {
      Err(message) => {
        let next = out
        next.warnings.push("invalid value for " + key + ": " + message)
        (next, false)
      }
      Ok(_) => pc_apply_value(out, key, entry.text)
    }
  } else {
    let value = match entry.kind {
      "array" => ""
      _ => entry.text
    }
    match @session.validate_config_value(key, value) {
      Err(message) => {
        let next = out
        next.warnings.push("invalid value for " + key + ": " + message)
        (next, false)
      }
      Ok(_) => pc_apply_value(out, key, value)
    }
  }
}

///|
pub fn parse_project_config(text : String) -> RepoConfig {
  let base = { ..empty_repo_config(), present: true, }
  let warnings = base.warnings
  let entries = match @session.parse_toml_entries(text) {
    Ok(values) => values
    Err(message) => {
      warnings.push("invalid TOML ignored (" + message + ")")
      return { ..base, warnings, }
    }
  }
  let keys : Array[String] = []
  for entry in entries {
    let full = if entry.section.length() == 0 {
      entry.key
    } else {
      entry.section + "." + entry.key
    }
    keys.push(full)
  }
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
  let mut i = 0
  while i < entries.length() {
    let entry = entries[i]
    let key = keys[i]
    i = i + 1
    if !repo_config_key_applied(scan.applied, key) {
      continue
    }
    let (next, ok) = pc_apply_typed_entry(out, key, entry)
    out = next
    if !ok {
      out = { ..out, valid: false, }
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
pub fn[FS : FileSystem] load_project_config(fs : FS) -> RepoConfig {
  load_project_config_at(fs, PROJECT_CONFIG_PATH)
}

///|
fn[FS : FileSystem] merge_ca_bundle_with_system(
  fs : FS,
  custom_path : String,
  io : Stdio,
) -> String {
  let custom = match fs.read_file(custom_path) {
    Ok(content) => content
    Err(_) => return custom_path
  }
  if custom.trim().length() == 0 {
    return custom_path
  }
  let candidates : Array[String] = []
  match @env.get_env_var("SSL_CERT_FILE") {
    Some(path) =>
      if path.trim().length() > 0 {
        candidates.push(path.trim().to_owned())
      }
    None => ()
  }
  for
    path in [
      "/etc/ssl/certs/ca-certificates.crt", "/etc/pki/tls/certs/ca-bundle.crt", "/etc/ssl/ca-bundle.pem",
      "/etc/ssl/cert.pem", "/usr/local/etc/openssl/cert.pem", "/opt/homebrew/etc/openssl@3/cert.pem",
    ] {
    let mut seen = false
    for existing in candidates {
      if existing == path {
        seen = true
      }
    }
    if !seen {
      candidates.push(path)
    }
  }
  let mut system_text = ""
  for path in candidates {
    match fs.read_file(path) {
      Ok(content) =>
        if content.contains("BEGIN CERTIFICATE") {
          system_text = content
          break
        }
      Err(_) => ()
    }
  }
  if system_text.length() == 0 {
    return custom_path
  }
  let merged = system_text + "\n" + custom
  let mut temp_dir = env_first_nonempty(["TEMP", "TMP", "TMPDIR"])
  if temp_dir.length() == 0 {
    temp_dir = "/tmp"
  }
  let normalized_dir = temp_dir.replace_all(old="\\", new="/")
  let hash = @session.page_content_digest(merged)
  let target = normalized_dir + "/moonwiki-ca-merged-" + hash + ".pem"
  match fs.write_file(target, merged) {
    Ok(_) => target
    Err(_) => {
      io.err(
        "warning: cannot write merged CA bundle; using the provided --ca-bundle path only",
      )
      custom_path
    }
  }
}

///|
pub fn[FS : FileSystem] warn_repo_config_location(
  fs : FS,
  source : String,
  io : Stdio,
) -> Unit {
  if source.length() == 0 || source.contains("://") || source.has_prefix("git@") {
    return
  }
  let normalized = source.replace_all(old="\\", new="/")
  let mut root = normalized
  while root.length() > 1 && root.at(root.length() - 1) == '/' {
    root = root[:root.length() - 1].to_owned()
  }
  if root == "." || root.length() == 0 {
    return
  }
  let source_config = root + "/" + PROJECT_CONFIG_PATH
  if !fs.exists(source_config) {
    return
  }
  let cwd_present = fs.exists(PROJECT_CONFIG_PATH)
  if cwd_present {
    io.err(
      "warning: config: repository config is read from ./.moonwiki.toml in the current working directory, not from " +
      source_config +
      "; the source-root file is ignored",
    )
  } else {
    io.err(
      "warning: config: found " +
      source_config +
      " but repository config is only read from ./.moonwiki.toml in the current working directory; the source-root file is ignored",
    )
  }
}

///|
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

///|
let filter_exclude_tests_patterns : Array[String] = [
  "tests/**", "test/**", "**/tests/**", "**/test/**", "**/__tests__/**", "**/*_test.mbt",
  "**/*_test.go", "**/*.test.js", "**/*.test.ts", "**/*.test.tsx", "**/*.spec.js",
  "**/*.spec.ts", "**/*.spec.tsx",
]

///|
let filter_exclude_fixtures_patterns : Array[String] = [
  "testdata/**", "**/testdata/**", "fixtures/**", "**/fixtures/**", "**/__fixtures__/**",
]

///|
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
pub fn repo_config_narrows(cfg : RepoConfig) -> Bool {
  if cfg.include_globs.length() > 0 || cfg.exclude_globs.length() > 0 {
    return true
  }
  if cfg.exclude_tests == Some(true) ||
    cfg.exclude_fixtures == Some(true) ||
    cfg.exclude_archives == Some(true) {
    return true
  }
  cfg.max_files > 0 || cfg.max_size_mib > 0
}

///|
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
pub fn report_project_config_warnings(cfg : RepoConfig, io : Stdio) -> Unit {
  for warning in cfg.warnings {
    io.err("warning: config: " + warning)
  }
}

///|
pub const DEFAULT_MAX_FILES : Int32 = 50000

///|
pub const DEFAULT_MAX_BYTES : Int64 = 1_073_741_824L

///|
pub const ALLOW_LARGE_REPO_MAX_FILES : Int32 = 1_000_000

///|
pub const ALLOW_LARGE_REPO_MAX_BYTES : Int32 = 2_147_483_647

///|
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

///|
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

///|
let doctor_token_envs : Array[String] = [
  "OPENAI_API_KEY", "ANTHROPIC_API_KEY", "GEMINI_API_KEY", "AZURE_OPENAI_API_KEY",
  "DEEPSEEK_API_KEY", "MOONWIKI_API_KEY", "GITHUB_TOKEN", "MOONWIKI_TOKEN",
]

///|
fn doctor_platform() -> String {
  match @env.get_env_var("OS") {
    Some(os) => if os == "Windows_NT" { "windows" } else { "posix" }
    None => "posix"
  }
}

///|
fn has_string(items : Array[String], value : String) -> Bool {
  for item in items {
    if item == value {
      return true
    }
  }
  false
}

///|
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
  let user_cfg = load_user_config(fs)
  let token_names : Array[String] = []
  for name in doctor_token_envs {
    pc_push_unique(token_names, name)
  }
  match user_cfg.token_env {
    Some(name) => if name.length() > 0 { pc_push_unique(token_names, name) }
    None => ()
  }
  let token_present : Array[String] = []
  let token_missing : Array[String] = []
  for name in token_names {
    if @env.get_env_var(name) != None {
      token_present.push(name)
    } else {
      token_missing.push(name)
    }
  }
  let moonwiki_dir_existed = fs.exists(".moonwiki")
  let workspace_writable = match fs.mkdir_p(".moonwiki") {
    Ok(_) => {
      if !moonwiki_dir_existed {
        let _ = fs.remove_dir(".moonwiki")
      }
      true
    }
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
