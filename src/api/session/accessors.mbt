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
/// One planned page entry of the document tree (L1-4): path-style tree id,
/// parent/children links and catalogued document kind, as plain primitives so
/// the cli never imports `core/plan` or `core/document`.
pub(all) struct PlanTreeEntry {
  /// Canonical page id (`overview` for the repository root, otherwise the
  /// package root). Kept stable with schema-v1 workspace state.
  page_id : String
  /// Raw page package root (`""` for the repository root). Matches
  /// `GenerateReport.pages[i].package_root`.
  package_root : String
  /// Path-style slug used for the nested output layout (`overview`,
  /// `architecture/<root>`, `modules/<root>`).
  tree_id : String
  /// Parent tree id, or `None` for the root overview page.
  parent_id : String?
  /// Child tree ids in deterministic plan order.
  children : Array[String]
  /// Catalogued document kind spelling (`overview`, `architecture`, `module`…).
  doc_kind : String
  /// Whether the page survived budgeting and gets a dedicated page.
  included : Bool
  /// Whether the package was merged into its parent as a thin package.
  thin : Bool
}

///|
pub fn PlanTreeEntry::page_id(self : PlanTreeEntry) -> String {
  self.page_id
}

///|
pub fn PlanTreeEntry::package_root(self : PlanTreeEntry) -> String {
  self.package_root
}

///|
pub fn PlanTreeEntry::tree_id(self : PlanTreeEntry) -> String {
  self.tree_id
}

///|
pub fn PlanTreeEntry::parent_id(self : PlanTreeEntry) -> String? {
  self.parent_id
}

///|
pub fn PlanTreeEntry::children(self : PlanTreeEntry) -> Array[String] {
  self.children
}

///|
pub fn PlanTreeEntry::doc_kind(self : PlanTreeEntry) -> String {
  self.doc_kind
}

///|
pub fn PlanTreeEntry::included(self : PlanTreeEntry) -> Bool {
  self.included
}

///|
pub fn PlanTreeEntry::thin(self : PlanTreeEntry) -> Bool {
  self.thin
}

///|
fn plan_tree_entries_of(plan : @plan.PlanResult) -> Array[PlanTreeEntry] {
  let out : Array[PlanTreeEntry] = []
  for page in plan.pages() {
    let root = page.package_root().to_string()
    let page_id = page.page_identity()
    let children : Array[String] = []
    for child in page.children() {
      children.push(child)
    }
    out.push(PlanTreeEntry::{
      page_id,
      package_root: root,
      tree_id: page.tree_page_id(),
      parent_id: page.parent_id(),
      children,
      doc_kind: page.doc_kind().to_string(),
      included: page.included(),
      thin: page.thin(),
    })
  }
  out
}

///|
/// Document tree metadata of every planned page (included and excluded) for a
/// generate report, in plan order.
pub fn generate_plan_tree(report : GenerateReport) -> Array[PlanTreeEntry] {
  plan_tree_entries_of(report.plan)
}

