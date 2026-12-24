///|
/// Scope selection policy for the planner.
///
/// `Auto` means include every recognised package that passes inventory
/// filtering; `IncludeList` restricts to an explicit set of package roots
/// (strings parsed by `@graph.PackagePath::parse`, silently ignored if a
/// root is absent from the graph); `ExcludeList` drops listed roots while
/// keeping everything else that `Auto` would include.
///
/// `IncludeList` / `ExcludeList` / `Filtered` entries may be globs
/// (`*`, `**`, `?`) matched against the canonical package-root string; a
/// pattern without glob characters keeps the exact-root semantics.
#derive(Eq, Debug)
pub(all) enum ScopePolicy {
  /// Include every recognised package in graph order.
  Auto
  /// Include only these explicit package roots / package globs (missing roots
  /// are ignored).
  IncludeList(Array[String])
  /// Exclude these package roots / package globs from the default scope.
  ExcludeList(Array[String])
  /// Force-include / force-exclude composition on top of a base scope.
  ///
  /// The first list is the base selection (empty = `Auto`, i.e. every
  /// recognised package); `includes` adds matching packages, then `excludes`
  /// removes matching packages. Exclusion always wins over inclusion.
  Filtered(Array[String], Array[String], Array[String])
}

///|
/// Hard budget caps for a single planning run.
///
/// All three limits are inclusive; exceeding any one triggers monotonic
/// shrinking. A limit of `0` means "no cap" for that dimension, so callers
/// can opt out of token / cost / page limits independently.
#derive(Eq, Debug)
pub struct BudgetLimit {
  /// Maximum total tokens across all included pages (`0` = unlimited).
  max_tokens : Int64
  /// Maximum total cost in cents (`0` = unlimited).
  max_cost_cents : Int64
  /// Maximum number of included pages (`0` = unlimited).
  max_pages : Int32
}

///|
/// Build an explicit budget. Use `0` for any dimension you want unlimited.
pub fn BudgetLimit::make(
  max_tokens : Int64,
  max_cost_cents : Int64,
  max_pages : Int32,
) -> BudgetLimit {
  BudgetLimit::{ max_tokens, max_cost_cents, max_pages, }
}

///|
/// The default budget used when the caller supplies no limits.
///
/// Values are generous enough to cover typical repositories (a million
/// tokens, ten thousand cents = \$100, and five hundred pages) but still
/// give the planner room to demonstrate shrinking on pathological inputs.
pub fn BudgetLimit::default() -> BudgetLimit {
  BudgetLimit::{
    max_tokens: 1_000_000,
    max_cost_cents: 10_000,
    max_pages: 500,
  }
}

///|
/// No token cap for this run.
pub fn BudgetLimit::unlimited() -> BudgetLimit {
  BudgetLimit::{ max_tokens: 0, max_cost_cents: 0, max_pages: 0, }
}

///|
/// The token cap (inclusive). `0` means unlimited.
pub fn BudgetLimit::max_tokens(self : BudgetLimit) -> Int64 {
  self.max_tokens
}

///|
/// The cost cap in cents (inclusive). `0` means unlimited.
pub fn BudgetLimit::max_cost_cents(self : BudgetLimit) -> Int64 {
  self.max_cost_cents
}

///|
/// The page cap (inclusive). `0` means unlimited.
pub fn BudgetLimit::max_pages(self : BudgetLimit) -> Int32 {
  self.max_pages
}

///|
/// Logical classification of a planned page, used to pick priority and
/// token multipliers.
///
/// - `Architecture`: the workspace root (or the repository root when no
///   workspace is detected); gets the highest priority and a 1.5× token
///   multiplier.
/// - `Entry`: a package with a recognised entry point (`main`, `index`,
///   `server`, `app`, `cli`); priority 2 and 1.3× multiplier.
/// - `CorePackage`: a direct dependency of an entry / architecture
///   package; priority 3 and 1.0× multiplier.
/// - `DependencyPackage`: a package that other recognised packages depend
///   on; priority 4 and 1.0× multiplier.
/// - `ReferencedPackage`: everything else that remains after scope
///   filtering; priority 5 and 1.0× multiplier.
#derive(Eq, Debug)
pub(all) enum PageKind {
  Architecture
  Entry
  CorePackage
  DependencyPackage
  ReferencedPackage
}

