// Command execution: translate a parsed Command into a Session facade call and
// a classified CliOutcome. This layer owns NO business rules -- it only builds
// DTOs from parsed flags (through the @session re-export wall), drives the
// Session facade, and formats human-readable output. Exit-code translation is
// delegated to exit_codes.mbt (the sole owner of that mapping).

///|
/// Output sink abstraction so the command runner is testable: main wires the
/// real stdout/stderr, tests capture into arrays. In --json mode (M2) `out`
/// carries ONLY NDJSON lines; `err` carries every diagnostic; `status` carries
/// the human progress milestone lines (plan §2.3: a third channel so progress
/// lines can never pollute the "stderr carries only warnings/errors" AC
/// assertions). In production `err` and `status` both go to stderr with
/// different semantics; tests capture them separately.
pub struct Stdio {
  out : (String) -> Unit
  err : (String) -> Unit
  status : (String) -> Unit
}

///|
fn Stdio::out(self : Stdio, s : String) -> Unit {
  (self.out)(s)
}

///|
fn Stdio::err(self : Stdio, s : String) -> Unit {
  (self.err)(s)
}

///|
fn Stdio::status(self : Stdio, s : String) -> Unit {
  (self.status)(s)
}

///|
/// Flush libc stdout (native stub). `println` is block-buffered when stdout is
/// a pipe or file; flushing after each line keeps `--json` NDJSON progress
/// events streaming to consumers such as the VS Code client.
extern "c" fn mw_cli_flush_stdout() -> Unit = "moonwiki_cli_flush_stdout"

///|
/// Build a `Stdio` whose `out` writer flushes after every line. Tests inject a
/// recording flush so the per-line flush wiring is covered without touching the
/// process stdout.
pub fn stdio_with_flush(
  out : (String) -> Unit,
  err : (String) -> Unit,
  status : (String) -> Unit,
  flush : () -> Unit,
) -> Stdio {
  Stdio::{
    out: fn(s : String) {
      out(s)
      flush()
    },
    err,
    status,
  }
}

///|
pub fn real_stdio() -> Stdio {
  stdio_with_flush(
    fn(s : String) { println(s) },
    fn(s : String) { eprintln(s) },
    fn(s : String) { eprintln(s) },
    mw_cli_flush_stdout,
  )
}

///|
/// Capture sink for L0 tests: returns the Stdio plus the two backing arrays so
/// tests can read what was written. (Blackbox tests of an executable package
/// cannot construct Stdio / flags directly, so these builders expose them.)
/// The human progress status lines are swallowed here so the historical AC
/// assertions ("stderr carries exactly one warning") stay intact; tests of the
/// status channel itself use [capturing_stdio_with_status].
pub fn capturing_stdio() -> (Stdio, Array[String], Array[String]) {
  let out : Array[String] = []
  let err : Array[String] = []
  let io = Stdio::{
    out: fn(s : String) { out.push(s) },
    err: fn(s : String) { err.push(s) },
    status: fn(_s : String) { () },
  }
  (io, out, err)
}

///|
/// Capture sink with an independent status channel (plan SF-01): tests of the
/// human progress renderer assert `status` separately from `err`, so a
/// progress line can never be mistaken for a warning.
pub fn capturing_stdio_with_status() -> (
  Stdio,
  Array[String],
  Array[String],
  Array[String],
) {
  let out : Array[String] = []
  let err : Array[String] = []
  let status : Array[String] = []
  let io = Stdio::{
    out: fn(s : String) { out.push(s) },
    err: fn(s : String) { err.push(s) },
    status: fn(s : String) { status.push(s) },
  }
  (io, out, err, status)
}

///|
/// Offline-safe generate flags: dry-run (no file writes, no model call) against
/// a local source. Used by L0 e2e tests.
pub fn dry_generate_flags(source : String) -> GenerateFlags {
  GenerateFlags::{
    source: Some(source),
    out: "wiki",
    lang: "en",
    dry_run: true,
    model: "model-x",
    provider: "provider-x",
    token_env: "",
    token_env_explicit: false,
    source_token_env: "",
    base_url: "",
    proxy: "",
    no_proxy: false,
    ca_bundle: "",
    timeout_ms: None,
    concurrency: None,
    api_version: "",
    deployment: "",
    json: false,
    verbose: false,
    no_progress: false,
    allow_partial: false,
    force: false,
    no_cache: false,
    single_file: false,
    embed: false,
    index_dir: ".moonwiki/index",
    subdir: "",
    branch: "",
    tag: "",
    commit_ref: "",
    max_pages: None,
    max_tokens: None,
    max_output_tokens: None,
    reasoning_effort: "",
    strict_quality: false,
    planning: "deterministic",
    generator: "llm",
    replan: false,
    min_source_citation_ratio: None,
    thin_max_files: None,
    thin_max_bytes: None,
    max_cost: None,
    scope: None,
    source_links: None,
    source_base: None,
    output_format: "json",
    include_globs: [],
    exclude_globs: [],
    packages: [],
    exclude_packages: [],
    allow_large_repo: false,
    lang_set: false,
    out_set: false,
    cfg_include: [],
    cfg_exclude: [],
    cfg_max_files: 0,
    cfg_max_size_bytes: 0,
    cfg_max_pages: None,
    cfg_max_deep_packages: None,
    cfg_require_citations: None,
    cfg_require_mermaid_check: None,
    cfg_coverage_warn_below: None,
    cfg_min_source_citation_ratio: None,
    cfg_thin_max_files: None,
    cfg_thin_max_bytes: None,
    cfg_model_max_output_tokens: None,
    cfg_model_response_timeout_ms: None,
    price_per_1k: None,
  }
}

///|
/// Generate flags with no source -- triggers the arg-error path (exit 2).
pub fn no_source_generate_flags() -> GenerateFlags {
  GenerateFlags::{ ..dry_generate_flags("/tmp/repo"), source: None, }
}

///|
/// Offline-safe update flags (dry-run).
pub fn dry_update_flags(source : String) -> UpdateFlags {
  UpdateFlags::{
    source: Some(source),
    snapshot: None,
    lang: "en",
    dry_run: true,
    model: "model-x",
    provider: "provider-x",
    token_env: "",
    token_env_explicit: false,
    source_token_env: "",
    base_url: "",
    proxy: "",
    no_proxy: false,
    ca_bundle: "",
    timeout_ms: None,
    concurrency: None,
    api_version: "",
    deployment: "",
    json: false,
    verbose: false,
    no_progress: false,
    allow_partial: false,
    force: false,
    no_cache: false,
    subdir: "",
    branch: "",
    tag: "",
    commit_ref: "",
    max_tokens: None,
    max_output_tokens: None,
    reasoning_effort: "",
    strict_quality: false,
    planning: "deterministic",
    generator: "llm",
    replan: false,
    min_source_citation_ratio: None,
    thin_max_files: None,
    thin_max_bytes: None,
    max_cost: None,
    scope: None,
    source_links: None,
    source_base: None,
    output_format: "json",
    lang_set: false,
    packages: [],
    exclude_packages: [],
    allow_large_repo: false,
    cfg_include: [],
    cfg_exclude: [],
    cfg_max_files: 0,
    cfg_max_size_bytes: 0,
    cfg_max_pages: None,
    cfg_max_deep_packages: None,
    cfg_require_citations: None,
    cfg_require_mermaid_check: None,
    cfg_coverage_warn_below: None,
    cfg_min_source_citation_ratio: None,
    cfg_thin_max_files: None,
    cfg_thin_max_bytes: None,
    cfg_model_max_output_tokens: None,
    cfg_model_response_timeout_ms: None,
    price_per_1k: None,
  }
}

///|
const CLI_VERSION : String = "0.3.0"

///|
/// Deterministic `generated_at` placeholder for every artifact this build
/// renders. The product does not read a clock (reproducible bytes are a v0.1
/// requirement); `report.json` therefore records this fixed value instead of a
/// real timestamp. Documented as a known deviation in the README and
/// `docs/project-status.md`.
const DETERMINISTIC_GENERATED_AT : String = "1970-01-01T00:00:00Z"

///|
fn make_control() -> @session.RunControl[
  @spi.RecordingProgressSink,
  @spi.FakeCancellationToken,
] {
  @session.RunControl::make(
    @spi.RecordingProgressSink::make(),
    @spi.FakeCancellationToken::make(),
  )
}

///|
/// Public test builder for the default (non-json) progress control. Blackbox
/// tests of the executable package cannot construct RunControl directly, so
/// they obtain one through this builder.
pub fn default_control() -> @session.RunControl[
  @spi.RecordingProgressSink,
  @spi.FakeCancellationToken,
] {
  make_control()
}

///|
fn is_remote(root : String) -> Bool {
  root.has_prefix("http://") ||
  root.has_prefix("https://") ||
  root.has_prefix("git@") ||
  root.has_prefix("ssh://")
}

///|
/// `Some(value)` for a non-empty flag value, `None` otherwise.
fn non_empty(value : String) -> String? {
  if value.length() == 0 {
    None
  } else {
    Some(value)
  }
}

///|
fn build_source(
  root : String,
  subdir : String,
) -> Result[@spi.Source, CliOutcome] {
  build_source_spec(root, subdir, "", "", "")
}

///|
/// Build the `Source` value object, applying the `--branch` / `--tag` /
/// `--commit` selectors to a remote source. A local directory ignores those
/// selectors (the worktree is the snapshot; the git adapter resolves it).
fn build_source_spec(
  root : String,
  subdir : String,
  branch : String,
  tag : String,
  commit_ref : String,
) -> Result[@spi.Source, CliOutcome] {
  if is_remote(root) {
    match
      @spi.Source::make_git(
        root,
        non_empty(branch),
        non_empty(tag),
        non_empty(commit_ref),
        subdir,
      ) {
      Ok(s) => Ok(s)
      Err(e) =>
        Err(
          SessionFailed(
            @session.SessionError::UseCase(@session.UseCaseError::Spi(e)),
          ),
        )
    }
  } else {
    match @session.make_local_source(root, subdir) {
      Ok(s) => Ok(s)
      Err(e) => Err(SessionFailed(e))
    }
  }
}

///|
/// Default inventory policy (product-spec §6.5 defaults: 50 000 files, 1 GiB).
/// Zero-model commands (index / search / validate) use the built-in defaults:
/// the repository config may narrow them only for the generation commands, and
/// the narrowing is applied through the generate flags (see below).
fn build_inventory_policy() -> Result[@spi.InventoryPolicy, CliOutcome] {
  build_policy_value([], [], 50000, 1_073_741_824)
}

///|
/// Inventory policy for read-only commands (validate/search/index rebuild):
/// load the untrusted repository `.moonwiki.toml` through the injected file
/// system and apply its trust-filtered narrowing (include/exclude, semantic
/// filters, max files/bytes), exactly like generate/update. The repository may
/// only narrow the built-in defaults; CLI work is zero-model.
fn[FS : FileSystem] build_repo_inventory_policy(
  fs : FS,
  io : Stdio,
) -> Result[@spi.InventoryPolicy, CliOutcome] {
  let cfg = load_project_config(fs)
  report_project_config_warnings(cfg, io)
  let (includes, excludes, max_files_raw, max_bytes_raw) = repo_config_inventory_parts(
    cfg,
  )
  let (max_files, max_bytes) = clamp_inventory_flags(
    max_files_raw, max_bytes_raw, io,
  )
  build_policy_value(includes, excludes, max_files, max_bytes)
}

///|
fn cli_push_unique(items : Array[String], value : String) -> Unit {
  for item in items {
    if item == value {
      return
    }
  }
  items.push(value)
}

///|
/// Inventory policy for a generate/update run: the trust-filtered, clamped
/// repository-config narrowing is applied on top of the built-in defaults
/// (architecture §9.1: a repository may narrow, never widen).
fn build_generate_inventory_policy(
  f : GenerateFlags,
) -> Result[@spi.InventoryPolicy, CliOutcome] {
  let max_files = if f.cfg_max_files > 0 { f.cfg_max_files } else { 50000 }
  // The frozen @spi.InventoryPolicy carries Int32 byte limits; the resolved
  // value was already clamped to the built-in 1 GiB default, so it fits.
  let max_bytes = if f.cfg_max_size_bytes > 0 {
    f.cfg_max_size_bytes
  } else {
    1_073_741_824
  }
  // CLI `--include` / `--exclude` are trusted explicit values (architecture
  // §9.1): they may widen the default include set, unlike repository config.
  // ADR-014 P-27: repository-config semantic filter globs already flow into
  // `cfg_exclude` from the apply step; merging is deduplicated in stable order.
  let includes : Array[String] = []
  for pattern in f.cfg_include {
    cli_push_unique(includes, pattern)
  }
  for pattern in f.include_globs {
    cli_push_unique(includes, pattern)
  }
  let excludes : Array[String] = []
  for pattern in f.cfg_exclude {
    cli_push_unique(excludes, pattern)
  }
  for pattern in f.exclude_globs {
    cli_push_unique(excludes, pattern)
  }
  build_policy_value(includes, excludes, max_files, max_bytes)
}

///|
/// Test-only: expose the effective inventory policy built from generate flags
/// (the real production policy construction, ADR-014 P-27 assertions).
pub fn build_generate_inventory_policy_fake(
  f : GenerateFlags,
) -> Result[@spi.InventoryPolicy, CliOutcome] {
  build_generate_inventory_policy(f)
}

///|
/// Test-only: expose the effective inventory policy built from update flags
/// (update shares the generate policy construction).
pub fn build_update_inventory_policy_fake(
  f : UpdateFlags,
) -> Result[@spi.InventoryPolicy, CliOutcome] {
  build_generate_inventory_policy(generate_flags_of_update(f))
}

///|
/// Build an InventoryPolicy value and map its error into the CLI outcome.
fn build_policy_value(
  include_globs : Array[String],
  exclude_globs : Array[String],
  max_files : Int32,
  max_size_bytes : Int32,
) -> Result[@spi.InventoryPolicy, CliOutcome] {
  match
    @spi.InventoryPolicy::make(
      include_globs, exclude_globs, max_files, max_size_bytes,
    ) {
    Ok(p) => Ok(p)
    Err(e) =>
      Err(
        SessionFailed(
          @session.SessionError::UseCase(@session.UseCaseError::Spi(e)),
        ),
      )
  }
}