///|
/// Document tree metadata of every planned page for an incremental update
/// report, in plan order.
pub fn incremental_plan_tree(
  report : IncrementalUpdateReport,
) -> Array[PlanTreeEntry] {
  plan_tree_entries_of(report.plan)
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
/// The contract `report.json` blob with the additive `legacy_layout_detected`
/// flag applied (ADR-016). `None` for a dry run.
pub fn report_json_with_legacy_layout(
  report : GenerateReport,
  detected : Bool,
) -> String? {
  match report.report {
    Some(rendered) =>
      Some(rendered.with_legacy_layout_detected(detected).to_json())
    None => None
  }
}

///|
/// Build the persisted citation policy from the run options plus the resolved
/// snapshot commit (ADR-016). Validates and sanitizes through the state schema
/// (credential-free http(s) base, no trailing slash).
pub fn citation_policy_from_options(
  options : GenerateOptions,
  resolved_commit : String?,
) -> Result[WorkspaceCitationPolicy, SessionError] {
  let mode = options.source_link_mode.to_string()
  let remote_base = options.source_link_remote_base
  match
    WorkspaceCitationPolicy::make(
      mode,
      options.output_dir_depth,
      remote_base,
      resolved_commit,
      options.min_source_citation_ratio_bps,
    ) {
    Ok(policy) => Ok(policy)
    Err(e) => Err(InvalidInput(e.message()))
  }
}

///|
/// The snapshot commit of an incremental update (None for a local directory).
pub fn incremental_snapshot_commit(report : IncrementalUpdateReport) -> String? {
  report.snapshot.commit()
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
/// Citation hrefs produced by the default `--source-links relative` renderer
/// (`../path#Lx-Ly`) for every evidence item in `evidence`.
///
/// `mw validate` adds these to its link allowlist so generated pages carrying
/// resolver-produced source links pass validation; any link outside the
/// allowlist is still a forged/model-created link and blocks.
pub fn relative_citation_hrefs(
  evidence : Array[@model.Evidence],
) -> Array[String] {
  relative_citation_hrefs_at_depth(evidence, 1)
}

///|
/// Citation hrefs produced by the relative resolver for a page whose output
/// root sits `out_dir_depth` directories below the repository root and whose
/// page file directory sits `page_dir_depth` directories below that root.
///
/// Uses the same `core:document` depth rule as page rendering so `mw validate`
/// allowlists exactly the hrefs a nested `--out` generated.
pub fn relative_citation_hrefs_for_page(
  evidence : Array[@model.Evidence],
  out_dir_depth : Int32,
  page_dir_depth : Int32,
) -> Array[String] {
  let prefix = @document.relative_source_prefix(out_dir_depth, page_dir_depth)
  citation_hrefs_with_prefix(evidence, prefix)
}

///|
/// Citation hrefs produced by the relative resolver for a page nested `up`
/// directory levels below the repository root (for example `wiki/` plus the
/// page tree directory). `up < 1` behaves like one level.
pub fn relative_citation_hrefs_at_depth(
  evidence : Array[@model.Evidence],
  up : Int32,
) -> Array[String] {
  let prefix = @document.relative_source_prefix(up, 0)
  citation_hrefs_with_prefix(evidence, prefix)
}

///|
/// Resolve every evidence item with the relative resolver carrying `prefix`
/// and return the deterministic, de-duplicated href list.
fn citation_hrefs_with_prefix(
  evidence : Array[@model.Evidence],
  prefix : String,
) -> Array[String] {
  let out : Array[String] = []
  match
    @document.LinkResolver::make(
      @document.SourceLinkMode::Relative,
      relative_prefix=prefix,
    ) {
    Ok(resolver) =>
      for item in evidence {
        match resolver.resolve(item) {
          Ok(citation) =>
            match citation.href() {
              Some(href) => {
                let mut seen = false
                for existing in out {
                  if existing == href {
                    seen = true
                    break
                  }
                }
                if !seen {
                  out.push(href)
                }
              }
              None => ()
            }
          Err(_) => ()
        }
      }
    Err(_) => ()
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
/// Set the per-page model output budget (`--max-output-tokens <n>`).
///
/// `0` keeps the deterministic DocKind/evidence-derived budget (ADR-012 §A);
/// a positive value overrides it and is clamped by
/// `core:document.resolve_page_output_token_budget`.
pub fn with_max_output_tokens(
  options : GenerateOptions,
  requested : Int32,
) -> GenerateOptions {
  { ..options, max_output_tokens: requested, }
}

///|
/// Set the thin-package thresholds (`--thin-max-files` / `--thin-max-bytes`,
/// ADR-013). `0` keeps the built-in default for each field; callers validate
/// the documented ranges at the CLI/config boundary.
pub fn with_thin_thresholds(
  options : GenerateOptions,
  thin_max_files : Int32,
  thin_max_bytes : Int64,
) -> GenerateOptions {
  { ..options, thin_max_files, thin_max_bytes, }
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
/// deviation recorded in `docs/project-status.md`).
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
  legacy_layout_detected? : Bool,
) -> Result[CoverageArtifacts, SessionError] {
  coverage_artifacts_of(
    report.plan,
    report.coverage,
    report.snapshot,
    options,
    legacy_layout_detected?,
  )
}

///|
/// Render the same bundle for an incremental update report (the update DTO is
/// distinct from `GenerateReport`, so it gets its own entry point).
pub fn coverage_artifacts_for_update(
  options : GenerateOptions,
  report : IncrementalUpdateReport,
  legacy_layout_detected? : Bool,
) -> Result[CoverageArtifacts, SessionError] {
  coverage_artifacts_of(
    report.plan,
    report.coverage,
    report.snapshot,
    options,
    legacy_layout_detected?,
  )
}

///|
/// Shared renderer behind both report types.
fn coverage_artifacts_of(
  plan : @plan.PlanResult,
  coverage : @reporting.CoverageSummary,
  snapshot : @model.Snapshot,
  options : GenerateOptions,
  legacy_layout_detected? : Bool,
) -> Result[CoverageArtifacts, SessionError] {
  let selected : Array[String] = []
  let deep : Array[String] = []
  let thin : Array[String] = []
  let excluded : Array[String] = []
  let excluded_reasons : Array[String] = []
  let scores : Array[@reporting.PackageScore] = []
  for page in plan.pages() {
    // ADR-013: thick-package split children share their parent's package_root
    // and are not package identities; the scope manifest counts each package
    // exactly once (the parent page).
    if page.is_split_child() {
      continue
    }
    // ADR-015: the synthetic other-modules index page is not a package; it is
    // described by the scope-contraction fields instead of package lists.
    if page.is_other_modules_index() {
      continue
    }
    let path = scope_package_path(page.package_root().to_string())
    match
      @reporting.PackageScore::make(path, scope_score_of_kind(page.page_kind())) {
      Ok(score) => scores.push(score)
      Err(e) => return Err(InvalidInput(e.message()))
    }
    if page.thin() {
      selected.push(path)
      thin.push(path)
    } else if page.included() {
      selected.push(path)
      deep.push(path)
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
    // A Testing documentation-signal page may legitimately own this root
    // (e.g. a repo `tests` module): the root is then already selected and must
    // not also be listed as excluded.
    let mut already = false
    for existing in selected {
      if existing == fixture_root {
        already = true
      }
    }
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
      deep,
      thin,
      scores,
      @plan.effective_page_cap(snapshot, options.max_pages),
      contracted,
    ) {
    Ok(m) => m
    Err(e) => return Err(InvalidInput(e.message()))
  }
  let plan_visibility = @plan.package_visibility(plan)
  let visibility = match
    @reporting.PackageVisibilitySummary::make_with_listed(
      plan_visibility.recognized(),
      plan_visibility.deep(),
      plan_visibility.thin(),
      plan_visibility.listed(),
    ) {
    Ok(value) => Some(value)
    Err(e) => return Err(InvalidInput(e.message()))
  }
  // ADR-015: scope contraction summary shared with report.json / coverage.md.
  let scope_contracted = @plan.scope_contracted(plan)
  let deep_packages = plan_package_names(@plan.deep_package_roots(plan))
  let thin_packages = plan_package_names(@plan.thin_package_roots(plan))
  let listed_packages = plan_package_names(@plan.listed_package_roots(plan))
  // When the budget could not fit the index page, listed_packages is empty
  // but the excluded product packages still get exact inclusion commands in
  // the coverage.md scope explanation.
  let command_packages = if listed_packages.length() > 0 {
    listed_packages
  } else {
    plan_package_names(@plan.excluded_product_package_roots(plan))
  }
  Ok(CoverageArtifacts::{
    json: coverage.to_json_with_scope(
      visibility, legacy_layout_detected, scope_contracted, deep_packages, thin_packages,
      listed_packages,
    ),
    markdown: @reporting.coverage_markdown_with_scope_summary(
      coverage,
      Some(manifest),
      scope_contracted,
      deep_packages.length(),
      thin_packages.length(),
      command_packages,
    ),
    scope_json: manifest.to_json(),
  })
}

///|
/// Whether the plan contracted the default coverage (ADR-015; additive helper
/// for the CLI dry-run/run_finished output).
pub fn plan_scope_contracted(plan : @plan.PlanResult) -> Bool {
  @plan.scope_contracted(plan)
}

///|
/// Product package roots listed in the included other-modules index page,
/// normalized like the report/scope artifacts (`""` -> ".", sorted).
pub fn plan_listed_packages(plan : @plan.PlanResult) -> Array[String] {
  plan_package_names(@plan.listed_package_roots(plan))
}

///|
/// Normalize raw package-root strings for report/coverage output.
fn plan_package_names(roots : Array[String]) -> Array[String] {
  let out : Array[String] = []
  for root in roots {
    let name = scope_package_path(root)
    let mut seen = false
    for existing in out {
      if existing == name {
        seen = true
        break
      }
    }
    if !seen {
      out.push(name)
    }
  }
  out.sort_by(fn(a, b) { a.compare(b) })
  out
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
  // ADR-016: CLI remote links resolve the commit from the snapshot after the
  // options are built, so a remote base without an explicit commit is valid
  // here as long as the base itself is safe; the app entry still fails closed
  // when the snapshot has no resolved commit.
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
          if mode is @document.SourceLinkMode::Remote {
            match
              @document.LinkResolver::make(
                @document.SourceLinkMode::Relative,
                remote_base=base_value,
              ) {
              Ok(_) =>
                @document.LinkResolver::make(@document.SourceLinkMode::NoLinks)
              Err(e) => Err(e)
            }
          } else {
            @document.LinkResolver::make(mode, remote_base=base_value)
          }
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
/// Apply the `--output-format` policy (ADR-010 §B).
///
/// PageIr JSON is the only page output protocol: Markdown now exists only as
/// the rendering product of PageJson and can never be requested as an
/// unchecked fallback. `markdown` is therefore an input error (CLI exit 2),
/// rejected before any model call or artifact write; unknown values keep the
/// core parser's diagnostic. `OutputFormat::parse("markdown")` is retained
/// for source compatibility and old-state recognition only.
pub fn with_output_format(
  options : GenerateOptions,
  spec : String,
) -> Result[GenerateOptions, SessionError] {
  match @document.OutputFormat::parse(spec) {
    Ok(format) =>
      match format {
        @document.OutputFormat::PageJson =>
          Ok({ ..options, output_format: @document.OutputFormat::PageJson, })
        @document.OutputFormat::Markdown =>
          Err(
            InvalidInput(
              "Markdown 仅作为 PageJson 的渲染产物存在，已退役为独立输出协议；请使用默认的 --output-format json（或省略该参数）。",
            ),
          )
      }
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
  let report = @document.validate_markdown_mermaid(markdown)
  for issue in report.errors() {
    errors.push(issue.detail())
  }
  errors
}

///|
/// Stable category label for a validation code (for entry-layer diagnostics).
fn validation_code_category(code : @document.ValidationCode) -> String {
  match code {
    @document.FactWithoutEvidence
    | @document.UnknownEvidenceId
    | @document.EvidenceRejected
    | @document.InsufficientSources
    | @document.SourcesWaived => "references"
    @document.FrontmatterMissingField
    | @document.FrontmatterTypeMismatch
    | @document.FrontmatterInvalidValue
    | @document.FrontmatterSourcesNotCanonical
    | @document.FrontmatterSystemOverride
    | @document.FrontmatterUnknownField
    | @document.FrontmatterMalformed => "frontmatter"
    @document.UnsafeLink => "links"
    @document.MermaidInvalid | @document.MermaidUnterminated => "mermaid"
    @document.ContractMissingSection
    | @document.ContractMissingDiagram
    | @document.ContractMissingSystemDiagram
    | @document.ContractDiagramWithoutEvidence
    | @document.ContractInsufficientSources
    | @document.ContractTooShort
    | @document.ContractMissingToc
    | @document.ContractTocMismatch
    | @document.ContractPlaceholderSections
    | @document.ContractSectionOrder
    | @document.ContractUnexpectedSection
    | @document.ContractAppendixMisplaced
    | @document.ContractSectionTooShort
    | @document.ContractPlaceholderRatio => "contract"
    // ADR-010 rendered-citation audit codes (additive; WP3 owns the strict
    // diagnostic path in this file, Lead integration prep for WP1 compile).
    @document.CitationMissing
    | @document.CitationLineMissing
    | @document.CitationMismatch
    | @document.CitationIdLeaked => "citation"
  }
}

///|
/// One stable diagnostic per blocking error in a `ValidateReport`, formatted
/// as `<category>: <detail>` (the cli prefixes `error: `).
pub fn validation_error_messages(report : ValidateReport) -> Array[String] {
  let out : Array[String] = []
  for issue in report.merged.errors() {
    out.push(validation_code_category(issue.code()) + ": " + issue.detail())
  }
  out
}

///|
/// One stable diagnostic per warning in a `ValidateReport`, formatted as
/// `<category>: <detail>`.
pub fn validation_warning_messages(report : ValidateReport) -> Array[String] {
  let out : Array[String] = []
  for issue in report.merged.warnings() {
    out.push(validation_code_category(issue.code()) + ": " + issue.detail())
  }
  out
}

///|
/// Page-scope root derived from an output-tree page path or the IR page id.
/// `modules/<root>/<leaf>.md` / `architecture/<root>/...` carry the package
/// root in the tree path; `overview` is the repository root scope; older flat
/// page names fall back to the IR page id.
fn contract_page_root(page_path : String, ir_page_id : String) -> String {
  let normalized = page_path.replace_all(old="\\", new="/")
  let mut last_slash = -1
  let mut i = 0
  while i < normalized.length() {
    if normalized.at(i) == '/' {
      last_slash = i
    }
    i = i + 1
  }
  let dir = if last_slash > 0 {
    normalized[0:last_slash].to_owned()
  } else {
    ""
  }
  if dir == "overview" {
    return ""
  }
  if dir.has_prefix("modules/") {
    return dir[8:dir.length()].to_owned()
  }
  if dir.has_prefix("architecture/") {
    return dir[13:dir.length()].to_owned()
  }
  if ir_page_id == "overview" || ir_page_id.length() == 0 {
    ""
  } else {
    ir_page_id
  }
}

///|
/// Count distinct evidence-usable source paths under `root` in the supplied
/// evidence pool (fixtures/generated/archive paths are excluded, mirroring
/// the page-context builder's usable source opportunity).
fn contract_available_sources(
  evidence : Array[@model.Evidence],
  root : String,
) -> Int32 {
  let seen : Array[String] = []
  for item in evidence {
    let path = item.path().to_string()
    let under = if root.length() == 0 {
      true
    } else {
      path == root || path.has_prefix(root + "/")
    }
    if !under || @graph.is_skipped_evidence_path(path) {
      continue
    }
    let mut duplicate = false
    for existing in seen {
      if existing == path {
        duplicate = true
        break
      }
    }
    if !duplicate {
      seen.push(path)
    }
  }
  seen.length()
}

///|
/// Directory part of a page path (`a/b/c.md` -> `a/b`).
fn contract_page_dir(page_path : String) -> String {
  let normalized = page_path.replace_all(old="\\", new="/")
  let mut last_slash = -1
  let mut i = 0
  while i < normalized.length() {
    if normalized.at(i) == '/' {
      last_slash = i
    }
    i = i + 1
  }
  if last_slash > 0 {
    normalized[0:last_slash].to_owned()
  } else {
    ""
  }
}

///|
/// Strip a trailing `-<digits>` uniquifying suffix.
fn contract_strip_numeric_suffix(segment : String) -> String? {
  let n = segment.length()
  let mut i = n - 1
  while i >= 0 {
    let c = segment.at(i)
    if c >= '0' && c <= '9' {
      i = i - 1
    } else if c == '-' && i < n - 1 && i > 0 {
      return Some(segment[0:i].to_owned())
    } else {
      return None
    }
  }
  None
}

///|
/// Split-child scope `(parent_root, child_segment)` for a page, or `None`.
/// A split child's IR identity equals its output tree directory and starts
/// with `modules/` (ADR-013); the real directory is resolved by stripping a
/// uniquifying numeric suffix when no evidence path lives under the candidate.
fn contract_split_child_scope(
  page_path : String,
  ir_page_id : String,
  evidence : Array[@model.Evidence],
) -> (String, String)? {
  let dir = contract_page_dir(page_path)
  if dir.length() == 0 || dir != ir_page_id || !dir.has_prefix("modules/") {
    return None
  }
  let rel = dir[8:dir.length()].to_owned()
  let mut last_slash = -1
  let mut i = 0
  while i < rel.length() {
    if rel.at(i) == '/' {
      last_slash = i
    }
    i = i + 1
  }
  if last_slash <= 0 {
    return None
  }
  let parent_root = rel[0:last_slash].to_owned()
  let candidate = rel[last_slash + 1:].to_owned()
  let mut seg = candidate
  let mut attempts = 0
  while attempts < 32 {
    let prefix = parent_root + "/" + seg + "/"
    let mut found = false
    for item in evidence {
      let path = item.path().to_string()
      if path == parent_root + "/" + seg || path.has_prefix(prefix) {
        found = true
        break
      }
    }
    if found {
      break
    }
    match contract_strip_numeric_suffix(seg) {
      Some(base) =>
        if base.length() > 0 && base != seg {
          seg = base
          attempts = attempts + 1
        } else {
          break
        }
      None => break
    }
  }
  Some((parent_root, seg))
}

///|
/// Count distinct evidence paths in a split child's evidence scope: its real
/// subdirectory plus direct package-root shared files (ADR-013).
fn contract_split_child_available_sources(
  evidence : Array[@model.Evidence],
  parent_root : String,
  seg : String,
) -> Int32 {
  let seen : Array[String] = []
  let child_root = parent_root + "/" + seg
  for item in evidence {
    let path = item.path().to_string()
    if @graph.is_skipped_evidence_path(path) {
      continue
    }
    let mut under = path == child_root || path.has_prefix(child_root + "/")
    if !under && path.has_prefix(parent_root + "/") {
      let rest = path[parent_root.length() + 1:].to_owned()
      match rest.find("/") {
        None => under = true
        Some(_) => ()
      }
    }
    if !under {
      continue
    }
    let mut duplicate = false
    for existing in seen {
      if existing == path {
        duplicate = true
        break
      }
    }
    if !duplicate {
      seen.push(path)
    }
  }
  seen.length()
}

///|
/// Whether a document validation code belongs to the page-contract family.
fn is_page_contract_code(code : @document.ValidationCode) -> Bool {
  match code {
    @document.ContractMissingSection
    | @document.ContractMissingDiagram
    | @document.ContractMissingSystemDiagram
    | @document.ContractDiagramWithoutEvidence
    | @document.ContractInsufficientSources
    | @document.ContractTooShort
    | @document.ContractMissingToc
    | @document.ContractTocMismatch
    | @document.ContractPlaceholderSections
    | @document.ContractSectionOrder
    | @document.ContractUnexpectedSection
    | @document.ContractAppendixMisplaced
    | @document.ContractSectionTooShort
    | @document.ContractPlaceholderRatio => true
    _ => false
  }
}

///|
/// Run the page contract for one content page under strict validation.
///
/// The document kind is derived deterministically from the output-tree page
/// path (falling back to the IR page id for legacy flat layouts); source
/// availability is computed from the page's package-root scope in the evidence
/// pool so tiny packages are measured against what they can honestly cite.
/// Returns `None` when the sidecar is not parseable as strict PageIr.
fn page_contract_report(
  page_path : String,
  markdown : String,
  ir_json : String,
  evidence : Array[@model.Evidence],
  available_override : Int32?,
  compact_min_chars? : Int32,
) -> @document.ValidationReport? {
  let ir = match @document.PageIr::parse_json(ir_json) {
    Ok(value) => value
    Err(_) => return None
  }
  let doc_kind = match @document.doc_kind_for_tree_path(page_path) {
    Some(kind) => kind
    None =>
      if ir.page_id() == "overview" || ir.page_id().length() == 0 {
        @document.DocKind::Overview
      } else {
        @document.DocKind::Module
      }
  }
  let available = match available_override {
    Some(value) => value
    None =>
      match contract_split_child_scope(page_path, ir.page_id(), evidence) {
        Some(pair) =>
          contract_split_child_available_sources(evidence, pair.0, pair.1)
        None => {
          let root = contract_page_root(page_path, ir.page_id())
          contract_available_sources(evidence, root)
        }
      }
  }
  Some(
    @document.validate_page_contract(
      ir,
      doc_kind,
      markdown~,
      evidence~,
      available_sources=available,
      compact_min_chars?,
    ),
  )
}

///|
/// The IR page identity recorded in a sidecar JSON, or `None` when the JSON is
/// not a parseable strict PageIr. Additive helper for the entry layer to match
/// validated pages with persisted workspace state (ADR-013).
pub fn ir_page_id_of(ir_json : String) -> String? {
  match @document.PageIr::parse_json(ir_json) {
    Ok(ir) => Some(ir.page_id())
    Err(_) => None
  }
}

///|
/// Count the distinct evidence-pool source paths that belong to the validated
/// page's persisted state dependency scope (ADR-013). This mirrors the
/// generation-side page-contract `usable_sources` count (distinct evidence
/// paths in the page scope) for split children and split parents without
/// changing non-split page strict validation.
pub fn available_sources_from_state(
  ir_json : String,
  evidence : Array[@model.Evidence],
  state_pages : Array[WorkspaceStatePage],
) -> Int32? {
  match ir_page_id_of(ir_json) {
    Some(identity) => {
      let mut found : Int32? = None
      for page in state_pages {
        if page.page_id == identity && found == None {
          let seen : Array[String] = []
          for item in evidence {
            let path = item.path().to_string()
            let mut in_scope = false
            for dep in page.deps {
              if dep.path == path {
                in_scope = true
                break
              }
            }
            if !in_scope {
              continue
            }
            let mut duplicate = false
            for existing in seen {
              if existing == path {
                duplicate = true
                break
              }
            }
            if !duplicate {
              seen.push(path)
            }
          }
          found = Some(seen.length())
        }
      }
      found
    }
    None => None
  }
}

///|
/// Contract diagnostics for one content page under strict validation.
///
/// Only contract-family blocking findings are returned; frontmatter/link/
/// Mermaid findings stay with their dedicated validators.
fn contract_errors_impl(
  page_path : String,
  markdown : String,
  ir_json : String,
  evidence : Array[@model.Evidence],
  available_override : Int32?,
  compact_min_chars? : Int32,
) -> Array[String] {
  let report = match
    page_contract_report(
      page_path,
      markdown,
      ir_json,
      evidence,
      available_override,
      compact_min_chars?,
    ) {
    Some(value) => value
    None => return []
  }
  let out : Array[String] = []
  for issue in report.errors() {
    if is_page_contract_code(issue.code()) {
      out.push(issue.detail())
    }
  }
  out
}

///|
pub fn page_contract_errors(
  page_path : String,
  markdown : String,
  ir_json : String,
  evidence : Array[@model.Evidence],
) -> Array[String] {
  contract_errors_impl(page_path, markdown, ir_json, evidence, None)
}

///|
/// Contract errors with an explicit page-scope available-source count
/// (additive, ADR-013). Used by `mw validate --strict` when persisted state
/// records the exact scoped dependencies of split child/parent pages.
pub fn page_contract_errors_with_available_sources(
  page_path : String,
  markdown : String,
  ir_json : String,
  evidence : Array[@model.Evidence],
  available_sources : Int32,
) -> Array[String] {
  contract_errors_impl(
    page_path,
    markdown,
    ir_json,
    evidence,
    Some(available_sources),
  )
}

///|
/// Contract errors with an explicit page-scope available-source count and the
/// persisted compact contract floor (additive, ADR-027). Used by
/// `mw validate --strict` so a page generated with a compact output budget is
/// re-checked against the same effective contract the prompt declared.
pub fn page_contract_errors_with_available_sources_and_compact_min(
  page_path : String,
  markdown : String,
  ir_json : String,
  evidence : Array[@model.Evidence],
  available_sources : Int32,
  compact_min_chars? : Int32,
) -> Array[String] {
  contract_errors_impl(
    page_path,
    markdown,
    ir_json,
    evidence,
    Some(available_sources),
    compact_min_chars?,
  )
}

///|
/// Compact contract floor persisted for the page whose sidecar is `ir_json`
/// (additive, ADR-027); `None` for full-contract or older state entries.
pub fn compact_min_chars_from_state(
  ir_json : String,
  state_pages : Array[WorkspaceStatePage],
) -> Int32? {
  match ir_page_id_of(ir_json) {
    Some(identity) => {
      for page in state_pages {
        if page.page_id == identity {
          return page.compact_min_chars
        }
      }
      None
    }
    None => None
  }
}

///|
/// Non-blocking contract warnings for one content page under strict validation
/// (additive accessor; `page_contract_errors` keeps its frozen behaviour).
///
/// `mw validate --strict` treats these warnings as failures (exit 6) while a
/// normal generate/validate run only records them, so a page that is complete
/// except for renderer placeholder sections is published with a warning but
/// never accepted as strict-valid.
fn contract_warnings_impl(
  page_path : String,
  markdown : String,
  ir_json : String,
  evidence : Array[@model.Evidence],
  available_override : Int32?,
) -> Array[String] {
  let report = match
    page_contract_report(
      page_path, markdown, ir_json, evidence, available_override,
    ) {
    Some(value) => value
    None => return []
  }
  let out : Array[String] = []
  for issue in report.warnings() {
    if is_page_contract_code(issue.code()) {
      out.push(issue.detail())
    }
  }
  out
}

///|
pub fn page_contract_warnings(
  page_path : String,
  markdown : String,
  ir_json : String,
  evidence : Array[@model.Evidence],
) -> Array[String] {
  contract_warnings_impl(page_path, markdown, ir_json, evidence, None)
}

///|
/// Contract warnings with an explicit page-scope available-source count
/// (additive, ADR-013).
pub fn page_contract_warnings_with_available_sources(
  page_path : String,
  markdown : String,
  ir_json : String,
  evidence : Array[@model.Evidence],
  available_sources : Int32,
) -> Array[String] {
  contract_warnings_impl(
    page_path,
    markdown,
    ir_json,
    evidence,
    Some(available_sources),
  )
}

///|
/// Strict frontmatter check for a rendered page: the leading frontmatter block
/// must be present, terminated and valid by shape. Returns one detail string
/// per issue (empty when the page frontmatter is valid).
pub fn frontmatter_shape_errors(markdown : String) -> Array[String] {
  let out : Array[String] = []
  let report = @document.validate_rendered_frontmatter_shape(markdown)
  for issue in report.errors() {
    out.push(issue.detail())
  }
  for issue in report.warnings() {
    out.push(issue.detail())
  }
  out
}

// ---------------------------------------------------------------------------
// Rendered-citation audit (ADR-010 §F, additive)
// ---------------------------------------------------------------------------

///|
/// True when `text` contains `marker` without a preceding backslash escape.
///
/// Used only to classify rendered link labels/hrefs, so model text that the
/// renderer escaped can never fake a citation shape.
fn citation_contains_unescaped(text : String, marker : String) -> Bool {
  let n = text.length()
  let m = marker.length()
  if m == 0 || n < m {
    return false
  }
  let mut i = 0
  while i + m <= n {
    let mut matched = true
    let mut j = 0
    while j < m {
      if text.at(i + j) != marker.at(j) {
        matched = false
        break
      }
      j = j + 1
    }
    if matched && (i == 0 || text.at(i - 1) != '\\') {
      return true
    }
    i = i + 1
  }
  false
}

///|
/// True when `line[colon:]` starts with the line-range shape
/// `:L<digits>-L<digits>`.
fn citation_range_at(line : String, colon : Int32) -> Bool {
  let n = line.length()
  if colon < 0 ||
    colon + 1 >= n ||
    line.at(colon) != ':' ||
    line.at(colon + 1) != 'L' {
    return false
  }
  let mut i = colon + 2
  let mut digits = 0
  while i < n && line.at(i) >= '0' && line.at(i) <= '9' {
    i = i + 1
    digits = digits + 1
  }
  if digits == 0 || i + 1 >= n || line.at(i) != '-' || line.at(i + 1) != 'L' {
    return false
  }
  i = i + 2
  digits = 0
  while i < n && line.at(i) >= '0' && line.at(i) <= '9' {
    i = i + 1
    digits = digits + 1
  }
  digits > 0
}

///|
/// Text shape of one rendered body line for resolver inference:
/// `(has_citation_link, has_bare_label)`.
///
/// A citation-shaped link is `[label](target)` whose label carries an
/// unescaped `:L` or whose target carries an unescaped `#L` (relative,
/// remote or malformed citation shapes). A bare label is `path:Lstart-Lend`
/// outside every link span.
fn citation_line_shape(line : String) -> (Bool, Bool) {
  let n = line.length()
  let spans : Array[(Int32, Int32)] = []
  let mut has_citation_link = false
  let mut cursor = 0
  while cursor < n {
    let mut sep = -1
    let mut i = cursor
    while i + 1 < n {
      if line.at(i) == ']' && line.at(i + 1) == '(' {
        sep = i
        break
      }
      i = i + 1
    }
    if sep < 0 {
      break
    }
    let mut open = -1
    let mut j = sep - 1
    while j >= cursor {
      if line.at(j) == '[' && !(j > 0 && line.at(j - 1) == '\\') {
        open = j
        break
      }
      j = j - 1
    }
    if open < 0 {
      cursor = sep + 2
      continue
    }
    let label = line[open + 1:sep].to_owned()
    let target_start = sep + 2
    let mut close = -1
    let mut k = target_start
    while k < n {
      if line.at(k) == ')' {
        close = k
        break
      }
      k = k + 1
    }
    let mut target = ""
    let mut end = n
    if close >= 0 {
      target = line[target_start:close].to_owned()
      end = close + 1
    } else {
      target = line[target_start:n].to_owned()
    }
    if citation_contains_unescaped(label, ":L") ||
      citation_contains_unescaped(target, "#L") {
      has_citation_link = true
    }
    spans.push((open, end))
    cursor = if end > open { end } else { open + 1 }
  }
  let mut has_bare_label = false
  let mut bi = 0
  while bi < n && !has_bare_label {
    let mut in_span = false
    for (start, end) in spans {
      if bi >= start && bi < end {
        in_span = true
        break
      }
    }
    if !in_span &&
      line.at(bi) == ':' &&
      (bi == 0 || line.at(bi - 1) != '\\') &&
      citation_range_at(line, bi) {
      has_bare_label = true
    }
    bi = bi + 1
  }
  (has_citation_link, has_bare_label)
}

///|
/// The fence opening run at the start of a trimmed line:
/// `(fence_char, run_length)`, or `(0, 0)` when the line does not open a
/// fenced code block. Mirrors the audit's `build_markdown_view` rule.
fn citation_fence_open(trimmed : String) -> (Int32, Int32) {
  let n = trimmed.length()
  if n < 3 {
    return (0, 0)
  }
  let first = trimmed.at(0).to_int()
  if first != 96 && first != 126 {
    return (0, 0)
  }
  let mut run = 0
  while run < n && trimmed.at(run).to_int() == first {
    run = run + 1
  }
  if run < 3 {
    return (0, 0)
  }
  (first, run)
}

///|
/// CommonMark fence closure: only a run of the same fence character with at
/// least the opening length (and only whitespace after it) closes the fence.
/// A literal triple-backtick line inside a four-backtick code block therefore
/// never toggles the fence.
fn citation_fence_closes(
  trimmed : String,
  fence_char : Int32,
  fence_len : Int32,
) -> Bool {
  let n = trimmed.length()
  let mut run = 0
  while run < n && trimmed.at(run).to_int() == fence_char {
    run = run + 1
  }
  if run < fence_len {
    return false
  }
  let mut rest = run
  while rest < n {
    let code = trimmed.at(rest).to_int()
    if code != 32 && code != 9 {
      return false
    }
    rest = rest + 1
  }
  true
}

///|
/// Rendered body lines of `markdown`: the leading frontmatter block and every
/// fenced code block are dropped, matching what the citation audit ignores.
///
/// Fences are tracked by character and opening length (CommonMark rule), so a
/// code block whose literal text contains ``` lines (rendered by the system
/// with a longer fence) never leaks its interior into resolver inference.
fn citation_body_lines(markdown : String) -> Array[String] {
  let lines : Array[String] = []
  for raw in markdown.split("\n") {
    lines.push(raw.to_owned())
  }
  let out : Array[String] = []
  let mut i = 0
  if lines.length() > 0 && lines[0].trim().to_owned() == "---" {
    let mut close = -1
    let mut fm = 1
    while fm < lines.length() {
      if lines[fm].trim().to_owned() == "---" {
        close = fm
        break
      }
      fm = fm + 1
    }
    // An unterminated leading fence is not frontmatter for the audit either:
    // only a closed block is skipped.
    if close >= 0 {
      i = close + 1
    }
  }
  let mut in_fence = false
  let mut fence_char = 0
  let mut fence_len = 0
  while i < lines.length() {
    let trimmed = lines[i].trim().to_owned()
    if !in_fence {
      let (ch, run) = citation_fence_open(trimmed)
      if run >= 3 {
        in_fence = true
        fence_char = ch
        fence_len = run
      } else {
        out.push(lines[i])
      }
    } else if citation_fence_closes(trimmed, fence_char, fence_len) {
      in_fence = false
      fence_char = 0
      fence_len = 0
    }
    i = i + 1
  }
  out
}

///|
/// Resolver used to audit one rendered page when the workspace does not record
/// the original `--source-links` policy (state schema v1 has no such field).
///
/// ADR-010 §F page shapes:
///   * only bare `path:Lstart-Lend` labels: `none` (`--source-links none`);
///   * at least one citation-shaped link: `relative` with the depth-aware
///     prefix the generator used. Remote links and mixed bare/link pages fail
///     closed here because the CLI cannot reconstruct a remote base/commit and
///     cannot audit mixed shapes as clean;
///   * no citation token at all: `relative` (the audit then reports missing
///     sources for any IR citation).
fn citation_audit_resolver_for_page(
  markdown : String,
  out_dir_depth : Int32,
  page_dir_depth : Int32,
) -> Result[@document.LinkResolver, @document.DocumentError] {
  let mut has_citation_link = false
  let mut has_bare_label = false
  for line in citation_body_lines(markdown) {
    let (link, bare) = citation_line_shape(line)
    if link {
      has_citation_link = true
    }
    if bare {
      has_bare_label = true
    }
  }
  if !has_citation_link && has_bare_label {
    @document.LinkResolver::make(@document.SourceLinkMode::NoLinks)
  } else {
    let prefix = @document.relative_source_prefix(out_dir_depth, page_dir_depth)
    @document.LinkResolver::make(
      @document.SourceLinkMode::Relative,
      relative_prefix=prefix,
    )
  }
}

///|
/// Rendered-citation audit errors for one content page (ADR-010 §F, additive).
///
/// Rebuilds the check from the page IR sidecar, the rendered Markdown and the
/// caller's evidence pool, and returns one stable
/// `"<code> at <location>: <detail>"` line per blocking finding in the
/// audit's deterministic order (empty when the page is clean). Warnings are
/// ignored.
///
/// The resolver is inferred from the rendered page
/// ([citation_audit_resolver_for_page]) because workspace state schema v1 does
/// not record the original `--source-links` policy; remote links cannot be
/// reconstructed by the CLI and therefore fail closed as mismatches. An
/// unparseable IR sidecar returns `[]`: that page is already reported
/// `unverified` by the reference/frontmatter paths.
///
/// `out_dir_depth` is the `--out` depth and `page_dir_depth` the page
/// file's directory depth below that root, so relative citations are checked
/// against exactly the prefix the generator rendered with. `page_path` is the
/// caller's output-tree page identity (the CLI prefixes diagnostics with it).
pub fn rendered_citation_errors_for_page(
  page_path : String,
  markdown : String,
  ir_json : String,
  evidence : Array[@model.Evidence],
  out_dir_depth : Int32,
  page_dir_depth : Int32,
) -> Array[String] {
  rendered_citation_errors_for_page_with_policy(
    page_path,
    markdown,
    ir_json,
    evidence,
    out_dir_depth,
    page_dir_depth,
    None,
  )
}

///|
/// Resolve a `LinkResolver` from the persisted citation policy (ADR-016).
///
/// Relative uses the recorded `output_dir_depth` with the page depth rule;
/// remote uses the recorded credential-free base and resolved commit; none is
/// plain text. Incomplete coordinates fail closed with `UnsafeLink`.
fn citation_resolver_for_policy(
  policy : WorkspaceCitationPolicy,
  page_dir_depth : Int32,
) -> Result[@document.LinkResolver, String] {
  let result = match policy.mode {
    "none" => @document.LinkResolver::make(@document.SourceLinkMode::NoLinks)
    "relative" => {
      let prefix = @document.relative_source_prefix(
        policy.output_dir_depth,
        page_dir_depth,
      )
      @document.LinkResolver::make(
        @document.SourceLinkMode::Relative,
        relative_prefix=prefix,
      )
    }
    "remote" =>
      match (policy.remote_base, policy.resolved_commit) {
        (Some(base), Some(commit)) =>
          @document.LinkResolver::make(
            @document.SourceLinkMode::Remote,
            commit~,
            remote_base=base,
          )
        (None, _) => return Err("citation policy remote_base is missing")
        (_, None) => return Err("citation policy resolved_commit is missing")
      }
    _ => return Err("citation policy mode is not supported")
  }
  match result {
    Ok(resolver) => Ok(resolver)
    Err(e) => Err(e.message())
  }
}

///|
/// Rendered-citation audit errors for one page under an optional persisted
/// citation policy (ADR-016).
///
/// With a policy the resolver is built from the recorded mode/base/commit and
/// `output_dir_depth` (no page-shape guessing); an incomplete policy fails
/// closed as `citation_mismatch` at `workspace-state`. Without a policy (old
/// state) it falls back to the page-shape inference of
/// [rendered_citation_errors_for_page]; mixed shapes that cannot be
/// reconstructed fail closed through the audit's own mismatch rules.
pub fn rendered_citation_errors_for_page_with_policy(
  page_path : String,
  markdown : String,
  ir_json : String,
  evidence : Array[@model.Evidence],
  out_dir_depth : Int32,
  page_dir_depth : Int32,
  policy : WorkspaceCitationPolicy?,
) -> Array[String] {
  let _ = page_path
  let ir = match @document.PageIr::parse_json(ir_json) {
    Ok(value) => value
    Err(_) => return []
  }
  let resolver = match policy {
    Some(recorded) =>
      match citation_resolver_for_policy(recorded, page_dir_depth) {
        Ok(value) => value
        Err(e) => return ["citation_mismatch at workspace-state: " + e]
      }
    None =>
      match
        citation_audit_resolver_for_page(
          markdown, out_dir_depth, page_dir_depth,
        ) {
        Ok(value) => value
        Err(_) => return []
      }
  }
  let report = @document.validate_rendered_citations(
    ir, markdown, evidence, resolver,
  )
  let out : Array[String] = []
  for issue in report.errors() {
    out.push(
      issue.code().to_string() +
      " at " +
      issue.location() +
      ": " +
      issue.detail(),
    )
  }
  out
}

///|
/// Whether a generated page body still matches the persisted content hash
/// (manual-edit detection for validate hints, ADR-016).
pub fn page_matches_recorded_hash(
  markdown : String,
  recorded_hash : String?,
) -> Bool {
  match recorded_hash {
    Some(hash) => @local.content_digest(markdown) == hash
    None => true
  }
}

// ---------------------------------------------------------------------------
// Source-citation-ratio gate (ADR-017, additive)
// ---------------------------------------------------------------------------

///|
/// Parse a citation ratio spelling (`0.6`, `1`, `.5`) into basis points
/// (0..10000); `None` for anything outside `[0, 1]` or non-numeric.
pub fn parse_citation_ratio_bps(text : String) -> Int32? {
  @usecases.parse_citation_ratio_bps(text)
}

///|
/// Stable diagnostic category of an aggregate citation-gate code (ADR-017):
/// `citation_source_ratio_low` belongs to the `citation` family, matching the
/// four rendered-citation audit codes.
pub fn citation_gate_code_category(code : String) -> String {
  if code == @reporting.CITATION_SOURCE_RATIO_LOW_CODE {
    "citation"
  } else {
    ""
  }
}

///|
/// Page-scoped evidence pool for the gate: evidence under the page package
/// root, excluding skipped fixture/generated/archive paths.
fn citation_gate_page_evidence(
  evidence : Array[@model.Evidence],
  root : String,
) -> Array[@model.Evidence] {
  let out : Array[@model.Evidence] = []
  for item in evidence {
    let path = item.path().to_string()
    let under = if root.length() == 0 {
      true
    } else {
      path == root || path.has_prefix(root + "/")
    }
    if !under || @graph.is_skipped_evidence_path(path) {
      continue
    }
    out.push(item)
  }
  out
}

///|
/// Aggregate ADR-017 source-citation-ratio gate for `mw validate --strict`.
///
/// Rebuilds the generate/update calibre from each content page's parseable
/// PageIr sidecar, the document kind derived from the output-tree path, the
/// page-scoped evidence pool (evidence under the page package root, skipped
/// paths excluded) and the snapshot. Returns `(passed, detail)`: on failure
/// `detail` is the stable aggregate diagnostic
/// `citation_source_ratio_low at aggregate: ...` (aggregate numbers only).
/// `threshold_bps` 0 explicitly disables the gate; pages without a parseable
/// IR sidecar are skipped here because strict already fails them as unverified.
pub fn strict_citation_source_ratio_gate(
  page_paths : Array[String],
  ir_jsons : Array[String],
  evidence : Array[@model.Evidence],
  snapshot : @model.Snapshot,
  threshold_bps : Int32,
) -> (Bool, String) {
  let gate_pages : Array[@reporting.CitationGatePage] = []
  let n = if page_paths.length() < ir_jsons.length() {
    page_paths.length()
  } else {
    ir_jsons.length()
  }
  let mut i = 0
  while i < n {
    let page_path = page_paths[i]
    let ir_json = ir_jsons[i]
    i = i + 1
    let ir = match @document.PageIr::parse_json(ir_json) {
      Ok(value) => value
      Err(_) => continue
    }
    let doc_kind = match @document.doc_kind_for_tree_path(page_path) {
      Some(kind) => kind
      None =>
        if ir.page_id() == "overview" || ir.page_id().length() == 0 {
          @document.DocKind::Overview
        } else {
          @document.DocKind::Module
        }
    }
    let root = contract_page_root(page_path, ir.page_id())
    let pool = citation_gate_page_evidence(evidence, root)
    let metrics = match
      @usecases.citation_metrics_of(ir, snapshot, pool, page_path) {
      Ok(value) => value
      Err(_) => continue
    }
    match @usecases.citation_gate_page_of(page_path, doc_kind, pool, metrics) {
      Ok(gate_page) => gate_pages.push(gate_page)
      Err(_) => ()
    }
  }
  match @usecases.evaluate_citation_gate(threshold_bps, gate_pages) {
    Ok(gate) =>
      if gate.passed() {
        (true, "")
      } else {
        (false, gate.failure_detail())
      }
    Err(e) => (false, "citation_source_ratio_low at aggregate: " + e.message())
  }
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

///|
/// The incremental update `report.json` blob with the additive
/// `legacy_layout_detected` flag applied (ADR-016).
pub fn incremental_report_json_with_legacy_layout(
  report : IncrementalUpdateReport,
  detected : Bool,
) -> String? {
  match report.report {
    Some(rendered) =>
      Some(rendered.with_legacy_layout_detected(detected).to_json())
    None => None
  }
}

///|
/// Citation hrefs for one page resolved under a persisted citation policy
/// (ADR-016). Used by `mw validate` to build the link allowlist from the
/// recorded policy instead of guessing: relative uses the recorded
/// `output_dir_depth` + page depth, remote uses the recorded base + commit,
/// none yields no hrefs.
pub fn citation_hrefs_for_policy(
  evidence : Array[@model.Evidence],
  policy : WorkspaceCitationPolicy,
  page_dir_depth : Int32,
) -> Array[String] {
  let out : Array[String] = []
  match citation_resolver_for_policy(policy, page_dir_depth) {
    Ok(resolver) =>
      match resolver.mode() {
        @document.SourceLinkMode::NoLinks => ()
        _ =>
          for item in evidence {
            match resolver.resolve(item) {
              Ok(citation) =>
                match citation.href() {
                  Some(href) => {
                    let mut seen = false
                    for existing in out {
                      if existing == href {
                        seen = true
                        break
                      }
                    }
                    if !seen {
                      out.push(href)
                    }
                  }
                  None => ()
                }
              Err(_) => ()
            }
          }
      }
    Err(_) => ()
  }
  out
}