///|
/// Multiplier applied to the base byte estimate of a page kind.
/// Architecture gets 1.5×, entries 1.3×, everything else 1.0×.
pub fn PageKind::token_multiplier(self : PageKind) -> Double {
  match self {
    Architecture => 1.5
    Entry => 1.3
    _ => 1.0
  }
}

///|
/// Static priority rank (smaller is higher). Architecture is always
/// first, then entries, core deps, dependency packages, referenced packages.
pub fn PageKind::priority_rank(self : PageKind) -> Int32 {
  match self {
    Architecture => 1
    Entry => 2
    CorePackage => 3
    DependencyPackage => 4
    ReferencedPackage => 5
  }
}

///|
/// One package-level page produced by the planner, regardless of whether
/// it is currently included in the final plan.
///
/// `included` indicates whether the page survived budgeting; when false
/// `exclude_reason` carries a short, human-readable rationale.
#derive(Eq, Debug)
pub struct PagePlan {
  /// Package root this page covers.
  package_root : @graph.PackagePath
  /// Logical classification (`Architecture`, `Entry`, …).
  page_kind : PageKind
  /// Static priority rank tied to `page_kind` (smaller = higher).
  priority : Int32
  /// Deterministically estimated token count for this page.
  token_estimate : Int64
  /// Deterministically estimated cost in cents (display/summary estimate).
  cost_estimate_cents : Int64
  /// Deterministically estimated cost in micro-USD (`1e-6` USD) used for
  /// planner cost-budget shrinking (ADR-052) to avoid per-page cent rounding.
  cost_estimate_micros : Int64
  /// Whether this page is included in the final plan.
  included : Bool
  /// Short human-readable reason why this page is in scope.
  include_reason : String
  /// Non-empty when `included` is false; explains why.
  exclude_reason : String?
  /// Documentation kind (L1-3): the tree role of this page.
  doc_kind : @document.DocKind
  /// Parent page id in the documentation tree, or `None` for a root page.
  parent_id : String?
  /// Child page ids (deterministic order), populated by tree planning.
  children : Array[String]
  /// Hierarchical section path (for example `modules/src/core/plan`).
  section_path : String
  /// True when the package is thin and merged into its parent page (L1-8).
  thin : Bool
  /// Package role classification (L1-7): only product packages produce pages.
  role : @graph.Role
  /// First-level subdirectory segment for a thick-package split child page
  /// (ADR-013); `None` for every regular page. Kept separate from
  /// `section_path` because the section path may be uniquified with a numeric
  /// suffix when a nested package page already owns the natural path, while
  /// the evidence scope must keep the real directory name.
  split_segment : String?
  /// True for the synthetic system-generated "other modules index" page
  /// (ADR-015): `DocKind::Index`, tree id `index/other-modules`, not a package
  /// identity page and never produced by a model call.
  synthetic_index : Bool
  /// Six-factor scope score in basis points (`0..=10000`, ADR-052).
  /// `0` for `PagePlan::make` candidates without snapshot/graph context.
  scope_score_bps : Int32
}

///|
/// Build a PagePlan directly (used by the planner and by blackbox tests
/// to construct candidate pages for shrinking).
pub fn PagePlan::make(
  package_root : @graph.PackagePath,
  page_kind : PageKind,
  priority : Int32,
  token_estimate : Int64,
  cost_estimate_cents : Int64,
  included : Bool,
  include_reason : String,
  exclude_reason : String?,
) -> PagePlan {
  let root = package_root.to_string()
  let doc_kind = if root.length() == 0 {
    @document.DocKind::Overview
  } else {
    match page_kind {
      Architecture => @document.DocKind::Architecture
      _ => @document.DocKind::Module
    }
  }
  let parent_id = if root.length() == 0 { None } else { Some("overview") }
  let section_path = if root.length() == 0 {
    "overview"
  } else {
    "modules/" + root
  }
  PagePlan::{
    package_root,
    page_kind,
    priority,
    token_estimate,
    cost_estimate_cents,
    cost_estimate_micros: if cost_estimate_cents > 0L {
      cost_estimate_cents * 10_000L
    } else {
      0L
    },
    included,
    include_reason,
    exclude_reason,
    doc_kind,
    parent_id,
    children: [],
    section_path,
    thin: false,
    role: @graph.classify_package_role(root),
    split_segment: None,
    synthetic_index: false,
    scope_score_bps: 0,
  }
}