///|
fn resolve_model(flag : String) -> String {
  // No implicit default model (product-spec 搂10.1): an absent --model stays
  // empty and is rejected only when a real model call is about to be made.
  flag
}

///|
fn resolve_provider(flag : String) -> String {
  if flag.length() > 0 {
    flag
  } else {
    "openai-compatible"
  }
}

///|
/// Parse a decimal Int64 (no sign); Err on empty / non-digit.
fn parse_int64(s : String) -> Result[Int64, String] {
  if s.length() == 0 {
    return Err("expected an integer")
  }
  let mut n : Int64 = 0L
  for c in s {
    if c < '0' || c > '9' {
      return Err("expected an integer, got " + s)
    }
    n = n * 10L + (c.to_int() - '0'.to_int()).to_int64()
  }
  Ok(n)
}

///|
/// Parse a non-negative USD amount into integer cents (`3.5` -> 350).
fn parse_usd_cents(s : String) -> Result[Int64, String] {
  if s.length() == 0 {
    return Err("expected a USD amount")
  }
  let mut whole : Int64 = 0L
  let mut frac : Int64 = 0L
  let mut frac_digits = 0
  let mut seen_dot = false
  for c in s {
    if c == '.' && !seen_dot {
      seen_dot = true
    } else if c >= '0' && c <= '9' {
      if seen_dot {
        if frac_digits < 2 {
          frac = frac * 10L + (c.to_int() - '0'.to_int()).to_int64()
          frac_digits = frac_digits + 1
        }
      } else {
        whole = whole * 10L + (c.to_int() - '0'.to_int()).to_int64()
      }
    } else {
      return Err("expected a USD amount, got " + s)
    }
  }
  let cents = if frac_digits == 1 {
    whole * 100L + frac * 10L
  } else {
    whole * 100L + frac
  }
  Ok(cents)
}

///|
fn build_generate_options(
  f : GenerateFlags,
  run_id : String,
  generated_at : String,
) -> Result[@session.GenerateOptions, CliOutcome] {
  let root = match f.source {
    Some(s) => s
    None => return Err(ArgError("generate requires a source argument"))
  }
  let source = match
    build_source_spec(root, f.subdir, f.branch, f.tag, f.commit_ref) {
    Ok(s) => s
    Err(c) => return Err(c)
  }
  build_generate_options_for_source(f, run_id, generated_at, source)
}

///|
/// Parse a repository-config coverage ratio ("0.9", "1") into a Double in
/// [0, 1]; invalid or absent values fall back to the documented default.
fn parse_coverage_ratio(raw : String?, fallback : Double) -> Double {
  match raw {
    None => fallback
    Some(text) => {
      let s = text.trim().to_owned()
      if s.length() == 0 {
        return fallback
      }
      let mut whole : Int64 = 0L
      let mut frac : Int64 = 0L
      let mut frac_digits = 0
      let mut scale : Int64 = 1L
      let mut seen_dot = false
      for c in s {
        if c == '.' && !seen_dot {
          seen_dot = true
        } else if c >= '0' && c <= '9' {
          let d = (c.to_int() - '0'.to_int()).to_int64()
          if seen_dot {
            if frac_digits < 6 {
              frac = frac * 10L + d
              scale = scale * 10L
              frac_digits = frac_digits + 1
            }
          } else {
            whole = whole * 10L + d
          }
        } else {
          return fallback
        }
      }
      let value = whole.to_double() + frac.to_double() / scale.to_double()
      if value < 0.0 || value > 1.0 {
        fallback
      } else {
        value
      }
    }
  }
}

///|
/// Resolve the ADR-017 source-citation gate threshold in basis points.
/// An explicit CLI `--min-source-citation-ratio` wins over the repository
/// `quality.min_source_citation_ratio`; absent defaults to 6000 (60%) and `0`
/// explicitly disables the gate. Invalid CLI values are argument errors
/// (exit 2); invalid repository values were already rejected/ignored by the
/// config layer and fall back to the default.
fn resolve_min_source_citation_ratio_bps(
  f : GenerateFlags,
) -> Result[Int32, String] {
  match f.min_source_citation_ratio {
    Some(raw) =>
      match @session.parse_citation_ratio_bps(raw) {
        Some(bps) => Ok(bps)
        None =>
          Err(
            "--min-source-citation-ratio must be a ratio in [0, 1] (e.g. 0.6; 0 disables the gate)",
          )
      }
    None =>
      match f.cfg_min_source_citation_ratio {
        Some(raw) =>
          match @session.parse_citation_ratio_bps(raw) {
            Some(bps) => Ok(bps)
            None => Ok(6_000)
          }
        None => Ok(6_000)
      }
  }
}

///|
/// Validate and sanitize `--source-base <url>` (ADR-016).
///
/// Requires an absolute http/https URL with a non-empty host, no userinfo
/// credentials (`user:pass@`), no query or fragment (which could carry
/// tokens), and strips trailing `/`. Diagnostics never echo the raw value so a
/// credential embedded by mistake cannot leak to stderr/logs.
fn sanitize_source_base(raw : String) -> Result[String, String] {
  if raw.length() == 0 {
    return Err("invalid --source-base: must be an absolute http(s) URL")
  }
  for c in raw {
    let code = c.to_int()
    if code <= 32 ||
      code == 127 ||
      c == '<' ||
      c == '>' ||
      c == '"' ||
      c == '\'' ||
      c == '`' ||
      c == '\\' {
      return Err(
        "invalid --source-base: must be a single printable absolute http(s) URL",
      )
    }
  }
  if raw.contains_char('?') || raw.contains_char('#') {
    return Err(
      "invalid --source-base: query strings and fragments are not allowed",
    )
  }
  let lowered = raw.to_lower()
  let rest = if lowered.has_prefix("https://") {
    raw[8:raw.length()].to_owned()
  } else if lowered.has_prefix("http://") {
    raw[7:raw.length()].to_owned()
  } else {
    return Err(
      "invalid --source-base: must be an absolute http(s) URL (for example https://host/org/repo)",
    )
  }
  let mut authority_end = 0
  while authority_end < rest.length() {
    let c = rest.at(authority_end)
    if c == '/' {
      break
    }
    if c == '@' {
      return Err(
        "invalid --source-base: credentials (userinfo) are not allowed; supply them out of band",
      )
    }
    authority_end = authority_end + 1
  }
  if authority_end == 0 {
    return Err("invalid --source-base: the URL has no host")
  }
  let mut trimmed = raw
  while trimmed.length() > 0 && trimmed.at(trimmed.length() - 1).to_int() == 47 {
    trimmed = trimmed[:trimmed.length() - 1].to_owned()
  }
  let lowered_trimmed = trimmed.to_lower()
  if lowered_trimmed == "http:" || lowered_trimmed == "https:" {
    return Err("invalid --source-base: the URL has no host")
  }
  Ok(trimmed)
}

///|
/// Apply the M2 budget / scope / source-link flags on top of the base options.
/// The primitive flag strings are converted by the api boundary, never here
/// (the cli must not construct app/core policy values itself).
fn build_generate_options_for_source(
  f : GenerateFlags,
  run_id : String,
  generated_at : String,
  source : @spi.Source,
) -> Result[@session.GenerateOptions, CliOutcome] {
  let policy = match build_generate_inventory_policy(f) {
    Ok(p) => p
    Err(c) => return Err(c)
  }
  let min_source_citation_ratio_bps = match
    resolve_min_source_citation_ratio_bps(f) {
    Ok(value) => value
    Err(message) => return Err(ArgError(message))
  }
  let response_timeout_ms = match effective_generate_timeout_ms(f) {
    Ok(value) => value
    Err(message) => return Err(ArgError(message))
  }
  let concurrency = match resolve_concurrency_flag(f.concurrency) {
    Ok(value) => value
    Err(message) => return Err(ArgError(message))
  }
  let base = @session.GenerateOptions::default(
    run_id,
    source,
    policy,
    resolve_model(f.model),
    resolve_provider(f.provider),
    f.lang,
    generated_at,
  )
  let mut opts = @session.GenerateOptions::{
    ..base,
    dry_run: f.dry_run,
    strict_quality: f.strict_quality,
    min_source_citation_ratio_bps,
    response_timeout_ms,
    concurrency,
    tool_version: "moonwiki " + CLI_VERSION,
    max_deep_packages: match f.cfg_max_deep_packages {
      Some(v) => if v > 0 { v } else { 8 }
      None => 8
    },
    output_dir_depth: if validate_path_depth(f.out) > 0 {
      validate_path_depth(f.out)
    } else {
      1
    },
    require_citations: match f.cfg_require_citations {
      Some(v) => v
      None => true
    },
    require_mermaid_check: match f.cfg_require_mermaid_check {
      Some(v) => v
      None => true
    },
    coverage_warn_below: parse_coverage_ratio(f.cfg_coverage_warn_below, 0.9),
  }
  // ADR-023 planning mode (default deterministic; llm is opt-in).
  match f.planning {
    "deterministic" | "llm" => ()
    _ =>
      return Err(
        ArgError("--planning must be deterministic or llm, got: " + f.planning),
      )
  }
  match @session.with_planning(opts, f.planning) {
    Ok(o) => opts = o
    Err(e) => return Err(SessionFailed(e))
  }
  // ADR-033 Phase 3 generator mode (default llm keeps every existing path).
  match f.generator {
    "llm" | "hybrid" | "deterministic" => ()
    _ =>
      return Err(
        ArgError(
          "--generator must be llm, hybrid or deterministic, got: " +
          f.generator,
        ),
      )
  }
  match @session.with_generator(opts, f.generator) {
    Ok(o) => opts = o
    Err(e) => return Err(SessionFailed(e))
  }
  if f.generator == "deterministic" {
    opts = { ..opts, model_name: "deterministic", provider: "deterministic", }
  }
  // Hard caps (product-spec §6.2/§6.5/§10.2):
  //   * --max-tokens is always available and does not depend on a price table;
  //   * --max-cost requires a user-maintained price table. The table is loaded
  //     by the assembly layer into the flags (f.price_per_1k); when it is absent
  //     the cost cap is refused deterministically (exit 2) with an actionable
  //     "run mw config pricing init" hint instead of being silently ignored.
  let mut max_tokens : Int64 = 0L
  let mut max_cost_cents : Int64 = 0L
  let mut price_per_1k : Double = 0.0
  match f.max_tokens {
    Some(raw) =>
      match parse_int64(raw) {
        Ok(tokens) => max_tokens = tokens
        Err(e) => return Err(ArgError("--max-tokens " + e))
      }
    None => ()
  }
  match f.price_per_1k {
    Some(price) => price_per_1k = price
    None => ()
  }
  match f.max_cost {
    Some(raw) =>
      match parse_usd_cents(raw) {
        Ok(cents) =>
          if cents <= 0L {
            return Err(ArgError("--max-cost must be a positive USD amount"))
          } else {
            match f.price_per_1k {
              Some(_) => max_cost_cents = cents
              None =>
                return Err(
                  ArgError(
                    "--max-cost requires a user price table row for model '" +
                    resolve_model(f.model) +
                    "': run mw config pricing init, then mw config pricing set <model> <input_usd_per_million> <output_usd_per_million> (or use --max-tokens)",
                  ),
                )
            }
          }
        Err(e) => return Err(ArgError("--max-cost " + e))
      }
    None => ()
  }
  opts = @session.with_cost_budget(
    opts, max_tokens, max_cost_cents, price_per_1k,
  )
  // Page-count cap: `--max-pages` wins over `project.max_pages`; "auto" (or no
  // value) keeps the automatic policy, and core:plan clamps everything to the
  // 30-page hard cap.
  match requested_max_pages(f) {
    Ok(cap) => opts = @session.with_max_pages(opts, cap)
    Err(message) => return Err(ArgError(message))
  }
  // Thin-package thresholds (ADR-013): CLI flags win over repository config;
  // absent/0 keeps the built-in defaults (1 file / 4096 bytes). Out-of-range
  // values are argument errors (exit 2).
  let thin_max_files = match resolve_thin_max_files(f) {
    Ok(value) => value
    Err(message) => return Err(ArgError(message))
  }
  let thin_max_bytes = match resolve_thin_max_bytes(f) {
    Ok(value) => value
    Err(message) => return Err(ArgError(message))
  }
  opts = @session.with_thin_thresholds(opts, thin_max_files, thin_max_bytes)
  // Per-page output budget override (ADR-012 §A). 0/absent keeps the
  // deterministic DocKind+evidence derivation; explicit values must be
  // positive and at most the documented hard upper bound.
  match f.max_output_tokens {
    Some(raw) =>
      match parse_int64(raw) {
        Ok(tokens) =>
          if tokens <= 0L || tokens > 16_384L {
            return Err(ArgError("--max-output-tokens must be in [1, 16384]"))
          } else {
            opts = @session.with_max_output_tokens(opts, tokens.to_int())
          }
        Err(e) => return Err(ArgError("--max-output-tokens " + e))
      }
    None => ()
  }
  // Force include / exclude package filters compose on top of --scope.
  opts = @session.with_package_filters(opts, f.packages, f.exclude_packages)
  match f.scope {
    Some(spec) => {
      // product-spec §5.6: --scope all needs the explicit large-repo opt-in.
      match @session.scope_all_requires_allow_large(spec, f.allow_large_repo) {
        Some(message) => return Err(ArgError(message))
        None => ()
      }
      match @session.with_scope(opts, spec) {
        Ok(o) => opts = o
        Err(e) => return Err(SessionFailed(e))
      }
    }
    None => ()
  }
  // ADR-016: `--source-base` is an explicit trusted parameter for
  // `--source-links remote`; a missing base or a non-remote combination fails
  // before any model call (exit 2).
  let source_base = match f.source_base {
    Some(raw) =>
      match sanitize_source_base(raw) {
        Ok(base) => Some(base)
        Err(message) => return Err(ArgError(message))
      }
    None => None
  }
  match f.source_links {
    Some(spec) =>
      if spec == "remote" {
        match source_base {
          Some(base) =>
            match @session.with_source_links(opts, spec, None, Some(base)) {
              Ok(o) => opts = o
              Err(e) => return Err(SessionFailed(e))
            }
          None =>
            return Err(
              ArgError(
                "--source-links remote requires --source-base <absolute http(s) URL> (credential-free)",
              ),
            )
        }
      } else {
        if source_base != None {
          return Err(
            ArgError("--source-base is only valid with --source-links remote"),
          )
        }
        match @session.with_source_links(opts, spec, None, None) {
          Ok(o) => opts = o
          Err(e) => return Err(SessionFailed(e))
        }
      }
    None =>
      if source_base != None {
        return Err(
          ArgError("--source-base is only valid with --source-links remote"),
        )
      }
  }
  match @session.with_output_format(opts, f.output_format) {
    Ok(o) => opts = o
    Err(e) => return Err(ArgError(e.message()))
  }
  Ok(opts)
}

