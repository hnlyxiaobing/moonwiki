// Entry-zone accessors + pure helpers (additive to api:session@v2, task-10).
//
// `cli` must not import `core/**` or `app/**` (dependency audit), yet it has to
// materialize the wiki/artifact files and validate Mermaid. These additive
// free functions expose exactly the primitives the entry layer needs:
//   * plan order as strings (navigation order comes from the plan, never from
//     DAG completion order — architecture §6.1);
//   * the contract `report.json` blob produced by `core:reporting` (the cli
//     writes it verbatim instead of re-inventing the schema);
//   * snapshot commit / eligible paths (source-link allowlist);
//   * options mutators for budget / scope / source-link policy (the cli flags
//     are primitives; the core value types stay constructible only through api);
//   * Mermaid fence validation (the frozen `validate` use case only checks
//     links/references, so the entry layer adds the product-spec §8.3 check);
//   * a credential masking helper used by cli logging.
//
// The re-exported usecases DTOs are type aliases, not local types, so MoonBit
// forbids defining methods on them; every helper here is therefore a plain
// function taking the value explicitly.
//
// None of these functions reads the clock, the network or the environment.

// ---------------------------------------------------------------------------
// Report accessors
// ---------------------------------------------------------------------------

///|
/// Planned package ids in plan order, restricted to pages the plan included.
///
/// Navigation and page numbering follow this order (architecture §6.1: output
/// order is decided by the plan, not by model/DAG completion order).
pub fn plan_page_ids(report : GenerateReport) -> Array[String] {
  let out : Array[String] = []
  for page in report.plan.pages() {
    if page.included() {
      out.push(page.package_root().to_string())
    }
  }
  out
}

///|
/// The snapshot commit of a generate run (`None` for a local directory, never a
/// fabricated commit).
pub fn generate_snapshot_commit(report : GenerateReport) -> String? {
  report.snapshot.commit()
}

///|
/// The contract `report.json` blob (product-spec §8.5 / architecture §5.6),
/// rendered by `core:reporting`. `None` for a dry run (no report is produced).
pub fn report_json(report : GenerateReport) -> String? {
  match report.report {
    Some(rendered) => Some(rendered.to_json())
    None => None
  }
}

///|
/// Eligible repository paths in deterministic snapshot order. Used by the cli
/// as the `validate` source-link allowlist.
pub fn eligible_paths_of_index(report : IndexReport) -> Array[String] {
  let out : Array[String] = []
  for entry in report.snapshot.entries() {
    if entry.eligible() {
      out.push(entry.path().to_string())
    }
  }
  out
}

///|
/// The snapshot commit of an index rebuild (`None` for a local directory).
pub fn index_snapshot_commit(report : IndexReport) -> String? {
  report.snapshot.commit()
}

// ---------------------------------------------------------------------------
// GenerateOptions mutators (primitives -> core policy values)
// ---------------------------------------------------------------------------

///|
/// Replace the budget caps from cli primitives.
///
/// `max_tokens` is a hard total-token cap; `max_cost_cents` is the cost cap in
/// integer cents. A `0` value means "no cap" (the frozen
/// `app:runner@v1 BudgetCaps` semantics).
pub fn with_budget(
  options : GenerateOptions,
  max_tokens : Int64,
  max_cost_cents : Int64,
) -> GenerateOptions {
  { ..options, budget: @runner.BudgetCaps::make(max_tokens, max_cost_cents), }
}

///|
/// Apply the `--scope` spec to the options.
///
/// Accepted spellings (product-spec §6.2):
///   * `auto` / `all` / `changed` — the reachable graph is planned in full
///     (`changed` degrades to `auto`: M2 has no git-diff scope input, and the
///     product must not guess);
///   * `packages:<p1,p2,...>` — explicit include list of package roots;
///   * `exclude:<p1,p2,...>` — explicit exclude list of package roots.
///
/// Globs inside `packages:` are not expanded in M2 (documented deviation); the
/// pattern is passed through as an exact package root and simply matches
/// nothing when it is not one.
pub fn with_scope(
  options : GenerateOptions,
  spec : String,
) -> Result[GenerateOptions, SessionError] {
  if spec == "" || spec == "auto" || spec == "all" || spec == "changed" {
    return Ok({ ..options, scope: @plan.ScopePolicy::Auto, })
  }
  if spec.has_prefix("packages:") {
    let list = split_list(spec[9:].to_owned())
    return Ok({ ..options, scope: @plan.ScopePolicy::IncludeList(list), })
  }
  if spec.has_prefix("exclude:") {
    let list = split_list(spec[8:].to_owned())
    return Ok({ ..options, scope: @plan.ScopePolicy::ExcludeList(list), })
  }
  Err(InvalidInput("invalid --scope value: " + spec))
}