///|
/// The package root covered by this page.
pub fn PagePlan::package_root(self : PagePlan) -> @graph.PackagePath {
  self.package_root
}

///|
/// The logical page kind.
pub fn PagePlan::page_kind(self : PagePlan) -> PageKind {
  self.page_kind
}

///|
/// Static priority (smaller = higher).
pub fn PagePlan::priority(self : PagePlan) -> Int32 {
  self.priority
}

///|
/// Estimated tokens for this page (never negative).
pub fn PagePlan::token_estimate(self : PagePlan) -> Int64 {
  self.token_estimate
}

///|
/// Estimated cost in cents (never negative).
pub fn PagePlan::cost_estimate_cents(self : PagePlan) -> Int64 {
  self.cost_estimate_cents
}

///|
/// Estimated cost in micro-USD (`1e-6` USD) used by cost-budget shrinking.
pub fn PagePlan::cost_estimate_micros(self : PagePlan) -> Int64 {
  self.cost_estimate_micros
}

///|
/// Six-factor scope score in basis points (`0..=10000`, ADR-052).
pub fn PagePlan::scope_score_bps(self : PagePlan) -> Int32 {
  self.scope_score_bps
}

///|
/// Whether this page survived budgeting.
pub fn PagePlan::included(self : PagePlan) -> Bool {
  self.included
}

///|
/// Why this page is in scope.
pub fn PagePlan::include_reason(self : PagePlan) -> String {
  self.include_reason
}

///|
/// Exclusion rationale, or `None` when included.
pub fn PagePlan::exclude_reason(self : PagePlan) -> String? {
  self.exclude_reason
}

///|
/// The documentation kind of this page (L1-3).
pub fn PagePlan::doc_kind(self : PagePlan) -> @document.DocKind {
  self.doc_kind
}

///|
/// True for architecture synthesis pages (they run after module pages).
pub fn PagePlan::is_architecture(self : PagePlan) -> Bool {
  self.doc_kind == @document.DocKind::Architecture
}

///|
/// True for the root overview synthesis page (it runs last).
pub fn PagePlan::is_overview(self : PagePlan) -> Bool {
  self.doc_kind == @document.DocKind::Overview
}

///|
/// The parent page id in the document tree, or `None` for the root.
pub fn PagePlan::parent_id(self : PagePlan) -> String? {
  self.parent_id
}

///|
/// Child page ids in deterministic plan order.
pub fn PagePlan::children(self : PagePlan) -> ArrayView[String] {
  self.children.clamped_view()
}

///|
/// Hierarchical section path used for path-style slugs/tree output.
pub fn PagePlan::section_path(self : PagePlan) -> String {
  self.section_path
}

///|
/// Path-style documentation tree page id (L1-4): `overview`,
/// `architecture/<root>` or `modules/<root>`.
pub fn PagePlan::tree_page_id(self : PagePlan) -> String {
  self.section_path
}

///|
/// Whether this package is thin and merged into its parent page (L1-8).
pub fn PagePlan::thin(self : PagePlan) -> Bool {
  self.thin
}

///|
/// Whether a package has a deep (dedicated) page in the plan.
pub fn PagePlan::deep_page(self : PagePlan) -> Bool {
  self.included
}

///|
/// Package role classification (L1-7).
pub fn PagePlan::role(self : PagePlan) -> @graph.Role {
  self.role
}

///|
/// Whether this page is a thick-package split child (ADR-013): a
/// `DocKind::Module` page whose non-empty package root is a proper prefix of
/// its `section_path` (`modules/<root>/<segment>`). Regular package pages have
/// `section_path == "modules/" + root` (or another tree root), so they are
/// never mistaken for split children.
pub fn PagePlan::is_split_child(self : PagePlan) -> Bool {
  let root = self.package_root.to_string()
  self.doc_kind == @document.DocKind::Module &&
  root.length() > 0 &&
  self.section_path.has_prefix("modules/" + root + "/")
}