///|
/// Resolve the requested page cap from `--max-pages` (CLI wins) and
/// `project.max_pages`. `Ok(0)` means "auto"; an invalid value is an
/// argument error (exit 2).
fn requested_max_pages(f : GenerateFlags) -> Result[Int32, String] {
  let raw = match f.max_pages {
    Some(value) => Some(value)
    None => f.cfg_max_pages
  }
  match raw {
    None => Ok(0)
    Some(text) =>
      if text == "auto" {
        Ok(0)
      } else {
        match parse_int32(text) {
          Ok(n) =>
            if n > 0 {
              Ok(n)
            } else {
              Err(
                "--max-pages / project.max_pages must be 'auto' or a positive integer",
              )
            }
          Err(_) =>
            Err(
              "--max-pages / project.max_pages must be 'auto' or a positive integer",
            )
        }
      }
  }
}

///|
/// Resolve the thin-package max-files threshold (ADR-013): CLI wins over the
/// repository config; absent keeps `0` (= built-in default 1). Valid range
/// `0..=8`; anything else is an argument error (exit 2).
fn resolve_thin_max_files(f : GenerateFlags) -> Result[Int32, String] {
  match f.thin_max_files {
    Some(raw) =>
      match parse_int64(raw) {
        Ok(value) =>
          if value < 0L || value > 8L {
            Err("--thin-max-files must be an integer in [0, 8]")
          } else {
            Ok(value.to_int())
          }
        Err(_) => Err("--thin-max-files must be an integer in [0, 8]")
      }
    None =>
      match f.cfg_thin_max_files {
        Some(value) =>
          if value < 0 || value > 8 {
            Err("planner.thin_max_files must be an integer in [0, 8]")
          } else {
            Ok(value)
          }
        None => Ok(0)
      }
  }
}

///|
/// Resolve the thin-package max-bytes threshold (ADR-013): CLI wins over the
/// repository config; absent keeps `0` (= built-in default 4096). Valid range
/// `4096..=65536`; anything else is an argument error (exit 2).
fn resolve_thin_max_bytes(f : GenerateFlags) -> Result[Int64, String] {
  match f.thin_max_bytes {
    Some(raw) =>
      match parse_int64(raw) {
        Ok(value) =>
          if value < 4096L || value > 65_536L {
            Err("--thin-max-bytes must be an integer in [4096, 65536]")
          } else {
            Ok(value)
          }
        Err(_) => Err("--thin-max-bytes must be an integer in [4096, 65536]")
      }
    None =>
      match f.cfg_thin_max_bytes {
        Some(value) =>
          if value < 4096L || value > 65_536L {
            Err("planner.thin_max_bytes must be an integer in [4096, 65536]")
          } else {
            Ok(value)
          }
        None => Ok(0L)
      }
  }
}

///|
/// Print the deterministic warnings that belong to the entry layer before a
/// run starts: a clamped page cap. `--scope changed` is no longer degraded to
/// `auto` (ADR-015): it routes to the real incremental engine and its state
/// gate reports errors instead of a degradation warning.
fn warn_page_cap_and_scope(f : GenerateFlags, io : Stdio) -> Unit {
  match requested_max_pages(f) {
    Ok(cap) =>
      if cap > @session.PAGE_HARD_CAP {
        io.err(
          "warning: requested max pages " +
          cap.to_string() +
          " is clamped to the hard cap " +
          @session.PAGE_HARD_CAP.to_string() +
          " (product-spec 5.2)",
        )
      }
    Err(_) => ()
  }
}

///|
/// Print the filtered warnings through the single stderr emitter (plan SF-04:
/// every terminal path prints each actionable warning exactly once; sensitive
/// finding lines are InternalOnly and never reach the terminal).
fn print_warnings(warnings : Array[String], verbose : Bool, io : Stdio) -> Unit {
  emit_warnings(warnings, verbose, io)
}

///|
/// The one-line next-step hint appended to a terminal summary (plan G3).
/// Empty string when there is nothing actionable to add.
fn generate_next_hint(
  dry_run : Bool,
  accepted : Int32,
  failed : Int32,
  output_dir : String,
) -> String {
  if dry_run {
    return "next: re-run without --dry-run to write files"
  }
  if failed > 0 {
    return "next: inspect " +
      output_dir +
      "/report.json for failed page reasons"
  }
  if accepted > 0 {
    return "next: open " + output_dir + "/SUMMARY.md"
  }
  ""
}

///|
/// Human terminal summary for a generate run. Old stdout keys are preserved
/// verbatim (scripts parse `key: value`); the additive `elapsed` /
/// `output` / `next` lines come from the presentation clock only and are
/// never written into artifacts. Warnings are NOT printed here: the caller
/// emits them exactly once through [print_warnings].
fn print_generate_summary(
  report : @session.GenerateReport,
  io : Stdio,
  elapsed_ms : Int64?,
  output_dir : String,
  dry_run : Bool,
) -> Unit {
  let mut acc : Int32 = 0
  for p in report.pages {
    if p.success {
      acc = acc + 1
    }
  }
  let fail = report.pages.length() - acc
  io.out("run_id: " + report.run_id)
  io.out(
    "pages: " + acc.to_string() + " accepted, " + fail.to_string() + " failed",
  )
  io.out("chunks_built: " + report.chunks_built.to_string())
  io.out("partial: " + report.partial.to_string())
  if report.committed_tokens > 0L {
    io.out(
      "tokens: " +
      report.committed_tokens.to_string() +
      " cost_cents: " +
      report.committed_cost_cents.to_string(),
    )
  }
  match elapsed_ms {
    Some(ms) => io.out("elapsed: " + format_elapsed(ms))
    None => ()
  }
  io.out("output: " + output_dir)
  let hint = generate_next_hint(dry_run, acc, fail, output_dir)
  if hint.length() > 0 {
    io.out(hint)
  }
}

///|
/// Human terminal summary for the legacy update run (same additive rules as
/// [print_generate_summary]; warnings are emitted by the caller exactly once).
fn print_update_summary(
  report : @session.UpdateReport,
  io : Stdio,
  elapsed_ms : Int64?,
  output_dir : String,
  dry_run : Bool,
) -> Unit {
  let mut acc : Int32 = 0
  for p in report.regenerated {
    if p.success {
      acc = acc + 1
    }
  }
  io.out("run_id: " + report.run_id)
  io.out("regenerated: " + acc.to_string() + " succeeded")
  io.out("carried_forward: " + report.carried_forward.to_string())
  io.out("chunks_built: " + report.chunks_built.to_string())
  io.out("partial: " + report.partial.to_string())
  io.out("no_change: " + report.no_change.to_string())
  match elapsed_ms {
    Some(ms) => io.out("elapsed: " + format_elapsed(ms))
    None => ()
  }
  io.out("output: " + output_dir)
  let hint = generate_next_hint(
    dry_run,
    acc + report.carried_forward,
    report.regenerated.length() - acc,
    output_dir,
  )
  if hint.length() > 0 {
    io.out(hint)
  }
}

///|
fn report_outcome(c : CliOutcome, io : Stdio) -> Unit {
  match c {
    ArgError(msg) => io.err("error: " + msg)
    SessionFailed(e) => io.err("error: " + e.message())
    Internal(msg) => io.err("error: internal: " + msg)
    _ => ()
  }
}

///|
/// Drive `generate` against an injected session and progress control. Generic
/// so L0 tests can supply offline fakes AND a capturing progress sink; main
/// supplies the default session via run_generate_defaulted and either the
/// default control or a JsonProgressSink for --json.
///
/// The optional `clock` measures the wall-time `elapsed` line of the terminal
/// summary (presentation only, never persisted). Without a clock the summary
/// keeps the historical shape (no `elapsed` line).
pub fn[
  G : @spi.GitAccess,
  M : @spi.ModelProvider,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
] run_generate_clocked(
  f : GenerateFlags,
  session : @session.Session[G, M, E],
  io : Stdio,
  rc : @session.RunControl[P, C],
  clock : RunClock?,
) -> CliOutcome {
  let started_ms : Int64? = match clock {
    Some(c) => Some((c.now_ms)())
    None => None
  }
  // Startup feedback (plan G1): the first human status line goes out before
  // any blocking I/O (this includes the snapshot stage of a dry run).
  let startup_model = resolve_model(f.model)
  let effective_timeout_ms = match effective_generate_timeout_ms(f) {
    Ok(ms) => ms
    Err(_) => @session.default_response_timeout_ms()
  }
  emit_model_timeout_preflight_warning(startup_model, effective_timeout_ms, io)
  if !f.json && !f.no_progress {
    match f.source {
      Some(root) => {
        let elapsed_part = match started_ms {
          Some(started) =>
            match clock {
              Some(c) =>
                " (elapsed " + format_elapsed((c.now_ms)() - started) + ")"
              None => ""
            }
          None => ""
        }
        io.status(
          "mw generate: starting (source=" +
          display_source(root) +
          ", out=" +
          f.out +
          ", model=" +
          startup_model +
          ", " +
          model_timeout_status_fields(startup_model, effective_timeout_ms) +
          ", run_id=moonwiki-cli)" +
          elapsed_part,
        )
      }
      None => ()
    }
  }
  warn_page_cap_and_scope(f, io)
  let opts = match
    build_generate_options(f, "moonwiki-cli", DETERMINISTIC_GENERATED_AT) {
    Ok(o) => o
    Err(c) => {
      report_outcome(c, io)
      return c
    }
  }
  match session.generate(opts, rc) {
    Ok(report) => {
      let outcome = classify_generate_outcome_with_policy(
        report.partial,
        report.warnings,
        report.plan.pages.length(),
        report.plan.included_count,
        f.allow_partial,
        requested_max_pages(f) is Ok(0),
        f.dry_run,
      )
      // Warnings are filtered ONCE here: the terminal and the JSON
      // run_finished carry the same actionable list; the exit-code
      // classification above always saw the raw list (red line, plan §10.3).
      let visible = visible_warnings(report.warnings, f.verbose)
      let elapsed_ms : Int64? = match (clock, started_ms) {
        (Some(c), Some(started)) => Some((c.now_ms)() - started)
        _ => None
      }
      if f.json {
        let mut accepted : Int32 = 0
        let mut failed : Int32 = 0
        for p in report.pages {
          if p.success {
            accepted = accepted + 1
          } else {
            failed = failed + 1
          }
        }
        io.out(
          generate_finished_json_with_scope(
            report.run_id,
            "generate",
            exit_code_of(outcome),
            accepted,
            failed,
            report.chunks_built,
            report.partial,
            report.committed_tokens,
            report.committed_cost_cents,
            report.plan.pages.length(),
            report.plan.included_count,
            visible,
            @session.plan_scope_contracted(report.plan),
            @session.plan_listed_packages(report.plan),
          ),
        )
      } else {
        print_generate_summary(report, io, elapsed_ms, f.out, f.dry_run)
      }
      print_warnings(report.warnings, f.verbose, io)
      if f.verbose {
        emit_sensitive_verbose_line(
          @session.generate_sensitive_scan(report),
          io,
        )
      }
      outcome
    }
    Err(e) => {
      io.err("error: " + e.message())
      SessionFailed(e)
    }
  }
}

///|
/// [`run_generate_clocked`] without a presentation clock (offline test shape;
/// the summary omits the `elapsed` line).
pub fn[
  G : @spi.GitAccess,
  M : @spi.ModelProvider,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
] run_generate(
  f : GenerateFlags,
  session : @session.Session[G, M, E],
  io : Stdio,
  rc : @session.RunControl[P, C],
) -> CliOutcome {
  run_generate_clocked(f, session, io, rc, None)
}

///|
/// Drive `update`. The frozen v2 contract exposes no previous-state loader, so
/// the baseline snapshot is obtained from a zero-model `rebuild_index` over the
/// same source; true incremental update from persisted state is a documented
/// deviation pending a contract addition (report.md).
pub fn[
  G : @spi.GitAccess,
  M : @spi.ModelProvider,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
] run_update_clocked(
  f : UpdateFlags,
  session : @session.Session[G, M, E],
  io : Stdio,
  rc : @session.RunControl[P, C],
  clock : RunClock?,
) -> CliOutcome {
  let started_ms : Int64? = match clock {
    Some(c) => Some((c.now_ms)())
    None => None
  }
  let update_startup_model = resolve_model(f.model)
  let update_timeout_ms = match effective_update_timeout_ms(f) {
    Ok(ms) => ms
    Err(_) => @session.default_response_timeout_ms()
  }
  emit_model_timeout_preflight_warning(
    update_startup_model, update_timeout_ms, io,
  )
  warn_page_cap_and_scope(generate_flags_of_update(f), io)
  let base = match
    build_generate_options(
      generate_flags_of_update(f),
      "moonwiki-cli",
      DETERMINISTIC_GENERATED_AT,
    ) {
    Ok(o) => o
    Err(c) => {
      report_outcome(c, io)
      return c
    }
  }
  let idx_opts = @session.IndexOptions::{
    run_id: "moonwiki-cli",
    source: base.source,
    inventory_policy: base.inventory_policy,
  }
  let prev_snapshot = match session.rebuild_index(idx_opts, rc) {
    Ok(r) => r.snapshot
    Err(e) => {
      io.err("error: " + e.message())
      return SessionFailed(e)
    }
  }
  let opts = @session.UpdateOptions::make(base, prev_snapshot, [])
  match session.update(opts, rc) {
    Ok(report) => {
      let outcome = classify_generate_outcome_with_policy(
        report.partial,
        report.warnings,
        report.plan.pages.length(),
        report.plan.included_count,
        f.allow_partial,
        requested_max_pages(generate_flags_of_update(f)) is Ok(0),
        f.dry_run,
      )
      let visible = visible_warnings(report.warnings, f.verbose)
      let elapsed_ms : Int64? = match (clock, started_ms) {
        (Some(c), Some(started)) => Some((c.now_ms)() - started)
        _ => None
      }
      if f.json {
        let mut regen_ok : Int32 = 0
        let mut regen_fail : Int32 = 0
        for p in report.regenerated {
          if p.success {
            regen_ok = regen_ok + 1
          } else {
            regen_fail = regen_fail + 1
          }
        }
        let accepted = report.carried_forward + regen_ok
        io.out(
          generate_finished_json_with_scope(
            report.run_id,
            "update",
            exit_code_of(outcome),
            accepted,
            regen_fail,
            report.chunks_built,
            report.partial,
            report.committed_tokens,
            report.committed_cost_cents,
            report.plan.pages.length(),
            report.plan.included_count,
            visible,
            @session.plan_scope_contracted(report.plan),
            @session.plan_listed_packages(report.plan),
          ),
        )
      } else {
        print_update_summary(report, io, elapsed_ms, "wiki", f.dry_run)
      }
      print_warnings(report.warnings, f.verbose, io)
      outcome
    }
    Err(e) => {
      io.err("error: " + e.message())
      SessionFailed(e)
    }
  }
}