///|
/// Split a comma-separated package list, dropping empty entries.
fn split_list(text : String) -> Array[String] {
  let out : Array[String] = []
  for part in text.split(",") {
    let item = part.trim().to_owned()
    if item.length() > 0 {
      out.push(item)
    }
  }
  out
}

///|
/// Apply the `--source-links` policy to the options.
///
/// `relative` (default) / `remote` / `none` per product-spec §6.2. `remote`
/// additionally requires a resolved commit + an absolute remote base; the core
/// validator rejects a remote policy without them, and that rejection surfaces
/// as a configuration error (exit 2).
pub fn with_source_links(
  options : GenerateOptions,
  spec : String,
  commit : String?,
  remote_base : String?,
) -> Result[GenerateOptions, SessionError] {
  if spec == "" {
    return Ok(options)
  }
  let mode = match @document.SourceLinkMode::parse(spec) {
    Ok(m) => m
    Err(e) => return Err(InvalidInput(e.message()))
  }
  // Fail fast on an unusable policy instead of failing per page later.
  let validation = match commit {
    Some(commit_value) =>
      match remote_base {
        Some(base_value) =>
          @document.LinkResolver::make(
            mode,
            commit=commit_value,
            remote_base=base_value,
          )
        None => @document.LinkResolver::make(mode, commit=commit_value)
      }
    None =>
      match remote_base {
        Some(base_value) =>
          @document.LinkResolver::make(mode, remote_base=base_value)
        None => @document.LinkResolver::make(mode)
      }
  }
  match validation {
    Ok(_) => ()
    Err(e) => return Err(InvalidInput(e.message()))
  }
  Ok({
    ..options,
    source_link_mode: mode,
    source_link_commit: commit,
    source_link_remote_base: remote_base,
  })
}

// ---------------------------------------------------------------------------
// Mermaid fence validation (product-spec §8.3)
// ---------------------------------------------------------------------------

///|
/// Validate every ```mermaid fenced block in a Markdown page.
///
/// Returns one stable error string per rejected/unterminated block (empty when
/// the page is clean). Only the five v0.1 diagram kinds are accepted; `click`,
/// directive blocks, callback/href tokens and raw HTML are rejected by
/// `core:document`, so a bad chart can never be published.
pub fn mermaid_fence_errors(markdown : String) -> Array[String] {
  let errors : Array[String] = []
  let mut in_fence = false
  let mut buf = ""
  let mut start_line : Int32 = 0
  let mut line_no : Int32 = 0
  for raw in markdown.split("\n") {
    line_no = line_no + 1
    let line = raw.trim()
    if !in_fence {
      if line.has_prefix("```mermaid") {
        in_fence = true
        buf = ""
        start_line = line_no
      }
    } else if line.has_prefix("```") {
      match @document.parse_mermaid(buf) {
        Ok(_) => ()
        Err(e) =>
          errors.push(
            "mermaid block at line " +
            start_line.to_string() +
            ": " +
            e.message(),
          )
      }
      in_fence = false
      buf = ""
    } else {
      buf = buf + raw.to_owned() + "\n"
    }
  }
  if in_fence {
    errors.push("unterminated mermaid block at line " + start_line.to_string())
  }
  errors
}

// ---------------------------------------------------------------------------
// Credential masking (log-safe diagnostics)
// ---------------------------------------------------------------------------