///|
/// Stable outward page identity (ADR-013): the tree id (`section_path`) for a
/// split child, otherwise the historical canonical rule (empty root ->
/// `overview`, any other root -> the root string). The main package page id is
/// unchanged so existing state/report contracts keep working.
pub fn PagePlan::page_identity(self : PagePlan) -> String {
  if self.is_other_modules_index() {
    self.section_path
  } else if self.is_split_child() {
    self.section_path
  } else {
    let root = self.package_root.to_string()
    if root.length() == 0 {
      "overview"
    } else {
      root
    }
  }
}

///|
/// Whether this page is the system-generated "other modules index" page
/// (ADR-015). Its outward page identity is its `section_path`
/// (`index/other-modules`, uniquified on conflict), never a package root.
pub fn PagePlan::is_other_modules_index(self : PagePlan) -> Bool {
  self.synthetic_index
}

///|
/// Page identity of the parent of a split child, or `None` for every other
/// page. The split parent's identity is its package root string.
pub fn PagePlan::split_parent_id(self : PagePlan) -> String? {
  if self.is_split_child() {
    Some(self.package_root.to_string())
  } else {
    None
  }
}

///|
/// The real first-level subdirectory segment covered by a split child, or
/// `None` for every other page. This is the directory under the package root,
/// independent of any uniquifying suffix on `section_path`.
pub fn PagePlan::split_segment(self : PagePlan) -> String? {
  if self.is_split_child() {
    self.split_segment
  } else {
    None
  }
}

///|
/// Unique scheduler/DAG node key for this page (ADR-013). Main pages keep the
/// historical package-root key (so `page:<root>` is unchanged); split children
/// use `split:<section_path>` which is guaranteed distinct from every planned
/// package root and sibling child.
pub fn PagePlan::dag_node_key(self : PagePlan) -> String {
  if self.is_other_modules_index() {
    self.package_root.to_string()
  } else if self.is_split_child() {
    "split:" + self.section_path
  } else {
    self.package_root.to_string()
  }
}

///|
/// Outcome of one planning run with respect to budget.
///
/// `Full` means every in-scope page fit inside all three hard limits;
/// `Partial` means shrinking removed some packages to satisfy at least one
/// cap. The reason string is stable across equal inputs and never contains
/// timestamps, absolute paths or host-specific data.
#derive(Eq, Debug)
pub enum PlanOutcome {
  /// All in-scope packages fit inside the budget.
  Full
  /// Some packages were removed by monotonic shrinking.
  Partial(String)
}

///|
/// Final result of a planning run.
///
/// `pages` carries every candidate that entered the planning phase, with
/// `included = false` and an `exclude_reason` for pages dropped by scope
/// or shrinking. Total token / cost figures only sum over included pages.
#derive(Eq, Debug)
pub struct PlanResult {
  outcome : PlanOutcome
  pages : Array[PagePlan]
  included_count : Int32
  total_tokens : Int64
  total_cost_cents : Int64
  token_or_cost_capped : Bool
}

///|
/// Whether the run filled the budget or partially shrank.
pub fn PlanResult::outcome(self : PlanResult) -> PlanOutcome {
  self.outcome
}

///|
/// Whether token or cost budget caps (never a page-count-only cap) caused
/// planning shrink or immune-set overflow.
pub fn PlanResult::token_or_cost_capped(self : PlanResult) -> Bool {
  self.token_or_cost_capped
}

///|
/// All candidate pages (included + excluded).
pub fn PlanResult::pages(self : PlanResult) -> ArrayView[PagePlan] {
  self.pages.clamped_view()
}

///|
/// Number of included pages.
pub fn PlanResult::included_count(self : PlanResult) -> Int32 {
  self.included_count
}

///|
/// Sum of `token_estimate` over included pages.
pub fn PlanResult::total_tokens(self : PlanResult) -> Int64 {
  self.total_tokens
}

///|
/// Sum of `cost_estimate_cents` over included pages.
pub fn PlanResult::total_cost_cents(self : PlanResult) -> Int64 {
  self.total_cost_cents
}