///|
/// [`run_update_clocked`] without a presentation clock (offline test shape).
pub fn[
  G : @spi.GitAccess,
  M : @spi.ModelProvider,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
] run_update(
  f : UpdateFlags,
  session : @session.Session[G, M, E],
  io : Stdio,
  rc : @session.RunControl[P, C],
) -> CliOutcome {
  run_update_clocked(f, session, io, rc, None)
}

///|

///|
/// ADR-015: `--scope changed` selects the real incremental engine. The CLI
/// flags are mapped field-by-field onto `UpdateFlags` (including the
/// config-resolved fields); `scope` stays `Some("changed")` so the update
/// persistence path applies its trusted-state gate.
fn is_generate_scope_changed(f : GenerateFlags) -> Bool {
  f.scope == Some("changed")
}

///|
/// ADR-015 preconditions for routing a generate invocation to incremental.
/// Incremental artifacts always use the depth-1 `wiki` layout, so a custom
/// `--out` or `--single-file` cannot be honoured; refuse before any model call
/// or artifact write with an actionable message.
fn scope_changed_generate_precheck(
  f : GenerateFlags,
  workspace_root : String?,
) -> CliOutcome? {
  let external_root = match workspace_root {
    Some(root) => root != "." && root.length() > 0
    None => false
  }
  if f.embed {
    Some(
      ArgError(
        "--embed is a v0.2 feature (unverified); M2 ships the BM25 index only",
      ),
    )
  } else if f.out != "wiki" {
    Some(
      ArgError(
        "--scope changed publishes the fixed incremental wiki layout at --out wiki; --out '" +
        f.out +
        "' is not supported. Omit --out (or use --out wiki), or run mw generate without --scope changed",
      ),
    )
  } else if external_root {
    Some(
      ArgError(
        "--scope changed requires the incremental workspace at the current directory with a relative --out wiki; absolute or external --out is not supported (run mw generate without --scope changed, or mw update)",
      ),
    )
  } else if f.single_file {
    Some(
      ArgError(
        "--single-file cannot be combined with --scope changed because incremental updates publish the multi-page wiki layout at --out wiki; run mw generate without --scope changed for a single-file wiki",
      ),
    )
  } else {
    None
  }
}

///|
/// Convert generate flags to the equivalent update flags (ADR-015 routing).
/// Every `UpdateFlags` field is mapped; generate-only CLI filters
/// (`--include`/`--exclude`/`--max-pages`) are folded into the equivalent
/// config fields so the resulting inventory policy and page cap match.
fn update_flags_of_generate(f : GenerateFlags) -> UpdateFlags {
  let cfg_include = f.cfg_include.copy()
  for pattern in f.include_globs {
    cli_push_unique(cfg_include, pattern)
  }
  let cfg_exclude = f.cfg_exclude.copy()
  for pattern in f.exclude_globs {
    cli_push_unique(cfg_exclude, pattern)
  }
  let cfg_max_pages = match f.max_pages {
    Some(value) => Some(value)
    None => f.cfg_max_pages
  }
  UpdateFlags::{
    source: f.source,
    snapshot: None,
    lang: f.lang,
    dry_run: f.dry_run,
    model: f.model,
    provider: f.provider,
    token_env: f.token_env,
    token_env_explicit: f.token_env_explicit,
    source_token_env: f.source_token_env,
    base_url: f.base_url,
    proxy: f.proxy,
    no_proxy: f.no_proxy,
    ca_bundle: f.ca_bundle,
    timeout_ms: f.timeout_ms,
    concurrency: f.concurrency,
    api_version: f.api_version,
    deployment: f.deployment,
    json: f.json,
    verbose: f.verbose,
    no_progress: f.no_progress,
    allow_partial: f.allow_partial,
    force: f.force,
    no_cache: f.no_cache,
    subdir: f.subdir,
    branch: f.branch,
    tag: f.tag,
    commit_ref: f.commit_ref,
    max_tokens: f.max_tokens,
    max_output_tokens: f.max_output_tokens,
    reasoning_effort: f.reasoning_effort,
    strict_quality: f.strict_quality,
    planning: f.planning,
    generator: f.generator,
    replan: f.replan,
    min_source_citation_ratio: f.min_source_citation_ratio,
    thin_max_files: f.thin_max_files,
    thin_max_bytes: f.thin_max_bytes,
    max_cost: f.max_cost,
    scope: Some("changed"),
    source_links: f.source_links,
    source_base: f.source_base,
    output_format: f.output_format,
    lang_set: f.lang_set,
    packages: f.packages.copy(),
    exclude_packages: f.exclude_packages.copy(),
    allow_large_repo: f.allow_large_repo,
    cfg_include,
    cfg_exclude,
    cfg_max_files: f.cfg_max_files,
    cfg_max_size_bytes: f.cfg_max_size_bytes,
    cfg_max_pages,
    cfg_max_deep_packages: f.cfg_max_deep_packages,
    cfg_require_citations: f.cfg_require_citations,
    cfg_require_mermaid_check: f.cfg_require_mermaid_check,
    cfg_coverage_warn_below: f.cfg_coverage_warn_below,
    cfg_min_source_citation_ratio: f.cfg_min_source_citation_ratio,
    cfg_thin_max_files: f.cfg_thin_max_files,
    cfg_thin_max_bytes: f.cfg_thin_max_bytes,
    cfg_model_max_output_tokens: f.cfg_model_max_output_tokens,
    cfg_model_response_timeout_ms: f.cfg_model_response_timeout_ms,
    price_per_1k: f.price_per_1k,
  }
}

///|
fn generate_flags_of_update(f : UpdateFlags) -> GenerateFlags {
  GenerateFlags::{
    source: f.source,
    out: "wiki",
    lang: f.lang,
    dry_run: f.dry_run,
    model: f.model,
    provider: f.provider,
    token_env: f.token_env,
    token_env_explicit: f.token_env_explicit,
    source_token_env: f.source_token_env,
    base_url: f.base_url,
    proxy: f.proxy,
    no_proxy: f.no_proxy,
    ca_bundle: f.ca_bundle,
    timeout_ms: f.timeout_ms,
    concurrency: f.concurrency,
    api_version: f.api_version,
    deployment: f.deployment,
    json: f.json,
    verbose: f.verbose,
    no_progress: f.no_progress,
    allow_partial: f.allow_partial,
    force: f.force,
    no_cache: f.no_cache,
    single_file: false,
    embed: false,
    index_dir: ".moonwiki/index",
    subdir: f.subdir,
    branch: f.branch,
    tag: f.tag,
    commit_ref: f.commit_ref,
    max_pages: None,
    max_tokens: f.max_tokens,
    max_output_tokens: f.max_output_tokens,
    reasoning_effort: f.reasoning_effort,
    strict_quality: f.strict_quality,
    planning: f.planning,
    generator: f.generator,
    replan: f.replan,
    min_source_citation_ratio: f.min_source_citation_ratio,
    thin_max_files: f.thin_max_files,
    thin_max_bytes: f.thin_max_bytes,
    max_cost: f.max_cost,
    scope: f.scope,
    source_links: f.source_links,
    source_base: f.source_base,
    output_format: f.output_format,
    include_globs: [],
    exclude_globs: [],
    packages: f.packages,
    exclude_packages: f.exclude_packages,
    allow_large_repo: f.allow_large_repo,
    lang_set: f.lang_set,
    out_set: false,
    cfg_include: f.cfg_include,
    cfg_exclude: f.cfg_exclude,
    cfg_max_files: f.cfg_max_files,
    cfg_max_size_bytes: f.cfg_max_size_bytes,
    cfg_max_pages: f.cfg_max_pages,
    cfg_max_deep_packages: f.cfg_max_deep_packages,
    cfg_require_citations: f.cfg_require_citations,
    cfg_require_mermaid_check: f.cfg_require_mermaid_check,
    cfg_coverage_warn_below: f.cfg_coverage_warn_below,
    cfg_min_source_citation_ratio: f.cfg_min_source_citation_ratio,
    cfg_thin_max_files: f.cfg_thin_max_files,
    cfg_thin_max_bytes: f.cfg_thin_max_bytes,
    cfg_model_max_output_tokens: f.cfg_model_max_output_tokens,
    cfg_model_response_timeout_ms: f.cfg_model_response_timeout_ms,
    price_per_1k: f.price_per_1k,
  }
}

// --- main-path helpers: open the default (local, offline) session and run ---
//
// The default session's concrete type names platform provider types
// (GitCliAccess / Recording*Provider) that cli must not import. The type is
// therefore inferred on a local `let` binding (no top-level return annotation
// needed); the generic runners close over whatever it resolves to.

///|
fn[G, M, E] close_session(session : @session.Session[G, M, E]) -> Unit {
  let _ = session.close()
}

///|
pub fn run_generate_defaulted(f : GenerateFlags, io : Stdio) -> Int32 {
  // Real assembly path (task-10): trusted provider/git settings from flags,
  // planning + generation + artifact persistence.
  run_generate_cli(f, io)
}

///|
pub fn run_update_defaulted(f : UpdateFlags, io : Stdio) -> Int32 {
  // Real assembly path: the state-v1 driven incremental update with
  // transactional artifact materialization (AC-4, task-5).
  run_update_cli(f, io)
}

///|
pub fn print_version(io : Stdio) -> Unit {
  io.out("moonwiki " + CLI_VERSION)
}

///|
pub fn print_usage(io : Stdio) -> Unit {
  io.err("moonwiki " + CLI_VERSION + " -- offline wiki generator")
  io.err("")
  io.err("USAGE:")
  io.err("  moonwiki <command> [flags] [source]")
  io.err("")
  io.err("COMMANDS:")
  io.err("  generate <source>       generate a wiki from a source repo")
  io.err("  update <source>         incrementally update an existing wiki")
  io.err(
    "  validate [source]       validate the generated wiki including citation audit (exit 6 on issues)",
  )
  io.err(
    "  search <query> [source] search the indexed wiki (--limit <n>, --index <dir> [default .moonwiki/index], --json)",
  )
  io.err(
    "  index rebuild [source]  rebuild the local chunk index (--index <dir> [default .moonwiki/index], --json)",
  )
  io.err(
    "  init                    scaffold a .moonwiki.toml project config (--ci github|gitlab|github-refresh|gitlab-refresh)",
  )
  io.err("  config <action>         list | get | set project config")
  io.err("  doctor                  offline environment checks")
  io.err(
    "  mcp [source]            read-only MCP stdio server (search/read/coverage; --workspace <path> aggregates workspace members; zero model, zero network)",
  )
  io.err(
    "  workspace search <query> [--workspace <path>] [--limit <n>] [--json]  aggregate search across workspace members (read-only)",
  )
  io.err(
    "  workspace coverage [--workspace <path>] [--json]  aggregate member coverage.json (ADR-042 denominator)",
  )
  io.err("  version                 print version and exit")
  io.err("  help                    show this help and exit")
  io.err("")
  io.err("FLAGS (generate/update):")
  io.err("  --out <dir>         output directory (default: wiki)")
  io.err("  --lang <zh|en>      language (default: zh)")
  io.err(
    "  --output-format <json>  output protocol (default: json; Markdown exists only as the rendering product of PageJson and is retired as an output protocol)",
  )
  io.err(
    "  --scope <auto|all|changed|packages:..|exclude:..>  planning scope; changed is a real incremental scope that requires a trusted existing workspace state (.moonwiki/state.json) and the default --out wiki",
  )
  io.err(
    "  --dry-run           do not write files (preview; contraction does not fail)",
  )
  io.err("  --allow-partial     allow a partial/scope-contracted run")
  io.err(
    "  --strict-quality    enforce completeness and source-citation-ratio gates (default: advisory)",
  )
  io.err(
    "  --planning <deterministic|llm>  planning mode (default deterministic; llm uses one bounded editorial planning call with deterministic expansion and fallback)",
  )
  io.err(
    "  --generator <llm|hybrid|deterministic>  page generator mode (default llm; hybrid uses deterministic base + narrative slots; deterministic is zero-model)",
  )
  io.err(
    "  --replan            ignore .moonwiki/plan.json and re-run the editorial planner (with --planning llm)",
  )
  io.err(
    "  --force             regenerate every page (required to overwrite manual edits when a workspace state protocol is retired)",
  )
  io.err(
    "  --no-cache          disable the user-level model response cache for this run",
  )
  io.err("  --subdir <path>     subdirectory inside the source")
  io.err("  --model, --provider override model/provider")
  io.err("  --json              machine-parseable NDJSON output (stdout)")
  io.err("  --verbose           verbose diagnostics (stderr)")
  io.err("  --no-progress       suppress human progress status lines")
  io.err(
    "  --timeout-ms <ms>   HTTP response timeout in ms (default: 300000; connect/TLS timeout 15000)",
  )
  io.err(
    "  --concurrency <n>   opt-in model-page concurrency (default: 1 serial; llm generator only; values above 4 clamp to 4)",
  )
  io.err(
    "  --max-output-tokens <n>  per-page model output budget override (default: contract-derived; max 16384; configure model.max_output_tokens in user config for provider capability)",
  )
  io.err(
    "  --reasoning-effort <level>  openai-compatible reasoning effort: none|minimal|low|medium|high (default: calibrated model profile when present)",
  )
  io.err(
    "  --min-source-citation-ratio <0..1>  source-code share quality threshold (default: 0.6; 0 disables; enforced in publish only with --strict-quality)",
  )
  io.err(
    "  --thin-max-files <0..8>  thin-package max eligible files (default: 1)",
  )
  io.err(
    "  --thin-max-bytes <4096..65536>  thin-package max eligible bytes (default: 4096)",
  )
  io.err(
    "  validate --strict   fail on warnings, unverified pages, missing/invalid frontmatter, page contract or citation audit",
  )
  io.err("")
  io.err(
    "EXIT CODES (product-spec 搂6.4): 0 ok | 2 arg/config | 3 repo access |",
  )
  io.err(
    "  4 scope contracted | 5 budget cap | 6 validation | 7 model | 8 internal",
  )
}