///|
/// Mask a credential for log output: only the last four characters are kept.
///
/// Short secrets are fully hidden so the mask can never reconstruct them. This
/// is defence in depth for explicit diagnostics; the normal paths never log a
/// credential at all (the value only enters in-memory adapter configuration).
pub fn mask_secret(secret : String) -> String {
  let n = secret.length()
  if n <= 4 {
    return "***"
  }
  let mut tail = ""
  let mut i = 0
  for c in secret {
    if i >= n - 4 {
      tail = tail + c.to_string()
    }
    i = i + 1
  }
  "***" + tail
}

// ===========================================================================
// task-7 additive accessors: pricing / config trust / environment diagnosis
//
// The cli may only import api:session + api:spi, and it must not re-implement
// business rules. These thin functions expose the pure app:usecases helpers
// (price-table semantics, repository-config trust classification, environment
// diagnosis) and two additive option mutators. Nothing here performs I/O, reads
// the environment or reads a clock.
// ===========================================================================

// ---------------------------------------------------------------------------
// Repository-config trust scan (architecture §9.1)
// ---------------------------------------------------------------------------

///|
/// Result of scanning the parsed keys of the repository \`.moonwiki.toml\`
/// (re-exported from app:usecases@v1, task-7).
pub type ConfigScan = @usecases.ConfigScan

///|
/// Classify every parsed repository-config key: safe preferences are honoured,
/// forbidden / unknown keys are dropped with a warning. The cli parses the TOML
/// and injects the flat list of dotted keys; it never passes a value of a
/// forbidden key.
pub fn scan_repo_config_keys(keys : Array[String]) -> ConfigScan {
  @usecases.scan_repo_config_keys(keys)
}

///|
/// Trust-domain classification of one dotted repository-config key: returns a
/// primitive kind spelling \`"safe"\` / \`"narrow"\` / \`"forbidden"\` /
/// \`"unknown"\`. The cli uses it to refuse setting a forbidden/unknown key.
pub fn config_key_kind(key : String) -> String {
  @usecases.classify_config_key(key).kind
}

///|
/// Actionable reason for the classification of one repository-config key.
pub fn config_key_reason(key : String) -> String {
  @usecases.classify_config_key(key).reason
}

///|
/// Validate the value domain of one whitelisted repository-config key. The cli
/// passes the primitive spelling (array items comma-joined).
pub fn validate_config_value(
  key : String,
  value : String,
) -> Result[Unit, String] {
  @usecases.validate_config_value(key, value)
}

///|
/// Clamp repository-supplied inventory limits to the built-in safety envelope.
/// Returns \`(max_files, max_bytes, warnings)\`.
pub fn narrow_inventory_limits(
  requested_files : Int32,
  requested_bytes : Int64,
  default_files : Int32,
  default_bytes : Int64,
) -> (Int32, Int64, Array[String]) {
  @usecases.narrow_inventory_limits(
    requested_files, requested_bytes, default_files, default_bytes,
  )
}

// ---------------------------------------------------------------------------
// User-maintained price table (product-spec §6.5 / §10.2)
// ---------------------------------------------------------------------------

///|
/// One model price row in integer micro-USD per million tokens (re-exported from
/// app:usecases@v1, task-7).
pub type ModelPrice = @usecases.ModelPrice

///|
/// A user-maintained price table (re-exported from app:usecases@v1, task-7).
pub type PricingTable = @usecases.PricingTable

///|
/// Build one validated price row (micro-USD per million tokens).
pub fn make_model_price(
  model : String,
  input_micro_usd_per_million : Int64,
  output_micro_usd_per_million : Int64,
) -> Result[ModelPrice, String] {
  @usecases.make_model_price(
    model, input_micro_usd_per_million, output_micro_usd_per_million,
  )
}

///|
/// Build a price table from validated rows plus provenance strings.
pub fn make_pricing_table(
  source : String,
  updated_at : String,
  prices : Array[ModelPrice],
) -> PricingTable {
  @usecases.make_pricing_table(source, updated_at, prices)
}

///|
/// Exact-model price lookup (\`None\` for an empty/absent model: no implicit
/// default model).
pub fn pricing_find(table : PricingTable, model : String) -> ModelPrice? {
  @usecases.pricing_find(table, model)
}

///|
/// Conservative per-1k USD price for the budget DTO (see the app:usecases
/// pricing module: the ceiling of input/output is used because the frozen
/// generate DTO carries one price).
pub fn pricing_price_per_1k(table : PricingTable, model : String) -> Double? {
  @usecases.pricing_price_per_1k(table, model)
}