///|
/// Pure value input to the planner.
///
/// The snapshot should already have been filtered and validated by
/// `core:inventory`. The graph comes from `core:graph::analyze`. Scope,
/// budget and model name are all caller-supplied. The planner never
/// consults the file system, clock or randomness.
#derive(Eq, Debug)
pub struct PlanInput {
  /// Inventory-filtered snapshot.
  snapshot : @model.Snapshot
  /// Analysed package graph from `core:graph`.
  graph : @graph.PackageGraph
  /// Scope selection policy.
  scope : ScopePolicy
  /// Hard budget caps (use `BudgetLimit::default()` when unspecified).
  budget : BudgetLimit
  /// Model name passed through to the tokenizer / price lookup.
  model_name : String
  /// Maximum repository path depth (segment count) for planned packages;
  /// `0` disables the extra depth gate (legacy `PlanInput::make` behaviour).
  max_deep_packages : Int32
  /// Thin-package threshold: maximum eligible files (`0` = default `1`,
  /// valid range `0..=8`, ADR-013).
  thin_max_files : Int32
  /// Thin-package threshold: maximum eligible bytes (`0` = default `4096`,
  /// valid range `4096..=65536`, ADR-013).
  thin_max_bytes : Int64
  /// Optional per-package churn counts (`(package_root, count)`), normalized
  /// by `with_churn_counts`; empty by default so `churn` factor is `0`.
  churn_counts : Array[(String, Int64)]
}

///|
/// Build a planning input with explicit fields, copied defensively.
pub fn PlanInput::make(
  snapshot : @model.Snapshot,
  graph : @graph.PackageGraph,
  scope : ScopePolicy,
  budget : BudgetLimit,
  model_name : String,
) -> PlanInput {
  PlanInput::{
    snapshot,
    graph,
    scope,
    budget,
    model_name,
    max_deep_packages: 0,
    thin_max_files: 0,
    thin_max_bytes: 0L,
    churn_counts: [],
  }
}

///|
/// The inventory-filtered snapshot.
pub fn PlanInput::snapshot(self : PlanInput) -> @model.Snapshot {
  self.snapshot
}

///|
/// The analysed package graph.
pub fn PlanInput::graph(self : PlanInput) -> @graph.PackageGraph {
  self.graph
}

///|
/// Scope selection policy.
pub fn PlanInput::scope(self : PlanInput) -> ScopePolicy {
  self.scope
}

///|
/// Hard budget caps.
pub fn PlanInput::budget(self : PlanInput) -> BudgetLimit {
  self.budget
}

///|
/// Model name (opaque token for tokenizer / price lookup).
pub fn PlanInput::model_name(self : PlanInput) -> String {
  self.model_name
}

///|
/// Attach the trust-filtered `monorepo.max_deep_packages` depth gate.
/// Additive: `PlanInput::make` keeps the unlimited (0) default.
pub fn PlanInput::with_max_deep_packages(
  self : PlanInput,
  max_deep_packages : Int32,
) -> PlanInput {
  let capped = if max_deep_packages < 0 { 0 } else { max_deep_packages }
  { ..self, max_deep_packages: capped, }
}

///|
/// The configured maximum package path depth (`0` = unlimited).
pub fn PlanInput::max_deep_packages(self : PlanInput) -> Int32 {
  self.max_deep_packages
}

///|
/// Attach the thin-package thresholds (ADR-013). `0` means the built-in
/// default for each field (`files = 1`, `bytes = 4096`); out-of-range values
/// are clamped to the documented `0..=8` / `4096..=65536` envelope so the
/// planner stays total and deterministic. Additive: `PlanInput::make` keeps
/// the defaults.
pub fn PlanInput::with_thin_thresholds(
  self : PlanInput,
  thin_max_files : Int32,
  thin_max_bytes : Int64,
) -> PlanInput {
  { ..self, thin_max_files, thin_max_bytes, }
}

///|
/// Raw configured thin-package max files (`0` = default).
pub fn PlanInput::thin_max_files(self : PlanInput) -> Int32 {
  self.thin_max_files
}

///|
/// Raw configured thin-package max bytes (`0` = default).
pub fn PlanInput::thin_max_bytes(self : PlanInput) -> Int64 {
  self.thin_max_bytes
}

///|
/// Attach optional per-package churn counts (ADR-052). Negative counts are
/// clamped to zero, duplicate roots are summed and entries are sorted by
/// root string so results do not depend on input order. Additive:
/// `PlanInput::make` leaves churn empty, which scores `churn = 0`.
pub fn PlanInput::with_churn_counts(
  self : PlanInput,
  churn_counts : Array[(String, Int64)],
) -> PlanInput {
  { ..self, churn_counts: normalize_churn_counts(churn_counts), }
}