// ===========================================================================
// --json progress control
// ===========================================================================

///|
/// Build a RunControl that serializes every RunEvent to one NDJSON line on
/// `out` (stdout in production). The sink writes synchronously so key events
/// (usage / budget / terminal) can never be silently dropped. Without a clock
/// the events serialize with `ts: null` (the offline test shape); production
/// uses [make_json_control_clocked].
fn make_json_control(
  out : (String) -> Unit,
) -> @session.RunControl[JsonProgressSink, @spi.FakeCancellationToken] {
  @session.RunControl::make(
    JsonProgressSink::make(out),
    @spi.FakeCancellationToken::make(),
  )
}

///|
/// Production JSON control: every event carries an injected wall-clock
/// `timestamp_ns` (architecture §5.5 / plan G5) and a defensively monotonic
/// `seq`.
fn make_json_control_clocked(
  out : (String) -> Unit,
  clock : RunClock,
) -> @session.RunControl[JsonProgressSink, @spi.FakeCancellationToken] {
  @session.RunControl::make(
    JsonProgressSink::make_clocked(out, clock.now_ms),
    @spi.FakeCancellationToken::make(),
  )
}

///|
/// Test builder: returns a json control plus the array capturing every NDJSON
/// line written, so L0 tests can assert the --json contract.
pub fn capturing_json_control() -> (
  @session.RunControl[JsonProgressSink, @spi.FakeCancellationToken],
  Array[String],
) {
  let lines : Array[String] = []
  let out = fn(s : String) { lines.push(s) }
  (make_json_control(out), lines)
}

// ===========================================================================
// Test-only entry points
//
// An executable package does NOT export its own trait impls to blackbox test
// targets, so the tests cannot satisfy `FS : FileSystem` with FakeFileSystem
// or `P : ProgressSink` with JsonProgressSink directly (those impls live in
// this package). These wrappers live in package source -- where the impls ARE
// in scope -- take FakeFileSystem concretely and build the json sink
// internally, then return the captured NDJSON lines. They also keep the
// impls referenced so `moon check -d` does not flag them as dead code.
// ===========================================================================

///|
pub fn[G : @spi.GitAccess, M : @spi.ModelProvider, E] run_generate_json_capture(
  f : GenerateFlags,
  session : @session.Session[G, M, E],
  io : Stdio,
) -> (CliOutcome, Array[String]) {
  let (rc, lines) = capturing_json_control()
  let outcome = run_generate(f, session, io, rc)
  (outcome, lines)
}

///|
pub fn[G : @spi.GitAccess, M, E] run_rebuild_index_json_capture(
  f : IndexFlags,
  session : @session.Session[G, M, E],
  io : Stdio,
) -> (CliOutcome, Array[String]) {
  let (rc, lines) = capturing_json_control()
  let outcome = run_rebuild_index(f, session, io, rc)
  (outcome, lines)
}

///|
pub fn[G : @spi.GitAccess, M, E] run_search_json_capture(
  f : SearchFlags,
  fs : FakeFileSystem,
  session : @session.Session[G, M, E],
  io : Stdio,
) -> (CliOutcome, Array[String]) {
  let (rc, lines) = capturing_json_control()
  let outcome = run_search(f, fs, session, io, rc)
  (outcome, lines)
}

///|
pub fn[G : @spi.GitAccess, M, E] run_validate_json_capture(
  f : ValidateFlags,
  fs : FakeFileSystem,
  session : @session.Session[G, M, E],
  io : Stdio,
) -> (CliOutcome, Array[String]) {
  let (rc, lines) = capturing_json_control()
  let outcome = run_validate(f, fs, session, io, rc)
  (outcome, lines)
}

///|
pub fn[G : @spi.GitAccess, M, E] run_validate_fake(
  f : ValidateFlags,
  fs : FakeFileSystem,
  session : @session.Session[G, M, E],
  io : Stdio,
) -> CliOutcome {
  run_validate(f, fs, session, io, make_control())
}

///|
/// Test-only: run `search` against the real file system (for example a
/// non-git local directory workspace). Uses the default control (no model).
pub fn[G : @spi.GitAccess, M, E] run_search_real(
  f : SearchFlags,
  session : @session.Session[G, M, E],
  fs : RealFileSystem,
  io : Stdio,
) -> CliOutcome {
  run_search(f, fs, session, io, make_control())
}

///|
/// Test-only entry point for the persisting generate runner: an executable
/// package does not export its `FileSystem` impl to blackbox tests, so the
/// wrapper lives here (where the impl is in scope) and takes `FakeFileSystem`
/// concretely with the default progress control (offline, deterministic).
pub fn[G : @spi.GitAccess, M : @spi.ModelProvider, E] run_generate_persist_fake(
  f : GenerateFlags,
  session : @session.Session[G, M, E],
  fs : FakeFileSystem,
  io : Stdio,
) -> CliOutcome {
  run_generate_persist(f, session, fs, io, make_control())
}

///|
/// Test-only entry point for the persisting generate runner with the `--json`
/// progress sink captured (NDJSON events + the terminal `run_finished` line).
pub fn[G : @spi.GitAccess, M : @spi.ModelProvider, E] run_generate_persist_json_capture_fake(
  f : GenerateFlags,
  session : @session.Session[G, M, E],
  fs : FakeFileSystem,
  io : Stdio,
) -> (CliOutcome, Array[String]) {
  let (rc, lines) = capturing_json_control()
  (run_generate_persist(f, session, fs, io, rc), lines)
}

///|
/// Test-only entry point for the incremental update persist runner (same reason
/// as `run_generate_persist_fake`): blackbox tests cannot name the package's
/// `FileSystem` impl.
pub fn[G : @spi.GitAccess, M : @spi.ModelProvider, E] run_update_persist_fake(
  f : UpdateFlags,
  session : @session.Session[G, M, E],
  fs : FakeFileSystem,
  io : Stdio,
) -> CliOutcome {
  run_update_persist(f, session, fs, io, make_control())
}

///|
/// Test-only: the incremental update persist runner against a real workspace
/// root, through the durable publish transaction.
pub fn[G : @spi.GitAccess, M : @spi.ModelProvider, E] run_update_persist_real(
  f : UpdateFlags,
  session : @session.Session[G, M, E],
  fs : RealFileSystem,
  io : Stdio,
  workspace_root : String,
) -> CliOutcome {
  run_update_persist_at(f, session, fs, io, make_control(), workspace_root)
}

///|
/// Test-only entry point for the persisting `index rebuild` runner (same reason
/// as `run_generate_persist_fake`).
pub fn[G : @spi.GitAccess, M, E] run_rebuild_index_persist_fake(
  f : IndexFlags,
  session : @session.Session[G, M, E],
  fs : FakeFileSystem,
  io : Stdio,
) -> CliOutcome {
  run_rebuild_index_persist(f, session, fs, io, make_control())
}

// ===========================================================================
// Test-only durable-publish entry points (task-14)
//
// Blackbox tests cannot call the package's `FileSystem` impls, so the real
// durable-transaction path is exposed through concrete-`RealFileSystem`
// wrappers; the workspace root is explicit so a test can point the transaction
// at a temporary directory instead of the repository.
// ===========================================================================

///|
/// Test-only: the real `index rebuild` runner against a workspace root.
pub fn[G : @spi.GitAccess, M, E] run_rebuild_index_persist_real(
  f : IndexFlags,
  session : @session.Session[G, M, E],
  fs : RealFileSystem,
  io : Stdio,
  workspace_root : String,
) -> CliOutcome {
  run_rebuild_index_persist_at(
    f,
    session,
    fs,
    io,
    make_control(),
    workspace_root,
  )
}

///|
/// Test-only: the real `generate` runner against a workspace root.
pub fn[G : @spi.GitAccess, M : @spi.ModelProvider, E] run_generate_persist_real(
  f : GenerateFlags,
  session : @session.Session[G, M, E],
  fs : RealFileSystem,
  io : Stdio,
  workspace_root : String,
) -> CliOutcome {
  run_generate_persist_at(f, session, fs, io, make_control(), workspace_root)
}

///|
/// Test-only: run the pre-write workspace recovery through the real seam
/// (the same call `generate` / `index rebuild` / `update` make).
pub fn recover_workspace_real(root : String, io : Stdio) -> CliOutcome {
  match recover_workspace_seam(real_file_system(), root, io) {
    Ok(_) => Ok
    Err(c) => c
  }
}

///|
/// Test-only: create a directory through the real file system.
pub fn real_fs_mkdir_p(fs : RealFileSystem, path : String) -> Bool {
  match FileSystem::mkdir_p(fs, path) {
    Ok(_) => true
    Err(_) => false
  }
}

///|
/// Test-only: write a file through the real file system.
pub fn real_fs_write(
  fs : RealFileSystem,
  path : String,
  content : String,
) -> Bool {
  match FileSystem::write_file(fs, path, content) {
    Ok(_) => true
    Err(_) => false
  }
}

///|
/// Test-only: whether a path exists through the real file system.
pub fn real_fs_exists(fs : RealFileSystem, path : String) -> Bool {
  FileSystem::exists(fs, path)
}

///|
/// Test-only: read a file through the real file system (`None` when missing or
/// unreadable).
pub fn real_fs_read(fs : RealFileSystem, path : String) -> String? {
  match FileSystem::read_file(fs, path) {
    Ok(content) => Some(content)
    Err(_) => None
  }
}

///|
/// Test-only: list a directory through the real file system (empty on failure).
pub fn real_fs_list_dir(fs : RealFileSystem, path : String) -> Array[String] {
  match FileSystem::list_dir(fs, path) {
    Ok(names) => names
    Err(_) => []
  }
}

///|
pub fn run_init_fake(fs : FakeFileSystem, io : Stdio) -> CliOutcome {
  run_init(fs, io)
}

///|
pub fn run_init_ci_fake(
  fs : FakeFileSystem,
  io : Stdio,
  template : String,
) -> CliOutcome {
  run_init_ci(fs, io, template)
}

///|
pub fn run_config_fake(
  f : ConfigFlags,
  fs : FakeFileSystem,
  io : Stdio,
) -> CliOutcome {
  run_config(f, fs, io)
}

///|
pub fn run_doctor_fake(
  f : DoctorFlags,
  fs : FakeFileSystem,
  io : Stdio,
) -> CliOutcome {
  run_doctor(f, fs, io)
}

// ===========================================================================
// Shared helpers for the M2 commands
// ===========================================================================

///|
/// Resolve a (possibly absent) source flag + subdir into a Source. Absent
/// source defaults to "." so index/search/validate work against the cwd.
fn source_of(
  flag : String?,
  subdir : String,
) -> Result[@spi.Source, CliOutcome] {
  let root = match flag {
    Some(s) => s
    None => "."
  }
  build_source(root, subdir)
}

///|
/// Map an entry-layer fs error to a CLI outcome. All map to exit 2: a missing
/// wiki dir / unreadable page / invalid path is an invocation/input problem
/// from the CLI's perspective (documented in report.md; IoError could
/// alternatively be exit 8 but keeping the surface uniform).
fn fs_error_to_outcome(e : FsError) -> CliOutcome {
  match e {
    NotFound => ArgError("path not found")
    IoError => ArgError("io error")
    InvalidPath => ArgError("invalid path")
  }
}

///|
/// Report an fs error to stderr and return its outcome.
fn fs_fail(e : FsError, io : Stdio) -> CliOutcome {
  let c = fs_error_to_outcome(e)
  report_outcome(c, io)
  c
}

// ===========================================================================
// index rebuild
// ===========================================================================

///|
/// Drive `index rebuild` against an injected session + control. Zero model,
/// zero network (architecture 搂6.3).
pub fn[
  G : @spi.GitAccess,
  M,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
] run_rebuild_index(
  f : IndexFlags,
  session : @session.Session[G, M, E],
  io : Stdio,
  rc : @session.RunControl[P, C],
) -> CliOutcome {
  let source = match source_of(f.source, f.subdir) {
    Ok(s) => s
    Err(c) => {
      report_outcome(c, io)
      return c
    }
  }
  let policy = match build_inventory_policy() {
    Ok(p) => p
    Err(c) => {
      report_outcome(c, io)
      return c
    }
  }
  let opts = @session.IndexOptions::{
    run_id: "moonwiki-index",
    source,
    inventory_policy: policy,
  }
  match session.rebuild_index(opts, rc) {
    Ok(report) => {
      if f.json {
        io.out(
          index_finished_json(
            report.run_id,
            report.chunk_count,
            report.files_indexed,
            report.files_eligible,
            report.partial,
          ),
        )
      } else {
        io.out("run_id: " + report.run_id)
        io.out("chunk_count: " + report.chunk_count.to_string())
        io.out(
          "files_indexed: " +
          report.files_indexed.to_string() +
          " / " +
          report.files_eligible.to_string(),
        )
        if report.partial {
          io.err("warning: index rebuild was partial (some files skipped)")
        }
      }
      Ok
    }
    Err(e) => {
      io.err("error: " + e.message())
      SessionFailed(e)
    }
  }
}