///|
/// Model ids in table order.
pub fn pricing_model_names(table : PricingTable) -> Array[String] {
  @usecases.pricing_model_names(table)
}

///|
/// One-line log-safe provenance: source path, update time and model ids.
pub fn pricing_provenance(table : PricingTable) -> String {
  @usecases.pricing_provenance(table)
}

///|
/// Parse a decimal USD amount into micro-USD (exact, <= 6 decimals).
pub fn parse_usd_micros(text : String) -> Result[Int64, String] {
  @usecases.parse_usd_micros(text)
}

///|
/// Render micro-USD per million as a decimal USD string.
pub fn format_micro_usd(micros : Int64) -> String {
  @usecases.format_micro_usd(micros)
}

///|
/// Convert micro-USD per million tokens into USD per thousand tokens.
pub fn price_per_1k_of_micro_usd_per_million(
  micro_usd_per_million : Int64,
) -> Double {
  @usecases.price_per_1k_of_micro_usd_per_million(micro_usd_per_million)
}

// ---------------------------------------------------------------------------
// Environment diagnosis (mw doctor)
// ---------------------------------------------------------------------------

///|
/// Primitive environment facts for \`mw doctor\` (re-exported from
/// app:usecases@v1, task-7).
pub type DiagnosticInput = @usecases.DiagnosticInput

///|
/// Deterministic environment diagnosis result (re-exported, task-7).
pub type DiagnosticReport = @usecases.DiagnosticReport

///|
/// Evaluate the environment diagnosis. Pure: the cli collects the primitive
/// facts (including only credential env-var NAMES, never values).
pub fn diagnose_environment(input : DiagnosticInput) -> DiagnosticReport {
  @usecases.diagnose_environment(input)
}

// ---------------------------------------------------------------------------
// Budget + pricing mutator (the --max-cost wiring point)
// ---------------------------------------------------------------------------

///|
/// Apply both hard budget caps and the user price table to the generate
/// options in one step (task-7). \`max_tokens == 0\` / \`max_cost_cents == 0\`
/// mean "no cap" (frozen \`app:runner@v1 BudgetCaps\` semantics).
///
/// The price comes from the user-maintained table (never from the repository
/// config); a zero price keeps cost estimates deterministic at zero.
pub fn with_cost_budget(
  options : GenerateOptions,
  max_tokens : Int64,
  max_cost_cents : Int64,
  price_per_1k : Double,
) -> GenerateOptions {
  {
    ..options,
    budget: @runner.BudgetCaps::make(max_tokens, max_cost_cents),
    price_per_1k,
  }
}

// ---------------------------------------------------------------------------
// Task-5: incremental update re-exports + page content digest
// ---------------------------------------------------------------------------

///|
/// Inputs for the incremental update use case (additive task-5).
pub type IncrementalUpdateOptions = @usecases.IncrementalUpdateOptions

///|
/// Result of an incremental update (additive task-5).
pub type IncrementalUpdateReport = @usecases.IncrementalUpdateReport

///|
/// Deterministic content digest of one published page body.
///
/// This is exactly the digest `.moonwiki/state.json` records as
/// `last_generated_hash` / `observed_hash`, exposed so the cli entry (which
/// must not import platform/local) can detect manual page edits:
/// `disk digest != last_generated_hash`.
pub fn page_content_digest(markdown : String) -> String {
  @usecases.page_content_digest(markdown)
}

///|
/// Build incremental-update options for a fresh workspace (no usable state): the
/// next run is a full rebuild, every planned page is new.
pub fn fresh_incremental_update_options(
  base : @usecases.GenerateOptions,
  force : Bool,
) -> @usecases.IncrementalUpdateOptions {
  @usecases.IncrementalUpdateOptions::make(base, [], None, false, force)
}

///|
/// The contract `report.json` blob of an incremental update (None only if the
/// use case produced no rendered report, which a real run never does).
pub fn incremental_report_json(report : IncrementalUpdateReport) -> String? {
  match report.report {
    Some(rendered) => Some(rendered.to_json())
    None => None
  }
}
