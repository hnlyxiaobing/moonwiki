///|
#derive(Eq, Debug)
pub(all) enum ScopePolicy {
  Auto
  IncludeList(Array[String])
  ExcludeList(Array[String])
  Filtered(Array[String], Array[String], Array[String])
}

///|
#derive(Eq, Debug)
pub struct BudgetLimit {
  max_tokens : Int64
  max_cost_cents : Int64
  max_pages : Int32
}

///|
pub fn BudgetLimit::make(
  max_tokens : Int64,
  max_cost_cents : Int64,
  max_pages : Int32,
) -> BudgetLimit {
  BudgetLimit::{ max_tokens, max_cost_cents, max_pages, }
}

///|
pub fn BudgetLimit::default() -> BudgetLimit {
  BudgetLimit::{
    max_tokens: 1_000_000,
    max_cost_cents: 10_000,
    max_pages: 500,
  }
}

///|
pub fn BudgetLimit::unlimited() -> BudgetLimit {
  BudgetLimit::{ max_tokens: 0, max_cost_cents: 0, max_pages: 0, }
}

///|
#derive(Eq, Debug)
pub(all) enum StructureCoverage {
  Legacy
  Complete
}

///|
pub fn StructureCoverage::to_string(self : StructureCoverage) -> String {
  match self {
    Legacy => "legacy"
    Complete => "complete"
  }
}

///|
pub fn parse_structure_coverage(spec : String) -> StructureCoverage? {
  match spec.trim().to_owned() {
    "legacy" => Some(Legacy)
    "complete" => Some(Complete)
    _ => None
  }
}

///|
pub fn BudgetLimit::max_tokens(self : BudgetLimit) -> Int64 {
  self.max_tokens
}

///|
pub fn BudgetLimit::max_cost_cents(self : BudgetLimit) -> Int64 {
  self.max_cost_cents
}

///|
pub fn BudgetLimit::max_pages(self : BudgetLimit) -> Int32 {
  self.max_pages
}

///|
#derive(Eq, Debug)
pub(all) enum PageKind {
  Architecture
  Entry
  CorePackage
  DependencyPackage
  ReferencedPackage
}

///|
pub fn PageKind::token_multiplier(self : PageKind) -> Double {
  match self {
    Architecture => 1.5
    Entry => 1.3
    _ => 1.0
  }
}

///|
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
#derive(Eq, Debug)
pub struct PagePlan {
  package_root : @graph.PackagePath
  page_kind : PageKind
  priority : Int32
  token_estimate : Int64
  cost_estimate_cents : Int64
  cost_estimate_micros : Int64
  included : Bool
  include_reason : String
  exclude_reason : String?
  doc_kind : @document.DocKind
  parent_id : String?
  children : Array[String]
  section_path : String
  thin : Bool
  role : @graph.Role
  split_segment : String?
  synthetic_index : Bool
  synthetic_structure : Bool
  scope_score_bps : Int32
}

///|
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
    synthetic_structure: false,
    scope_score_bps: 0,
  }
}

///|
pub fn PagePlan::package_root(self : PagePlan) -> @graph.PackagePath {
  self.package_root
}

///|
pub fn PagePlan::page_kind(self : PagePlan) -> PageKind {
  self.page_kind
}

///|
pub fn PagePlan::priority(self : PagePlan) -> Int32 {
  self.priority
}

///|
pub fn PagePlan::token_estimate(self : PagePlan) -> Int64 {
  self.token_estimate
}

///|
pub fn PagePlan::cost_estimate_cents(self : PagePlan) -> Int64 {
  self.cost_estimate_cents
}

///|
pub fn PagePlan::cost_estimate_micros(self : PagePlan) -> Int64 {
  self.cost_estimate_micros
}

///|
pub fn PagePlan::scope_score_bps(self : PagePlan) -> Int32 {
  self.scope_score_bps
}

///|
pub fn PagePlan::included(self : PagePlan) -> Bool {
  self.included
}

///|
pub fn PagePlan::include_reason(self : PagePlan) -> String {
  self.include_reason
}

///|
pub fn PagePlan::exclude_reason(self : PagePlan) -> String? {
  self.exclude_reason
}

///|
pub fn PagePlan::doc_kind(self : PagePlan) -> @document.DocKind {
  self.doc_kind
}

///|
pub fn PagePlan::is_architecture(self : PagePlan) -> Bool {
  self.doc_kind == @document.DocKind::Architecture
}

///|
pub fn PagePlan::is_overview(self : PagePlan) -> Bool {
  self.doc_kind == @document.DocKind::Overview
}

///|
pub fn PagePlan::is_structure_coverage_page(self : PagePlan) -> Bool {
  self.synthetic_structure
}

///|
pub fn PagePlan::parent_id(self : PagePlan) -> String? {
  self.parent_id
}

///|
pub fn PagePlan::children(self : PagePlan) -> ArrayView[String] {
  self.children.clamped_view()
}

///|
pub fn PagePlan::section_path(self : PagePlan) -> String {
  self.section_path
}