///|
pub fn run_rebuild_index_defaulted(f : IndexFlags, io : Stdio) -> Int32 {
  // Real assembly path (task-10): writes `.moonwiki/index/chunks.jsonl` +
  // `manifest.json` (AC-6). Zero model calls.
  run_rebuild_index_cli(f, io)
}

// ===========================================================================
// search
// ===========================================================================

///|
/// Read the three prebuilt BM25 store files under `<index_dir>/bm25/` through
/// the injected file system (ADR-020). Any missing or unreadable file is simply
/// omitted; the caller still passes the resulting list (possibly empty) to the
/// search use case so it emits the fixed fallback warning and rebuilds from
/// source. Keys use the `bm25/`-prefixed spelling accepted by the store parser.
fn[FS : FileSystem] read_prebuilt_index_files(
  fs : FS,
  index_dir : String,
) -> Array[(String, String)] {
  let files : Array[(String, String)] = []
  let names : Array[String] = ["manifest.json", "docs.jsonl", "postings.jsonl"]
  for name in names {
    match fs.read_file(index_dir + "/bm25/" + name) {
      Ok(content) => files.push(("bm25/" + name, content))
      Err(_) => ()
    }
  }
  files
}

///|
/// Encode a string array as a JSON array literal (CLI presentation helper).
fn search_json_string_array(items : Array[String]) -> String {
  let mut out = "["
  let mut first = true
  for item in items {
    if !first {
      out = out + ","
    }
    first = false
    out = out + json_string(item)
  }
  out + "]"
}

///|
/// Full `search --json` run_finished payload (ADR-020): keeps the existing
/// summary fields and adds the stable-ordered hit details, `index_source`
/// (`prebuilt` / `memory`) and `warnings`. The legacy numeric count is emitted
/// as `hits` (backward compatible) while `hit_details` is the additive array.
fn search_finished_json_with_details(
  run_id : String,
  query : String,
  hits_json : String,
  hit_count : Int32,
  index_chunk_count : Int32,
  partial : Bool,
  index_source : String,
  warnings : Array[String],
) -> String {
  json_object([
    ("kind", json_string("run_finished")),
    ("run_id", json_string(run_id)),
    ("command", json_string("search")),
    ("query", json_string(query)),
    ("hits", hit_count.to_string()),
    ("index_chunk_count", index_chunk_count.to_string()),
    ("partial", json_bool(partial)),
    ("hit_details", hits_json),
    ("index_source", json_string(index_source)),
    ("warnings", search_json_string_array(warnings)),
  ])
}

///|
/// Serialize the stable-ordered `hit_details` array shared by `mw search
/// --json` and the MCP `search` tool (ADR-065), so both surfaces emit
/// byte-identical hit objects.
fn search_hit_details_json(report : @session.SearchReport) -> String {
  let mut hits_json = "["
  let mut first = true
  for h in report.hits {
    if !first {
      hits_json = hits_json + ","
    }
    first = false
    hits_json = hits_json +
      json_object([
        ("id", json_string(h.id)),
        ("path", json_string(h.path)),
        ("start_line", h.start_line.to_string()),
        ("end_line", h.end_line.to_string()),
        ("score", h.score.to_string()),
        ("heading_path", search_json_string_array(h.heading_path)),
        ("snippet", json_string(h.snippet)),
        ("text", json_string(h.text)),
        ("content_hash", json_string(h.content_hash)),
      ])
  }
  hits_json + "]"
}

///|
/// Drive `search` against an injected session + file system + control. BM25
/// over the snapshot's chunk index or the prebuilt store under
/// `<index_dir>/bm25/`; zero model, zero network.
pub fn[
  G : @spi.GitAccess,
  M,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
  FS : FileSystem,
] run_search(
  f : SearchFlags,
  fs : FS,
  session : @session.Session[G, M, E],
  io : Stdio,
  rc : @session.RunControl[P, C],
) -> CliOutcome {
  let source = match source_of(f.source, f.subdir) {
    Ok(s) => s
    Err(c) => {
      report_outcome(c, io)
      return c
    }
  }
  let policy = match build_repo_inventory_policy(fs, io) {
    Ok(p) => p
    Err(c) => {
      report_outcome(c, io)
      return c
    }
  }
  let prebuilt = read_prebuilt_index_files(fs, f.index_dir)
  let opts = @session.SearchOptions::{
    run_id: "moonwiki-search",
    source,
    inventory_policy: policy,
    query: f.query,
    limit: f.limit,
    prebuilt_index_files: Some(prebuilt),
  }
  match session.search(opts, rc) {
    Ok(report) => {
      if f.json {
        io.out(
          search_finished_json_with_details(
            report.run_id,
            report.query,
            search_hit_details_json(report),
            report.hits.length(),
            report.index_chunk_count,
            report.partial,
            report.index_source,
            report.warnings,
          ),
        )
      } else {
        io.out("query: " + report.query)
        io.out(
          "hits: " +
          report.hits.length().to_string() +
          " (index chunks: " +
          report.index_chunk_count.to_string() +
          ")",
        )
        for h in report.hits {
          io.out(
            h.path +
            ":" +
            h.start_line.to_string() +
            "-" +
            h.end_line.to_string() +
            " score=" +
            h.score.to_string(),
          )
          io.out("  " + h.text)
        }
        for warning in report.warnings {
          io.err("warning: " + warning)
        }
        if report.partial {
          io.err("warning: search index is partial")
        }
      }
      Ok
    }
    Err(e) => {
      io.err("error: " + e.message())
      SessionFailed(e)
    }
  }
}

///|
pub fn run_search_defaulted(f : SearchFlags, io : Stdio) -> Int32 {
  let session = @session.Session::open_default(
    "gpt-4o-mini", "openai-compatible", "zh",
  )
  let fs = real_file_system()
  let outcome = if f.json {
    run_search(f, fs, session, io, make_json_control(io.out))
  } else {
    run_search(f, fs, session, io, make_control())
  }
  close_session(session)
  exit_code_of(outcome)
}

// ===========================================================================
// validate
// ===========================================================================

///|
/// Look up the PageIr JSON sidecar recorded for a page file, if any.

///|
/// The recorded page-scope dependency count for a validated page's IR identity
/// (ADR-013): state `deps` are the exact scoped eligible files (split child =
/// subdirectory + shared files; split parent = everything except split-out
/// subdirectories). Returns `None` when no matching state entry exists.
fn find_page_ir(ir_by_page : Array[(String, String)], name : String) -> String? {
  for pair in ir_by_page {
    if pair.0 == name {
      return Some(pair.1)
    }
  }
  None
}

///|
/// Navigation/aggregate artifacts are not content pages: they carry no
/// frontmatter and no PageIr sidecar. `validate` still allows links to them,
/// but page-level reference/frontmatter checks (including `--strict`) apply
/// only to wiki content pages.
fn is_validate_auxiliary(name : String, content : String) -> Bool {
  name == "SUMMARY.md" ||
  name == "coverage.md" ||
  name == "wiki.md" ||
  is_directory_index_content(content)
}

///|
/// Number of path segments in a relative path (`""` -> 0, `wiki` -> 1,
/// `wiki/modules/a` -> 3).
fn validate_path_depth(path : String) -> Int32 {
  let normalized = path.replace_all(old="\\", new="/")
  let mut depth : Int32 = 0
  for raw in normalized.split("/") {
    let seg = raw.trim()
    if seg.length() == 0 || seg == "." {
      continue
    }
    depth = depth + 1
  }
  depth
}

///|
/// Number of directory segments above a relative file path
/// (`overview/overview.md` -> 1, `modules/packages/a/a.md` -> 3,
/// `page.md` -> 0).
fn validate_file_dir_depth(name : String) -> Int32 {
  let mut last = -1
  let mut i = 0
  while i < name.length() {
    if name.at(i) == '/' {
      last = i
    }
    i = i + 1
  }
  if last < 0 {
    0
  } else {
    validate_path_depth(name[0:last].to_owned())
  }
}

