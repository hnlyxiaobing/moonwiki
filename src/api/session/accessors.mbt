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
/// The pre-send sensitive-scan aggregate of a generate run (product-spec
/// §10.3): the total finding count plus per-kind counts, as plain primitives
/// so the cli never needs to import `core:reporting`. `None` for a dry run
/// (no scan ran, no report produced). Counts only — no evidence ids, paths,
/// offsets or secret values.
pub fn generate_sensitive_scan(
  report : GenerateReport,
) -> (Int32, Array[(String, Int32)])? {
  match report.report {
    None => None
    Some(rendered) =>
      match rendered.sensitive_scan() {
        None => None
        Some(summary) => {
          let by_kind : Array[(String, Int32)] = []
          for pair in summary.by_kind() {
            by_kind.push(pair)
          }
          Some((summary.total(), by_kind))
        }
      }
  }
}

///|
/// The pre-send sensitive-scan aggregate of an incremental update run (same
/// primitive shape as [`generate_sensitive_scan`]). `None` when the run
/// produced no report (dry run / no change) or attached no aggregate.
pub fn incremental_sensitive_scan(
  report : IncrementalUpdateReport,
) -> (Int32, Array[(String, Int32)])? {
  match report.report {
    None => None
    Some(rendered) =>
      match rendered.sensitive_scan() {
        None => None
        Some(summary) => {
          let by_kind : Array[(String, Int32)] = []
          for pair in summary.by_kind() {
            by_kind.push(pair)
          }
          Some((summary.total(), by_kind))
        }
      }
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
///   * `auto` / `all` — the reachable graph is planned in full (the product
///     requires `--allow-large-repo` alongside `all`; the cli enforces that);
///   * `changed` — degrades to `auto` (no git-diff scope input exists), and the
///     cli must surface `scope_degradation_warning` so the degradation is
///     explicit, never silent;
///   * `packages:<p1,p2,...>` — include list; each entry is an exact package
///     root or a package glob (`*`, `**`, `?`), expanded deterministically by
///     `core:plan`;
///   * `exclude:<p1,p2,...>` — exclude list (same glob semantics).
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
/// The explicit warning text for a `--scope changed` degradation, or `None`
/// when the spec does not degrade.
///
/// Product-spec §5.6: `changed` is only meaningful for incremental update;
/// without a git-diff scope input the planner falls back to `auto`, and that
/// fallback must be visible to the user (M4-12c: no silent degradation).
pub fn scope_degradation_warning(spec : String) -> String? {
  if spec == "changed" {
    Some(
      "scope 'changed' is degraded to 'auto' (no git-diff scope input is available); the whole repository is planned",
    )
  } else {
    None
  }
}

///|
/// `--scope all` requires the explicit `--allow-large-repo` opt-in
/// (product-spec §5.6). Returns the deterministic usage error text when the
/// combination is invalid.
pub fn scope_all_requires_allow_large(
  spec : String,
  allow_large : Bool,
) -> String? {
  if spec == "all" && !allow_large {
    Some(
      "--scope all requires --allow-large-repo (product-spec 5.6: full-range generation must be explicit)",
    )
  } else {
    None
  }
}

// ---------------------------------------------------------------------------
// M4: page cap, package filters and scope classification
// ---------------------------------------------------------------------------

///|
/// The 30-page hard upper bound exported for the entry layer's clamp warning
/// (the planner itself enforces it in `with_max_pages` / `effective_page_cap`).
pub const PAGE_HARD_CAP : Int32 = 30

///|
/// Set the page-count cap (`--max-pages <n>` / `project.max_pages`).
///
/// `0` keeps the automatic policy; a positive value is clamped to the 30-page
/// hard cap inside `core:plan::effective_page_cap`.
pub fn with_max_pages(
  options : GenerateOptions,
  requested : Int32,
) -> GenerateOptions {
  { ..options, max_pages: requested, }
}

///|
/// Copy one string array onto another (MoonBit arrays have no `+` concat).
fn append_strings(target : Array[String], extra : Array[String]) -> Unit {
  for item in extra {
    target.push(item)
  }
}

///|
/// Apply `--package` (force include) and `--exclude-package` (force exclude)
/// on top of the current scope policy.
///
/// The result keeps the base selection (`Auto` when the policy is auto) and
/// then adds every match of `includes`, followed by removing every match of
/// `excludes`; exclusion always wins. Empty filter lists leave the options
/// untouched.
pub fn with_package_filters(
  options : GenerateOptions,
  includes : Array[String],
  excludes : Array[String],
) -> GenerateOptions {
  if includes.length() == 0 && excludes.length() == 0 {
    return options
  }
  let scope = match options.scope {
    @plan.ScopePolicy::Auto =>
      @plan.ScopePolicy::Filtered([], includes, excludes)
    @plan.ScopePolicy::IncludeList(base) =>
      @plan.ScopePolicy::Filtered(base, includes, excludes)
    @plan.ScopePolicy::ExcludeList(base) => {
      let merged : Array[String] = []
      append_strings(merged, base)
      append_strings(merged, excludes)
      @plan.ScopePolicy::Filtered([], includes, merged)
    }
    @plan.ScopePolicy::Filtered(base, base_includes, base_excludes) => {
      let merged_includes : Array[String] = []
      append_strings(merged_includes, base_includes)
      append_strings(merged_includes, includes)
      let merged_excludes : Array[String] = []
      append_strings(merged_excludes, base_excludes)
      append_strings(merged_excludes, excludes)
      @plan.ScopePolicy::Filtered(base, merged_includes, merged_excludes)
    }
  }
  { ..options, scope, }
}

///|
/// Whether a use-case error is a repository-limit rejection (file count, total
/// bytes or single-file size). Product-spec §6.4 maps these to exit code 4,
/// while other inventory errors (path conflicts, reserved names, …) stay at 3.
pub fn usecase_error_is_repo_limit(error : UseCaseError) -> Bool {
  match error {
    @usecases.UseCaseError::Inventory(e) =>
      match e {
        @inventory.InventoryError::TooManyFiles(_, _) => true
        @inventory.InventoryError::RepositoryTooLarge(_, _) => true
        @inventory.InventoryError::FileTooLarge(_, _, _) => true
        _ => false
      }
    _ => false
  }
}

// ---------------------------------------------------------------------------
// M4: coverage.md / coverage.json / .moonwiki/scope.json artifacts
// ---------------------------------------------------------------------------

///|
/// The three scope/coverage artifacts rendered from one plan + coverage pair.
///
/// `json`/`markdown` come from the same `CoverageSummary`; `scope_json` is the
/// `ScopeManifest::to_json` blob. None of the three contains a timestamp, so
/// equal inputs produce byte-identical files.
pub(all) struct CoverageArtifacts {
  json : String
  markdown : String
  scope_json : String
}

///|
/// The deterministic coverage JSON blob (`wiki/coverage.json`).
pub fn coverage_artifacts_json(self : CoverageArtifacts) -> String {
  self.json
}

///|
/// The deterministic coverage Markdown blob (`wiki/coverage.md`).
pub fn coverage_artifacts_markdown(self : CoverageArtifacts) -> String {
  self.markdown
}

///|
/// The deterministic scope manifest JSON blob (`.moonwiki/scope.json`).
pub fn coverage_artifacts_scope_json(self : CoverageArtifacts) -> String {
  self.scope_json
}

///|
/// Map a plan page kind to the deterministic scope score basis points.
///
/// These are the planner's static priority proxies, not the six-factor
/// product-spec §5.6 score (the full scoring model is a documented v0.1
/// deviation recorded in `docs/m4-delivery.md`).
fn scope_score_of_kind(kind : @plan.PageKind) -> Int32 {
  match kind {
    @plan.PageKind::Architecture => 10_000
    @plan.PageKind::Entry => 8_000
    @plan.PageKind::CorePackage => 6_000
    @plan.PageKind::DependencyPackage => 4_000
    @plan.PageKind::ReferencedPackage => 2_000
  }
}

///|
/// Canonical package path for the scope manifest. The repository-root package
/// has an empty internal root; `ScopeManifest` requires non-blank names and `.`
/// is the conventional stable spelling for the root.
fn scope_package_path(package_root : String) -> String {
  if package_root.length() == 0 {
    "."
  } else {
    package_root
  }
}

///|
/// Render the coverage/scope artifact bundle for a generate or update report.
///
/// Deterministic: no clock, no environment, no absolute path. The caller joins
/// the three blobs into the publish transaction (state stays last).
pub fn coverage_artifacts(
  options : GenerateOptions,
  report : GenerateReport,
) -> Result[CoverageArtifacts, SessionError] {
  coverage_artifacts_of(report.plan, report.coverage, report.snapshot, options)
}

///|
/// Render the same bundle for an incremental update report (the update DTO is
/// distinct from `GenerateReport`, so it gets its own entry point).
pub fn coverage_artifacts_for_update(
  options : GenerateOptions,
  report : IncrementalUpdateReport,
) -> Result[CoverageArtifacts, SessionError] {
  coverage_artifacts_of(report.plan, report.coverage, report.snapshot, options)
}

///|
/// Shared renderer behind both report types.
fn coverage_artifacts_of(
  plan : @plan.PlanResult,
  coverage : @reporting.CoverageSummary,
  snapshot : @model.Snapshot,
  options : GenerateOptions,
) -> Result[CoverageArtifacts, SessionError] {
  let selected : Array[String] = []
  let excluded : Array[String] = []
  let excluded_reasons : Array[String] = []
  let scores : Array[@reporting.PackageScore] = []
  for page in plan.pages() {
    let path = scope_package_path(page.package_root().to_string())
    match
      @reporting.PackageScore::make(path, scope_score_of_kind(page.page_kind())) {
      Ok(score) => scores.push(score)
      Err(e) => return Err(InvalidInput(e.message()))
    }
    if page.included() {
      selected.push(path)
    } else {
      excluded.push(path)
      excluded_reasons.push(
        match page.exclude_reason() {
          Some(reason) => reason
          None => "excluded by scope policy"
        },
      )
    }
  }
  let exclusions : Array[@reporting.ScopeExclusion] = []
  let mut i = 0
  while i < excluded.length() {
    match @reporting.ScopeExclusion::make(excluded[i], excluded_reasons[i]) {
      Ok(record) => exclusions.push(record)
      Err(e) => return Err(InvalidInput(e.message()))
    }
    i = i + 1
  }
  // Fixture/test/archive manifests are skipped by package recognition; record
  // them explicitly in the scope explanation instead of dropping them silently.
  for pair in @graph.skipped_package_manifests(snapshot) {
    let fixture_root = scope_package_path(pair.0)
    let mut already = false
    for existing in excluded {
      if existing == fixture_root {
        already = true
      }
    }
    if !already {
      excluded.push(fixture_root)
      match @reporting.ScopeExclusion::make(fixture_root, pair.1) {
        Ok(record) => exclusions.push(record)
        Err(e) => return Err(InvalidInput(e.message()))
      }
    }
  }
  let mode = match options.scope {
    @plan.ScopePolicy::IncludeList(_) => @reporting.ScopeMode::Packages
    @plan.ScopePolicy::Filtered(_, includes, _) =>
      if includes.length() > 0 {
        @reporting.ScopeMode::Packages
      } else {
        @reporting.ScopeMode::Auto
      }
    _ => @reporting.ScopeMode::Auto
  }
  let contracted = match plan.outcome() {
    @plan.PlanOutcome::Full => false
    @plan.PlanOutcome::Partial(_) => true
  }
  let manifest = match
    @reporting.ScopeManifest::make(
      1,
      mode,
      selected,
      exclusions,
      selected.copy(),
      [],
      scores,
      @plan.effective_page_cap(snapshot, options.max_pages),
      contracted,
    ) {
    Ok(m) => m
    Err(e) => return Err(InvalidInput(e.message()))
  }
  Ok(CoverageArtifacts::{
    json: coverage.to_json(),
    markdown: @reporting.coverage_markdown(coverage, Some(manifest)),
    scope_json: manifest.to_json(),
  })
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

///|
/// Apply the `--output-format` policy (`json` default PageIr protocol or
/// explicit `markdown` fallback). Invalid values are an input error.
pub fn with_output_format(
  options : GenerateOptions,
  spec : String,
) -> Result[GenerateOptions, SessionError] {
  match @document.OutputFormat::parse(spec) {
    Ok(format) => Ok({ ..options, output_format: format, })
    Err(e) => Err(InvalidInput(e.message()))
  }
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
  @local.content_digest(markdown)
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