///|
pub fn PagePlan::tree_page_id(self : PagePlan) -> String {
  self.section_path
}

///|
pub fn PagePlan::thin(self : PagePlan) -> Bool {
  self.thin
}

///|
pub fn PagePlan::deep_page(self : PagePlan) -> Bool {
  self.included
}

///|
pub fn PagePlan::role(self : PagePlan) -> @graph.Role {
  self.role
}

///|
pub fn PagePlan::is_split_child(self : PagePlan) -> Bool {
  let root = self.package_root.to_string()
  self.doc_kind == @document.DocKind::Module &&
  root.length() > 0 &&
  self.section_path.has_prefix("modules/" + root + "/")
}

///|
pub fn PagePlan::page_identity(self : PagePlan) -> String {
  if self.is_other_modules_index() {
    self.section_path
  } else if self.is_split_child() {
    self.section_path
  } else if self.synthetic_structure {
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
pub fn PagePlan::is_other_modules_index(self : PagePlan) -> Bool {
  self.synthetic_index
}

///|
pub fn PagePlan::split_parent_id(self : PagePlan) -> String? {
  if self.is_split_child() {
    Some(self.package_root.to_string())
  } else {
    None
  }
}

///|
pub fn PagePlan::split_segment(self : PagePlan) -> String? {
  if self.is_split_child() {
    self.split_segment
  } else {
    None
  }
}

///|
pub fn PagePlan::dag_node_key(self : PagePlan) -> String {
  if self.is_other_modules_index() {
    self.package_root.to_string()
  } else if self.is_split_child() {
    "split:" + self.section_path
  } else if self.synthetic_structure {
    "section:" + self.section_path
  } else {
    self.package_root.to_string()
  }
}

///|
#derive(Eq, Debug)
pub enum PlanOutcome {
  Full
  Partial(String)
}

///|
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
pub fn PlanResult::outcome(self : PlanResult) -> PlanOutcome {
  self.outcome
}

///|
pub fn PlanResult::token_or_cost_capped(self : PlanResult) -> Bool {
  self.token_or_cost_capped
}

///|
pub fn PlanResult::pages(self : PlanResult) -> ArrayView[PagePlan] {
  self.pages.clamped_view()
}

///|
pub fn PlanResult::included_count(self : PlanResult) -> Int32 {
  self.included_count
}

///|
pub fn PlanResult::total_tokens(self : PlanResult) -> Int64 {
  self.total_tokens
}

///|
pub fn PlanResult::total_cost_cents(self : PlanResult) -> Int64 {
  self.total_cost_cents
}

///|
#derive(Eq, Debug)
pub struct PlanInput {
  snapshot : @model.Snapshot
  graph : @graph.PackageGraph
  scope : ScopePolicy
  budget : BudgetLimit
  model_name : String
  max_deep_packages : Int32
  thin_max_files : Int32
  thin_max_bytes : Int64
  churn_counts : Array[(String, Int64)]
  structure_coverage : StructureCoverage
}

///|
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
    structure_coverage: Legacy,
  }
}

///|
pub fn PlanInput::snapshot(self : PlanInput) -> @model.Snapshot {
  self.snapshot
}

///|
pub fn PlanInput::graph(self : PlanInput) -> @graph.PackageGraph {
  self.graph
}

///|
pub fn PlanInput::scope(self : PlanInput) -> ScopePolicy {
  self.scope
}

///|
pub fn PlanInput::budget(self : PlanInput) -> BudgetLimit {
  self.budget
}

///|
pub fn PlanInput::model_name(self : PlanInput) -> String {
  self.model_name
}

///|
pub fn PlanInput::with_max_deep_packages(
  self : PlanInput,
  max_deep_packages : Int32,
) -> PlanInput {
  let capped = if max_deep_packages < 0 { 0 } else { max_deep_packages }
  { ..self, max_deep_packages: capped, }
}

///|
pub fn PlanInput::max_deep_packages(self : PlanInput) -> Int32 {
  self.max_deep_packages
}

///|
pub fn PlanInput::with_thin_thresholds(
  self : PlanInput,
  thin_max_files : Int32,
  thin_max_bytes : Int64,
) -> PlanInput {
  { ..self, thin_max_files, thin_max_bytes, }
}

///|
pub fn PlanInput::thin_max_files(self : PlanInput) -> Int32 {
  self.thin_max_files
}

///|
pub fn PlanInput::thin_max_bytes(self : PlanInput) -> Int64 {
  self.thin_max_bytes
}

///|
pub fn PlanInput::with_churn_counts(
  self : PlanInput,
  churn_counts : Array[(String, Int64)],
) -> PlanInput {
  { ..self, churn_counts: normalize_churn_counts(churn_counts), }
}

///|
pub fn PlanInput::with_structure_coverage(
  self : PlanInput,
  mode : StructureCoverage,
) -> PlanInput {
  { ..self, structure_coverage: mode, }
}

///|
pub fn PlanInput::structure_coverage(self : PlanInput) -> StructureCoverage {
  self.structure_coverage
}