///|
/// Drive `validate` against an injected session + control + file system.
///
/// The frozen v2 contract exposes `ValidateOptions` but not the
/// `ValidatePageInput` record type by name, so the page array is built with
/// record literals whose type is inferred from the `pages` field's expected
/// type (verified by the compile probe; see report.md). The snapshot is
/// obtained from a zero-model `rebuild_index` and carries the rebuilt chunk
/// evidence pool, so reference checks run (audit P0-2). Each page also loads its
/// PageIr sidecar from `.moonwiki/ir/<page-base>.json` when present; a page
/// without a sidecar is reported `unverified`, never silently passed.
/// `!report.is_ok` maps to exit 6 via `classify_validate_outcome`.
pub fn[
  G : @spi.GitAccess,
  M,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
  FS : FileSystem,
] run_validate(
  f : ValidateFlags,
  fs : FS,
  session : @session.Session[G, M, E],
  io : Stdio,
  rc : @session.RunControl[P, C],
) -> CliOutcome {
  // ADR-017: validate the source-citation gate threshold before any snapshot
  // work so an invalid CLI value is an entry error (exit 2). An explicit CLI
  // value wins; otherwise the persisted citation policy (ADR-016) supplies the
  // threshold; otherwise the default 6000 (60%).
  let cli_min_ratio_bps : Int32? = match f.min_source_citation_ratio {
    Some(raw) =>
      match @session.parse_citation_ratio_bps(raw) {
        Some(bps) => Some(bps)
        None => {
          let c = ArgError(
            "--min-source-citation-ratio must be a ratio in [0, 1] (e.g. 0.6; 0 disables the gate)",
          )
          report_outcome(c, io)
          return c
        }
      }
    None => None
  }
  // ADR-016: validate reads the persisted citation policy so the rendered
  // citation audit and the strict ratio gate use the policy the pages were
  // generated with instead of guessing from page shape.
  let mut state_exists = false
  let mut state_policy : @session.WorkspaceCitationPolicy? = None
  let mut state_pages : Array[@session.WorkspaceStatePage] = []
  let validate_warnings : Array[String] = []
  match fs.read_workspace_state(".") {
    Ok(Some(state)) => {
      state_exists = true
      state_policy = state.citation_policy
      state_pages = state.pages
    }
    Ok(None) => ()
    Err(e) =>
      io.err(
        "warning: cannot read workspace state for citation policy: " +
        e.message(),
      )
  }
  if state_exists && state_policy == None {
    validate_warnings.push(
      "citation policy missing in state; inferred resolver from page shape; regenerate or update state",
    )
  }
  // ADR-016: detect (never delete/migrate) a legacy flat layout in the output
  // directory and surface a visible warning.
  match legacy_layout_warning(fs, f.out, ".") {
    Some(warning) => {
      io.err("warning: " + warning)
      validate_warnings.push(warning)
    }
    None => ()
  }
  let min_ratio_bps = match cli_min_ratio_bps {
    Some(bps) => bps
    None =>
      match state_policy {
        Some(policy) => policy.min_source_citation_ratio_bps
        None => 6_000
      }
  }
  let source = match source_of(f.source, f.subdir) {
    Ok(s) => s
    Err(c) => {
      report_outcome(c, io)
      return c
    }
  }
  let policy = match build_repo_inventory_policy(fs, io) {
    Ok(p) => p
    Err(c) => {
      report_outcome(c, io)
      return c
    }
  }
  // Rebuild a snapshot so source-line / reference checks can run (zero model).
  let index_report = match
    session.rebuild_index(
      @session.IndexOptions::{
        run_id: "validate-snapshot",
        source,
        inventory_policy: policy,
      },
      rc,
    ) {
    Ok(r) => r
    Err(e) => {
      io.err("error: " + e.message())
      return SessionFailed(e)
    }
  }
  let snap = index_report.snapshot
  // Source-link allowlist: every eligible path in the same snapshot. A link
  // outside it is a forged/model-created citation and blocks (exit 6).
  let allowed = @session.eligible_paths_of_index(index_report)
  // Read wiki pages from the output directory (nested tree layout included).
  let files = match fs.list_dir(f.out) {
    Ok(_) => list_files_recursive(fs, f.out)
    Err(NotFound) => {
      io.err(
        "warning: no wiki directory found at " + f.out + "; nothing to validate",
      )
      return Ok
    }
    Err(e) => return fs_fail(e, io)
  }
  let page_pairs : Array[(String, String)] = []
  let ir_by_page : Array[(String, String)] = []
  // Citation links are rendered relative to each page directory; collect the
  // distinct depths present in this output directory and allowlist all of
  // them (runtime prefix stems from the default one-segment `--out` root).
  let out_depth = validate_path_depth(f.out)
  let citation_depths : Array[Int32] = []
  for (name, content) in files {
    if name.has_suffix(".md") {
      // Intra-wiki navigation links (SUMMARY.md -> page files) are legitimate
      // allowed targets alongside the source evidence paths.
      allowed.push(name)
      if !is_validate_auxiliary(name, content) {
        page_pairs.push((name, content))
        let page_dir_depth = validate_file_dir_depth(name)
        let mut seen_depth = false
        for existing in citation_depths {
          if existing == page_dir_depth {
            seen_depth = true
            break
          }
        }
        if !seen_depth {
          citation_depths.push(page_dir_depth)
        }
        // Audit P0-2: load the PageIr sidecar written by generate/update so the
        // reference validator can check the same IR the page was rendered from.
        let base = name[0:name.length() - 3].to_owned()
        match fs.read_file(workspace_ir_dir + "/" + base + ".json") {
          Ok(json) => ir_by_page.push((name, json))
          Err(_) => ()
        }
      }
    }
  }
  for depth in citation_depths {
    let hrefs = match state_policy {
      Some(policy) =>
        @session.citation_hrefs_for_policy(index_report.evidence, policy, depth)
      None =>
        @session.relative_citation_hrefs_for_page(
          index_report.evidence,
          out_depth,
          depth,
        )
    }
    for href in hrefs {
      let mut seen_href = false
      for existing in allowed {
        if existing == href {
          seen_href = true
          break
        }
      }
      if !seen_href {
        allowed.push(href)
      }
    }
  }
  // ADR-010 §F: re-run the rendered-citation audit over every content page
  // that carries a parseable PageIr sidecar. Default validate and --strict
  // both run it; a failure blocks with exit 6 and a citation diagnostic.
  // Pages without a sidecar are already handled by the unverified/contract
  // paths (default: unverified; --strict: exit 6).
  let citation_errors : Array[String] = []
  let citation_failed_pages : Array[String] = []
  for pair in page_pairs {
    match find_page_ir(ir_by_page, pair.0) {
      Some(ir_json) => {
        let page_dir_depth = validate_file_dir_depth(pair.0)
        let details = @session.rendered_citation_errors_for_page_with_policy(
          pair.0,
          pair.1,
          ir_json,
          index_report.evidence,
          out_depth,
          page_dir_depth,
          state_policy,
        )
        if details.length() > 0 {
          citation_failed_pages.push(pair.0)
          for detail in details {
            citation_errors.push(pair.0 + ": " + detail)
          }
        }
      }
      None => ()
    }
  }
  // ADR-016 manual-edit lifecycle hint: when a citation audit failure hits a
  // page whose on-disk body no longer matches any recorded generated hash, the
  // user most likely edited it by hand; point at the supported recovery path
  // (an extra hint line; `error: citation:` lines stay unchanged).
  let mut manual_edit_suspected = false
  if citation_errors.length() > 0 && state_pages.length() > 0 {
    let recorded_hashes : Array[String] = []
    for page in state_pages {
      match page.last_generated_hash {
        Some(hash) => recorded_hashes.push(hash)
        None => ()
      }
    }
    for failed_page in citation_failed_pages {
      for pair in page_pairs {
        if pair.0 == failed_page {
          let digest = @session.page_content_digest(pair.1)
          let mut matched = false
          for hash in recorded_hashes {
            if hash == digest {
              matched = true
              break
            }
          }
          if !matched {
            manual_edit_suspected = true
          }
        }
      }
    }
  }
  // ADR-017 strict aggregate gate: re-run the source-citation-ratio check over
  // content pages with a parseable IR sidecar using the same calibre as
  // generate/update (tree-path DocKind + page-scoped evidence pool + snapshot).
  // Default (non-strict) validate behaviour is unchanged.
  let strict_gate_failed = if f.strict {
    let gate_paths : Array[String] = []
    let gate_irs : Array[String] = []
    for pair in page_pairs {
      match find_page_ir(ir_by_page, pair.0) {
        Some(ir_json) => {
          gate_paths.push(pair.0)
          gate_irs.push(ir_json)
        }
        None => ()
      }
    }
    let (gate_passed, gate_detail) = @session.strict_citation_source_ratio_gate(
      gate_paths,
      gate_irs,
      index_report.evidence,
      snap,
      min_ratio_bps,
    )
    if gate_passed {
      false
    } else {
      citation_errors.push("<all-pages>: " + gate_detail)
      true
    }
  } else {
    false
  }
  // Product-spec §8.3: Mermaid fence validation and rendered frontmatter
  // shape validation now run inside the validate use case and are merged into
  // its report. The entry layer only formats diagnostics and enforces
  // `--strict` acceptance (no unverified pages, no warnings, no missing or
  // malformed frontmatter).
  let opts = @session.ValidateOptions::{
    run_id: "moonwiki-validate",
    pages: page_pairs.map(fn(p) {
      { page_id: p.0, markdown: p.1, ir_json: find_page_ir(ir_by_page, p.0), }
    }),
    snapshot: Some(snap),
    // The rebuilt chunk evidence pool makes reference checks run for pages
    // that carry a PageIr sidecar (audit P0-2).
    evidence: index_report.evidence,
    allowed_paths: allowed,
  }
  match session.validate(opts, rc) {
    Ok(report) => {
      let error_messages = @session.validation_error_messages(report)
      let warning_messages = @session.validation_warning_messages(report)
      let strict_frontmatter_errors : Array[String] = []
      let strict_frontmatter_pages : Array[String] = []
      let strict_contract_errors : Array[String] = []
      let strict_contract_pages : Array[String] = []
      if f.strict {
        for pair in page_pairs {
          let details = @session.frontmatter_shape_errors(pair.1)
          if details.length() > 0 {
            let mut page_seen = false
            for name in strict_frontmatter_pages {
              if name == pair.0 {
                page_seen = true
              }
            }
            if !page_seen {
              strict_frontmatter_pages.push(pair.0)
            }
          }
          for detail in details {
            let mut already = false
            for message in error_messages {
              if message == "frontmatter: " + detail {
                already = true
              }
            }
            if !already {
              strict_frontmatter_errors.push(pair.0 + ": " + detail)
            }
          }
          // Strict mode also enforces the page contract on content pages that
          // carry a parseable PageIr sidecar (the same IR the page rendered
          // from). Pages without a sidecar already fail strict as unverified.
          match find_page_ir(ir_by_page, pair.0) {
            Some(ir_json) => {
              let available = @session.available_sources_from_state(
                ir_json,
                index_report.evidence,
                state_pages,
              )
              let state_compact = @session.compact_min_chars_from_state(
                ir_json, state_pages,
              )
              let contract_details = match available {
                Some(count) =>
                  @session.page_contract_errors_with_available_sources_and_compact_min(
                    pair.0,
                    pair.1,
                    ir_json,
                    index_report.evidence,
                    count,
                    compact_min_chars?=state_compact,
                  )
                None =>
                  @session.page_contract_errors(
                    pair.0,
                    pair.1,
                    ir_json,
                    index_report.evidence,
                  )
              }
              // Additive strict rule: non-blocking contract warnings (renderer
              // placeholder sections) also fail `--strict`, so a half-empty
              // page is never reported as strictly complete.
              let contract_warnings = match available {
                Some(count) =>
                  @session.page_contract_warnings_with_available_sources(
                    pair.0,
                    pair.1,
                    ir_json,
                    index_report.evidence,
                    count,
                  )
                None =>
                  @session.page_contract_warnings(
                    pair.0,
                    pair.1,
                    ir_json,
                    index_report.evidence,
                  )
              }
              if contract_details.length() > 0 || contract_warnings.length() > 0 {
                strict_contract_pages.push(pair.0)
              }
              for detail in contract_details {
                strict_contract_errors.push(pair.0 + ": " + detail)
              }
              for detail in contract_warnings {
                strict_contract_errors.push(pair.0 + ": " + detail)
              }
            }
            None => ()
          }
        }
      }
      let strict_failed = f.strict &&
        (
          report.unverified ||
          warning_messages.length() > 0 ||
          strict_frontmatter_errors.length() > 0 ||
          strict_contract_errors.length() > 0
        )
      let effective_ok = report.is_ok &&
        !strict_failed &&
        citation_errors.length() == 0
      let outcome = classify_validate_outcome(effective_ok)
      let mut error_pages : Int32 = 0
      for pr in report.page_results {
        let mut bad = !pr.is_ok
        if f.strict {
          if pr.unverified || pr.warning_count > 0 {
            bad = true
          }
          for name in strict_frontmatter_pages {
            if name == pr.page_id {
              bad = true
            }
          }
          for name in strict_contract_pages {
            if name == pr.page_id {
              bad = true
            }
          }
        }
        for name in citation_failed_pages {
          if name == pr.page_id {
            bad = true
          }
        }
        if bad {
          error_pages = error_pages + 1
        }
      }
      if strict_gate_failed {
        error_pages = error_pages + 1
      }
      if state_exists && state_policy == None {
        io.err(
          "warning: citation policy missing in state; inferred resolver from page shape; regenerate or update state",
        )
      }
      for message in error_messages {
        io.err("error: " + message)
      }
      for message in citation_errors {
        io.err("error: citation: " + message)
      }
      if manual_edit_suspected {
        io.err(
          "hint: run mw update --force to regenerate preserved manual pages",
        )
      }
      for message in strict_frontmatter_errors {
        io.err("error: frontmatter: " + message)
      }
      for message in strict_contract_errors {
        io.err("error: contract: " + message)
      }
      if f.strict {
        for message in warning_messages {
          io.err("error: strict-warning: " + message)
        }
        if report.unverified {
          io.err("error: strict: validation is unverified")
        }
      }
      if f.json {
        io.out(
          validate_finished_json_with_warnings(
            report.run_id,
            effective_ok,
            report.unverified,
            report.page_results.length(),
            error_pages,
            exit_code_of(outcome),
            validate_warnings,
          ),
        )
      } else {
        io.out("run_id: " + report.run_id)
        io.out("pages: " + report.page_results.length().to_string())
        io.out("error_pages: " + error_pages.to_string())
        io.out("is_ok: " + effective_ok.to_string())
        if report.unverified && !f.strict {
          io.err(
            "warning: validation is unverified (no usable snapshot/evidence)",
          )
        }
      }
      outcome
    }
    Err(e) => {
      io.err("error: " + e.message())
      SessionFailed(e)
    }
  }
}

///|
pub fn[FS : FileSystem] run_validate_defaulted(
  f : ValidateFlags,
  fs : FS,
  io : Stdio,
) -> Int32 {
  let session = @session.Session::open_default(
    "gpt-4o-mini",
    "openai-compatible",
    f.lang,
  )
  let outcome = if f.json {
    run_validate(f, fs, session, io, make_json_control(io.out))
  } else {
    run_validate(f, fs, session, io, make_control())
  }
  close_session(session)
  exit_code_of(outcome)
}

// ===========================================================================
// init
// ===========================================================================

///|
/// Safe project-level config scaffold (product-spec §6.5 / §10.1).
///
/// Trust-domain redline (architecture §9.1): the repository `.moonwiki.toml`
/// must NEVER carry base_url / api_key_env / proxy / CA / provider / model /
/// pricing; those come from user-level trusted config or CLI flags. The template
/// therefore contains safe preferences only and does NOT preselect an implicit
/// default model (product-spec §10.1).
const INIT_TOML : String = "# MoonWiki project config (repository-level safe preferences).\n" +
  "#\n" +
  "# Provider / model / base_url / api_key_env / proxy / ca_bundle / pricing are\n" +
  "# NOT allowed here (trust domain): pass them as CLI flags (or a user-level\n" +
  "# trusted config). Precedence: CLI flags > this file > built-in defaults.\n" +
  "\n" +
  "[project]\n" +
  "language = \"zh\"\n" +
  "output = \"wiki\"\n" +
  "max_pages = \"auto\"\n" +
  "\n" +
  "[repository]\n" +
  "# include = [\"src/**\"]                      # may only narrow the defaults\n" +
  "# exclude = [\"vendor/**\", \"dist/**\"]        # may only narrow the defaults\n" +
  "# max_files = 50000                          # may only narrow the built-in limit\n" +
  "# max_size_mib = 1024                       # may only narrow the built-in limit\n" +
  "\n" +
  "[monorepo]\n" +
  "scope = \"auto\"\n" +
  "allow_partial = false\n" +
  "max_deep_packages = 8\n" +
  "\n" +
  "[quality]\n" +
  "require_citations = true\n" +
  "require_mermaid_check = true\n" +
  "coverage_warn_below = 0.9\n" +
  "min_source_citation_ratio = 0.6\n"

///|
/// Suggested ignore entries for the user-maintained / generated MoonWiki files.
/// `mw init` writes this as `.moonwiki/.gitignore` AND prints it as a suggestion
/// (it never edits an existing repository `.gitignore`).
///
/// Product-spec §5.2: `wiki/` and `.moonwiki/state.json` are meant to be
/// committed; `.moonwiki/cache/` is never committed and `.moonwiki/index/` is
/// optional. Only the user-maintained price table and transient temp files are
/// ignored here.
const INIT_GITIGNORE : String = "# MoonWiki user-maintained / generated files.\n" +
  "# The price table is user-maintained: never commit prices or credentials.\n" +
  "pricing.toml\n" +
  "*.tmp\n"

///|
/// Scaffold `.moonwiki.toml`, `.moonwiki/pricing.toml` and
/// `.moonwiki/.gitignore`. Idempotent: an existing file is never overwritten and
/// the command reports the skip explicitly. All writes go through the injected
/// FileSystem so L0 tests are deterministic.
pub fn[FS : FileSystem] run_init(fs : FS, io : Stdio) -> CliOutcome {
  run_init_impl(fs, io, None)
}

///|
/// `mw init --ci <template>`: the existing idempotent scaffold plus one CI
/// template file (ADR-066). Unknown template names are argument errors; the
/// existing files and output are unchanged when `--ci` is absent.
pub fn[FS : FileSystem] run_init_ci(
  fs : FS,
  io : Stdio,
  template : String,
) -> CliOutcome {
  if !ci_template_known(template) {
    return report_cli_outcome(
      ArgError(
        "invalid --ci template: " +
        template +
        " (expected one of github, gitlab, github-refresh, gitlab-refresh)",
      ),
      io,
    )
  }
  run_init_impl(fs, io, Some(template))
}

///|
fn[FS : FileSystem] run_init_impl(
  fs : FS,
  io : Stdio,
  ci : String?,
) -> CliOutcome {
  match fs.mkdir_p(".moonwiki") {
    Err(e) => return fs_fail(e, io)
    Ok(_) => ()
  }
  let written : Array[String] = []
  let skipped : Array[String] = []
  let mut failure : CliOutcome? = None
  // .moonwiki.toml
  if fs.exists(PROJECT_CONFIG_PATH) {
    skipped.push(PROJECT_CONFIG_PATH)
  } else {
    match fs.write_file(PROJECT_CONFIG_PATH, INIT_TOML) {
      Err(e) => failure = Some(fs_error_to_outcome(e))
      Ok(_) => written.push(PROJECT_CONFIG_PATH)
    }
  }
  // .moonwiki/pricing.toml (user-maintained price table template, spec §6.5)
  match failure {
    Some(_) => ()
    None =>
      if fs.exists(PRICING_CONFIG_PATH) {
        skipped.push(PRICING_CONFIG_PATH)
      } else {
        match fs.write_file(PRICING_CONFIG_PATH, pricing_template()) {
          Err(e) => failure = Some(fs_error_to_outcome(e))
          Ok(_) => written.push(PRICING_CONFIG_PATH)
        }
      }
  }
  // .moonwiki/.gitignore (suggestion, scoped to the tool directory)
  match failure {
    Some(_) => ()
    None =>
      if fs.exists(".moonwiki/.gitignore") {
        skipped.push(".moonwiki/.gitignore")
      } else {
        match fs.write_file(".moonwiki/.gitignore", INIT_GITIGNORE) {
          Err(e) => failure = Some(fs_error_to_outcome(e))
          Ok(_) => written.push(".moonwiki/.gitignore")
        }
      }
  }
  // Optional CI template (`--ci <template>`); idempotent like the files above.
  match ci {
    Some(template) =>
      match failure {
        Some(_) => ()
        None =>
          match ci_template_path(template) {
            Some(path) => {
              match parent_relative(path) {
                Some(dir) =>
                  match fs.mkdir_p(dir) {
                    Err(e) => failure = Some(fs_error_to_outcome(e))
                    Ok(_) => ()
                  }
                None => ()
              }
              match failure {
                Some(_) => ()
                None =>
                  if fs.exists(path) {
                    skipped.push(path)
                  } else {
                    match render_ci_template(template) {
                      Some(content) =>
                        match fs.write_file(path, content) {
                          Err(e) => failure = Some(fs_error_to_outcome(e))
                          Ok(_) => written.push(path)
                        }
                      None =>
                        failure = Some(
                          ArgError(
                            "invalid --ci template: " +
                            template +
                            " (expected one of github, gitlab, github-refresh, gitlab-refresh)",
                          ),
                        )
                    }
                  }
              }
            }
            None =>
              failure = Some(
                ArgError(
                  "invalid --ci template: " +
                  template +
                  " (expected one of github, gitlab, github-refresh, gitlab-refresh)",
                ),
              )
          }
      }
    None => ()
  }
  match failure {
    Some(c) => return report_cli_outcome(c, io)
    None => ()
  }
  io.out("Initialized .moonwiki project config in the current directory.")
  for path in written {
    io.out("wrote: " + path)
  }
  for path in skipped {
    io.out("skipped (already exists, not overwritten): " + path)
  }
  io.out("")
  io.out(
    "Safe defaults only; no implicit default model is preselected (product-spec 10.1).",
  )
  io.out(
    "Add model credentials via CLI flags / a user-level trusted config -- never commit api keys.",
  )
  io.out("")
  io.out("Suggested .gitignore entries (unless already tracked):")
  io.out("  .moonwiki/pricing.toml")
  io.out("  .moonwiki/cache/")
  io.out("")
  io.out(
    "Commit wiki/ and .moonwiki/state.json (product-spec 5.2: state.json is the incremental-update authority).",
  )
  io.out(
    "Optional: commit .moonwiki/index/ for CI reuse; never commit .moonwiki/cache/.",
  )
  match ci {
    Some(template) =>
      match ci_template_path(template) {
        Some(path) => {
          io.out("")
          io.out("CI template (" + template + "): " + path)
          if template.has_suffix("-refresh") {
            io.out(
              "Refresh template is opt-in: configure the model secret as a CI variable and replace the placeholder provider/model/base-url values; never commit credentials.",
            )
          } else {
            io.out(
              "Validation template is offline and needs no credentials: it downloads the verified Release binary and runs mw validate --strict.",
            )
          }
        }
        None => ()
      }
    None => ()
  }
  Ok
}

// ===========================================================================
// config (list / get / set)  --  tiny TOML reader/writer, entry-zone only
// ===========================================================================

///|
/// Slice `s` by character position. Iterates by `Char` (not `String::at`, whose
/// `UInt16.to_string` renders the decimal code point) so the slice keeps glyphs.
fn sub(s : String, start : Int32, end : Int32) -> String {
  let mut out = ""
  let mut i = 0
  for c in s {
    if i >= start && i < end {
      out = out + c.to_string()
    }
    i = i + 1
  }
  out
}

///|
/// `String::at` returns a UTF-16 code unit (`UInt16`), not `Char`.
fn is_space(c : UInt16) -> Bool {
  c == ' ' || c == '\t' || c == '\r'
}

///|
fn trim(s : String) -> String {
  let n = s.length()
  let mut start = 0
  while start < n && is_space(s.at(start)) {
    start = start + 1
  }
  let mut end = n
  while end > start && is_space(s.at(end - 1)) {
    end = end - 1
  }
  sub(s, start, end)
}

///|
fn find_eq(s : String) -> Int32? {
  let n = s.length()
  let mut i = 0
  while i < n {
    if s.at(i) == '=' {
      return Some(i)
    }
    i = i + 1
  }
  None
}

///|
fn strip_quotes(s : String) -> String {
  let n = s.length()
  if n >= 2 && s.at(0) == '"' && s.at(n - 1) == '"' {
    sub(s, 1, n - 1)
  } else {
    s
  }
}

///|
fn split_lines(text : String) -> Array[String] {
  let lines : Array[String] = []
  let n = text.length()
  let mut start = 0
  let mut i = 0
  while i < n {
    if text.at(i) == '\n' {
      lines.push(sub(text, start, i))
      start = i + 1
    }
    i = i + 1
  }
  if start < n {
    lines.push(sub(text, start, n))
  }
  lines
}

///|
fn join_lines(lines : Array[String]) -> String {
  let mut out = ""
  let mut first = true
  for l in lines {
    if !first {
      out = out + "\n"
    }
    first = false
    out = out + l
  }
  out
}

///|
/// Read `key` under `[section]` from a TOML document; None if absent.
fn toml_get(text : String, section : String, key : String) -> String? {
  let mut cur = ""
  for raw in split_lines(text) {
    let line = trim(raw)
    if line.length() == 0 {
      continue
    }
    if line.at(0) == '#' {
      continue
    }
    if line.has_prefix("[") && line.has_suffix("]") {
      cur = trim(sub(line, 1, line.length() - 1))
    } else if cur == section {
      match find_eq(line) {
        Some(pos) =>
          if trim(sub(line, 0, pos)) == key {
            return Some(strip_quotes(trim(sub(line, pos + 1, line.length()))))
          }
        None => ()
      }
    }
  }
  None
}

///|
/// Split `section.key` into `(section, key)`; None when there is no dot.
fn split_key(key : String) -> (String, String)? {
  let n = key.length()
  let mut i = 0
  while i < n {
    if key.at(i) == '.' {
      return Some((sub(key, 0, i), sub(key, i + 1, n)))
    }
    i = i + 1
  }
  None
}

///|
fn is_int(s : String) -> Bool {
  let n = s.length()
  if n == 0 {
    return false
  }
  let mut i = 0
  if s.at(0) == '-' {
    i = 1
  }
  if i >= n {
    return false
  }
  while i < n {
    if s.at(i) < '0' || s.at(i) > '9' {
      return false
    }
    i = i + 1
  }
  true
}

///|
/// Format a scalar for TOML: bools and ints bare, everything else quoted.
fn format_scalar(v : String) -> String {
  if v == "true" || v == "false" || is_int(v) {
    v
  } else {
    "\"" + v + "\""
  }
}

///|
/// Rewrite `key = <raw toml value>` under `[section]`, inserting the section /
/// key if absent. Lines are otherwise preserved verbatim. The caller formats the
/// TOML value (scalar or inline array) so the writer stays syntax-agnostic.
fn toml_set(
  text : String,
  section : String,
  key : String,
  raw_value : String,
) -> String {
  let lines = split_lines(text)
  let out_lines : Array[String] = []
  let mut cur = ""
  let mut found = false
  let mut section_seen = false
  for raw in lines {
    let line = trim(raw)
    if line.has_prefix("[") && line.has_suffix("]") {
      if cur == section && !found {
        out_lines.push(key + " = " + raw_value)
        found = true
      }
      cur = trim(sub(line, 1, line.length() - 1))
      if cur == section {
        section_seen = true
      }
      out_lines.push(raw)
    } else if cur == section && !found {
      match find_eq(line) {
        Some(pos) =>
          if trim(sub(line, 0, pos)) == key {
            out_lines.push(key + " = " + raw_value)
            found = true
          } else {
            out_lines.push(raw)
          }
        None => out_lines.push(raw)
      }
    } else {
      out_lines.push(raw)
    }
  }
  if !found {
    if !section_seen {
      out_lines.push("")
      out_lines.push("[" + section + "]")
    }
    out_lines.push(key + " = " + raw_value)
  }
  join_lines(out_lines)
}

///|
/// Format a comma-separated list as a TOML inline string array.
fn format_toml_array(value : String) -> String {
  let mut out = "["
  let mut first = true
  for part in value.split(",") {
    let item = trim(part.to_owned())
    if item.length() == 0 {
      continue
    }
    if !first {
      out = out + ", "
    }
    first = false
    out = out + "\"" + item + "\""
  }
  out = out + "]"
  out
}

///|
/// True when the key is stored as a TOML inline array.
fn config_is_array_key(key : String) -> Bool {
  key == "repository.include" || key == "repository.exclude"
}

///|
/// Display a stored TOML value: inline arrays are shown comma-joined, quoted
/// scalars without their quotes.
fn config_display_value(raw : String) -> String {
  let n = raw.length()
  if n >= 2 && raw.at(0) == '[' && raw.at(n - 1) == ']' {
    let inner = sub(raw, 1, n - 1)
    let mut out = ""
    let mut first = true
    for part in inner.split(",") {
      let item = trim(part.to_owned())
      if item.length() == 0 {
        continue
      }
      let shown = strip_quotes_str(item)
      if !first {
        out = out + ","
      }
      first = false
      out = out + shown
    }
    out
  } else {
    strip_quotes_str(raw)
  }
}

///|
/// Strip one matching pair of double quotes from an already trimmed string.
fn strip_quotes_str(text : String) -> String {
  let n = text.length()
  if n >= 2 && text.at(0) == '"' && text.at(n - 1) == '"' {
    sub(text, 1, n - 1)
  } else {
    text
  }
}

///|
fn[FS : FileSystem] read_config_text(fs : FS) -> Result[String, FsError] {
  match fs.read_file(".moonwiki.toml") {
    Ok(s) => Ok(s)
    Err(NotFound) => Ok("")
    Err(e) => Err(e)
  }
}

///|
fn[FS : FileSystem] write_config_text(
  fs : FS,
  text : String,
) -> Result[Unit, FsError] {
  fs.write_file(".moonwiki.toml", text)
}

// ===========================================================================
// task-7 test/fake seam wrappers
//
// An executable package does not export its own trait impls to blackbox test
// targets, so these concrete-FakeFileSystem wrappers live in package source
// where the impl is in scope (same pattern as the existing *_fake runners).
// ===========================================================================

///|
pub fn run_config_pricing_fake(
  f : ConfigFlags,
  fs : FakeFileSystem,
  io : Stdio,
) -> CliOutcome {
  run_config_pricing(f, fs, io)
}

///|
pub fn load_project_config_fake(fs : FakeFileSystem) -> RepoConfig {
  load_project_config(fs)
}

///|
pub fn load_pricing_table_fake(
  fs : FakeFileSystem,
  path : String,
) -> PricingLoad {
  load_pricing_table(fs, path)
}

///|
/// Resolve the trusted generate context (repo config + price table) against the
/// in-memory file system, for L0 assertions on the trust filtering.
pub fn resolve_generate_trusted_flags_fake(
  f : GenerateFlags,
  fs : FakeFileSystem,
  io : Stdio,
) -> GenerateFlags {
  resolve_generate_trusted_flags(f, fs, io)
}

///|
/// Resolve the trusted update context against the in-memory file system.
pub fn resolve_update_trusted_flags_fake(
  f : UpdateFlags,
  fs : FakeFileSystem,
  io : Stdio,
) -> UpdateFlags {
  resolve_update_trusted_flags(f, fs, io)
}

///|
/// Persisting generate runner with the trusted project context resolved from the
/// in-memory file system first (the production assembly does the same against
/// the real file system). Used by the pricing -> --max-cost -> exit 5 e2e test.
pub fn[G : @spi.GitAccess, M : @spi.ModelProvider, E] run_generate_persist_with_context_fake(
  f : GenerateFlags,
  session : @session.Session[G, M, E],
  fs : FakeFileSystem,
  io : Stdio,
) -> CliOutcome {
  let resolved = resolve_generate_trusted_flags(f, fs, io)
  run_generate_persist(resolved, session, fs, io, make_control())
}

///|
/// Parse and clamp the opt-in `--concurrency` flag (ADR-029): absent = 1
/// serial, values 2..4 opt in, values above 4 clamp to 4, non-integers and
/// non-positive values are argument errors (exit 2).
fn resolve_concurrency_flag(raw : String?) -> Result[Int32, String] {
  match raw {
    None => Ok(1)
    Some(text) =>
      match parse_int64(text) {
        Ok(value) =>
          if value <= 0L {
            Err(
              "--concurrency must be an integer >= 1 (values above 4 are clamped to 4)",
            )
          } else if value > 4L {
            Ok(4)
          } else {
            Ok(value.to_int())
          }
        Err(_) =>
          Err(
            "--concurrency must be an integer >= 1 (values above 4 are clamped to 4)",
          )
      }
  }
}

///|
/// Test-only: resolve the effective `--concurrency` option for generate flags
/// through the real option builder (default 1, clamp >4 to 4, invalid = Err).
pub fn build_generate_options_concurrency_fake(
  f : GenerateFlags,
) -> Result[Int32, String] {
  match build_generate_options(f, "run-test", "2026-01-01T00:00:00Z") {
    Ok(options) => Ok(options.concurrency)
    Err(_) =>
      match resolve_concurrency_flag(f.concurrency) {
        Ok(_) => Err("generate option build failed")
        Err(message) => Err(message)
      }
  }
}

///|
/// Test-only: resolve the effective `--concurrency` option for update flags
/// through the real option builder.
pub fn build_update_options_concurrency_fake(
  f : UpdateFlags,
) -> Result[Int32, String] {
  match
    build_generate_options(
      generate_flags_of_update(f),
      "run-test",
      "2026-01-01T00:00:00Z",
    ) {
    Ok(options) => Ok(options.concurrency)
    Err(_) =>
      match resolve_concurrency_flag(f.concurrency) {
        Ok(_) => Err("update option build failed")
        Err(message) => Err(message)
      }
  }
}
