///|
#derive(Eq, Debug)
pub(all) enum ModelCacheLookup {
  Hit(@spi.ModelResponse)
  Miss
  WarningMiss(String)
}

///|
#derive(Eq, Debug)
pub(all) enum ModelCacheStore {
  Stored
  Conflict(String)
  Failed(String)
}

///|
struct ModelCacheHooks {
  load : (@spi.ModelRequest) -> ModelCacheLookup
  save : (@spi.ModelRequest, @spi.ModelResponse) -> ModelCacheStore
}

///|
pub fn ModelCacheHooks::make(
  load : (@spi.ModelRequest) -> ModelCacheLookup,
  save : (@spi.ModelRequest, @spi.ModelResponse) -> ModelCacheStore,
) -> ModelCacheHooks {
  ModelCacheHooks::{ load, save, }
}

///|
pub fn ModelCacheHooks::load(
  self : ModelCacheHooks,
  request : @spi.ModelRequest,
) -> ModelCacheLookup {
  (self.load)(request)
}

///|
pub fn ModelCacheHooks::save(
  self : ModelCacheHooks,
  request : @spi.ModelRequest,
  response : @spi.ModelResponse,
) -> ModelCacheStore {
  (self.save)(request, response)
}

///|
#derive(Eq, Debug)
pub(all) enum DeterministicCacheLookup {
  Hit(String)
  Miss
  WarningMiss(String)
}

///|
#derive(Eq, Debug)
pub(all) enum DeterministicCacheStore {
  Stored
  Conflict(String)
  Failed(String)
}

///|
struct DeterministicCacheHooks {
  load : (String) -> DeterministicCacheLookup
  save : (String, String) -> DeterministicCacheStore
}

///|
pub fn DeterministicCacheHooks::make(
  load : (String) -> DeterministicCacheLookup,
  save : (String, String) -> DeterministicCacheStore,
) -> DeterministicCacheHooks {
  DeterministicCacheHooks::{ load, save, }
}

///|
pub fn DeterministicCacheHooks::load(
  self : DeterministicCacheHooks,
  key : String,
) -> DeterministicCacheLookup {
  (self.load)(key)
}

///|
pub fn DeterministicCacheHooks::save(
  self : DeterministicCacheHooks,
  key : String,
  payload : String,
) -> DeterministicCacheStore {
  (self.save)(key, payload)
}

///|
struct PageWorkerRunner {
  run_batch : (Array[@spi.ModelRequest], Int32, () -> Bool) -> Array[
    Result[@spi.ModelResponse, @spi.SpiError],
  ]
  batch_reasoning : Ref[Array[Int32?]]
  batch_elapsed : Ref[Array[Int64?]]
}

///|
pub fn PageWorkerRunner::make(
  run_batch : (Array[@spi.ModelRequest], Int32, () -> Bool) -> Array[
    Result[@spi.ModelResponse, @spi.SpiError],
  ],
) -> PageWorkerRunner {
  PageWorkerRunner::{
    run_batch,
    batch_reasoning: Ref([]),
    batch_elapsed: Ref([]),
  }
}

///|
pub fn PageWorkerRunner::make_with_reasoning_slot(
  run_batch : (Array[@spi.ModelRequest], Int32, () -> Bool) -> Array[
    Result[@spi.ModelResponse, @spi.SpiError],
  ],
  batch_reasoning : Ref[Array[Int32?]],
) -> PageWorkerRunner {
  PageWorkerRunner::make_with_diagnostic_slots(
    run_batch,
    batch_reasoning,
    Ref([]),
  )
}

///|
pub fn PageWorkerRunner::make_with_diagnostic_slots(
  run_batch : (Array[@spi.ModelRequest], Int32, () -> Bool) -> Array[
    Result[@spi.ModelResponse, @spi.SpiError],
  ],
  batch_reasoning : Ref[Array[Int32?]],
  batch_elapsed : Ref[Array[Int64?]],
) -> PageWorkerRunner {
  PageWorkerRunner::{ run_batch, batch_reasoning, batch_elapsed, }
}

///|
pub fn PageWorkerRunner::take_batch_reasoning(
  self : PageWorkerRunner,
) -> Array[Int32?] {
  let out = self.batch_reasoning.val
  self.batch_reasoning.val = []
  out
}

///|
pub fn PageWorkerRunner::take_batch_elapsed_ms(
  self : PageWorkerRunner,
) -> Array[Int64?] {
  let out = self.batch_elapsed.val
  self.batch_elapsed.val = []
  out
}

///|
pub fn PageWorkerRunner::run_batch(
  self : PageWorkerRunner,
  requests : Array[@spi.ModelRequest],
  concurrency : Int32,
  is_cancelled : () -> Bool,
) -> Array[Result[@spi.ModelResponse, @spi.SpiError]] {
  (self.run_batch)(requests, concurrency, is_cancelled)
}

///|
pub struct Services[G, M, E, P] {
  git : G
  model : M
  embedding : E
  progress : P
  sleeper : (Int64) -> Unit
  model_cache : ModelCacheHooks?
  deterministic_cache : DeterministicCacheHooks?
  snapshot_commit_resolver : (@spi.SnapshotHandle) -> String?
  profile_hook : ((String) -> Unit)?
  page_worker : PageWorkerRunner?
  reasoning_tracker : ReasoningTracker?
}

///|
pub fn[G, M, E, P] Services::make(
  git : G,
  model : M,
  embedding : E,
  progress : P,
) -> Services[G, M, E, P] {
  Services::{
    git,
    model,
    embedding,
    progress,
    sleeper: fn(_delay_ms : Int64) { () },
    model_cache: None,
    deterministic_cache: None,
    snapshot_commit_resolver: fn(_handle : @spi.SnapshotHandle) { None },
    profile_hook: None,
    page_worker: None,
    reasoning_tracker: None,
  }
}

///|
pub fn[G, M, E, P] Services::with_sleeper(
  self : Services[G, M, E, P],
  sleeper : (Int64) -> Unit,
) -> Services[G, M, E, P] {
  Services::{
    git: self.git,
    model: self.model,
    embedding: self.embedding,
    progress: self.progress,
    sleeper,
    model_cache: self.model_cache,
    deterministic_cache: self.deterministic_cache,
    snapshot_commit_resolver: self.snapshot_commit_resolver,
    profile_hook: self.profile_hook,
    page_worker: self.page_worker,
    reasoning_tracker: self.reasoning_tracker,
  }
}

///|
pub fn[G, M, E, P] Services::with_model_cache(
  self : Services[G, M, E, P],
  hooks : ModelCacheHooks,
) -> Services[G, M, E, P] {
  Services::{
    git: self.git,
    model: self.model,
    embedding: self.embedding,
    progress: self.progress,
    sleeper: self.sleeper,
    model_cache: Some(hooks),
    deterministic_cache: self.deterministic_cache,
    snapshot_commit_resolver: self.snapshot_commit_resolver,
    profile_hook: self.profile_hook,
    page_worker: self.page_worker,
    reasoning_tracker: self.reasoning_tracker,
  }
}

///|
pub fn[G, M, E, P] Services::with_deterministic_cache(
  self : Services[G, M, E, P],
  hooks : DeterministicCacheHooks,
) -> Services[G, M, E, P] {
  Services::{
    git: self.git,
    model: self.model,
    embedding: self.embedding,
    progress: self.progress,
    sleeper: self.sleeper,
    model_cache: self.model_cache,
    deterministic_cache: Some(hooks),
    snapshot_commit_resolver: self.snapshot_commit_resolver,
    profile_hook: self.profile_hook,
    page_worker: self.page_worker,
    reasoning_tracker: self.reasoning_tracker,
  }
}

///|
pub fn[G, M, E, P] Services::with_snapshot_commit_resolver(
  self : Services[G, M, E, P],
  resolver : (@spi.SnapshotHandle) -> String?,
) -> Services[G, M, E, P] {
  Services::{
    git: self.git,
    model: self.model,
    embedding: self.embedding,
    progress: self.progress,
    sleeper: self.sleeper,
    model_cache: self.model_cache,
    deterministic_cache: self.deterministic_cache,
    snapshot_commit_resolver: resolver,
    profile_hook: self.profile_hook,
    page_worker: self.page_worker,
    reasoning_tracker: self.reasoning_tracker,
  }
}

///|
pub fn[G, M, E, P] Services::with_profile_hook(
  self : Services[G, M, E, P],
  hook : (String) -> Unit,
) -> Services[G, M, E, P] {
  Services::{
    git: self.git,
    model: self.model,
    embedding: self.embedding,
    progress: self.progress,
    sleeper: self.sleeper,
    model_cache: self.model_cache,
    deterministic_cache: self.deterministic_cache,
    snapshot_commit_resolver: self.snapshot_commit_resolver,
    profile_hook: Some(hook),
    page_worker: self.page_worker,
    reasoning_tracker: self.reasoning_tracker,
  }
}

///|
pub fn[G, M, E, P] Services::with_page_worker(
  self : Services[G, M, E, P],
  runner : PageWorkerRunner,
) -> Services[G, M, E, P] {
  Services::{
    git: self.git,
    model: self.model,
    embedding: self.embedding,
    progress: self.progress,
    sleeper: self.sleeper,
    model_cache: self.model_cache,
    deterministic_cache: self.deterministic_cache,
    snapshot_commit_resolver: self.snapshot_commit_resolver,
    profile_hook: self.profile_hook,
    page_worker: Some(runner),
    reasoning_tracker: self.reasoning_tracker,
  }
}

///|
pub fn[G, M, E, P] Services::with_reasoning_tracker(
  self : Services[G, M, E, P],
  tracker : ReasoningTracker,
) -> Services[G, M, E, P] {
  Services::{
    git: self.git,
    model: self.model,
    embedding: self.embedding,
    progress: self.progress,
    sleeper: self.sleeper,
    model_cache: self.model_cache,
    deterministic_cache: self.deterministic_cache,
    snapshot_commit_resolver: self.snapshot_commit_resolver,
    profile_hook: self.profile_hook,
    page_worker: self.page_worker,
    reasoning_tracker: Some(tracker),
  }
}

///|
pub fn[G, M, E, P] Services::sleep(
  self : Services[G, M, E, P],
  delay_ms : Int64,
) -> Unit {
  (self.sleeper)(delay_ms)
}

///|
pub(all) struct GenerateOptions {
  run_id : String
  source : @spi.Source
  inventory_policy : @spi.InventoryPolicy
  model_name : String
  provider : String
  language : String
  generated_at : String
  dry_run : Bool
  budget : @runner.BudgetCaps
  scope : @plan.ScopePolicy
  max_pages : Int32
  max_output_tokens : Int32
  strict_quality : Bool
  planning : @plan.PlanningMode
  previous_editorial_plan : @plan.EditorialPlan?
  generator : @document.GeneratorMode
  structure_coverage : @plan.StructureCoverage
  bytes_per_token : Double
  price_per_1k : Double
  pricing_source : String?
  pricing_updated_at : String?
  source_link_mode : @document.SourceLinkMode
  source_link_commit : String?
  source_link_remote_base : String?
  output_dir_depth : Int32
  output_format : @document.OutputFormat
  tool_version : String
  max_deep_packages : Int32
  require_citations : Bool
  require_mermaid_check : Bool
  coverage_warn_below : Double
  min_source_citation_ratio_bps : Int32
  thin_max_files : Int32
  thin_max_bytes : Int64
  response_timeout_ms : Int32
  concurrency : Int32
}

///|
pub fn GenerateOptions::default(
  run_id : String,
  source : @spi.Source,
  inventory_policy : @spi.InventoryPolicy,
  model_name : String,
  provider : String,
  language : String,
  generated_at : String,
) -> GenerateOptions {
  GenerateOptions::{
    run_id,
    source,
    inventory_policy,
    model_name,
    provider,
    language,
    generated_at,
    dry_run: false,
    budget: @runner.BudgetCaps::unlimited(),
    scope: @plan.ScopePolicy::Auto,
    max_pages: 0,
    max_output_tokens: 0,
    strict_quality: false,
    planning: @plan.PlanningMode::Deterministic,
    previous_editorial_plan: None,
    generator: @document.GeneratorMode::Llm,
    structure_coverage: @plan.StructureCoverage::Legacy,
    bytes_per_token: 4.0,
    price_per_1k: 0.0,
    pricing_source: None,
    pricing_updated_at: None,
    source_link_mode: @document.SourceLinkMode::Relative,
    source_link_commit: None,
    source_link_remote_base: None,
    output_dir_depth: 1,
    output_format: @document.OutputFormat::PageJson,
    tool_version: "moonwiki 0.1.7",
    max_deep_packages: 8,
    require_citations: true,
    require_mermaid_check: true,
    coverage_warn_below: 0.9,
    min_source_citation_ratio_bps: 6_000,
    thin_max_files: 0,
    thin_max_bytes: 0L,
    response_timeout_ms: 300_000,
    concurrency: 1,
  }
}

///|
#derive(@debug.Debug)
pub(all) struct GeneratedPage {
  page_id : String
  package_root : String
  markdown : String
  fingerprint : String
  validation_ok : Bool
  success : Bool
  ir_json : String?
  evidence_ids : Array[String]
  evidence_top_k : Int32
  evidence_budget_chars : Int32
  validation_items : Array[@reporting.ValidationItem]
  links_checked : Bool
  references_checked : Bool
  mermaid_checked : Bool
  frontmatter_checked : Bool
  contract_checked : Bool
  compact_min_chars : Int32?
}

///|
pub(all) struct GenerateReport {
  run_id : String
  snapshot : @model.Snapshot
  plan : @plan.PlanResult
  pages : Array[GeneratedPage]
  coverage : @reporting.CoverageSummary
  report : @reporting.Report?
  committed_tokens : Int64
  committed_cost_cents : Int64
  publish_phase : @runner.PublishPhase
  partial : Bool
  chunks_built : Int32
  warnings : Array[String]
  output_format : @document.OutputFormat
  skipped_files : Int32
  skipped_reasons : Array[(String, Int32)]
  editorial_plan : @plan.EditorialPlan?
  index_materialization : IndexMaterialization?
  generation_summary : @reporting.GenerationSummary?
}

///|
pub fn GenerateReport::accepted_count(self : GenerateReport) -> Int32 {
  let mut n : Int32 = 0
  for p in self.pages {
    if p.success {
      n = n + 1
    }
  }
  n
}

///|
pub fn GenerateReport::failed_count(self : GenerateReport) -> Int32 {
  self.pages.length() - self.accepted_count()
}

///|
pub(all) struct UpdateOptions {
  base : GenerateOptions
  previous_snapshot : @model.Snapshot
  previous_pages : Array[@change.PageState]
  previous_handle : @spi.SnapshotHandle?
}

///|
pub fn UpdateOptions::make(
  base : GenerateOptions,
  previous_snapshot : @model.Snapshot,
  previous_pages : Array[@change.PageState],
) -> UpdateOptions {
  UpdateOptions::{
    base,
    previous_snapshot,
    previous_pages,
    previous_handle: None,
  }
}

///|
pub fn UpdateOptions::with_previous_handle(
  self : UpdateOptions,
  handle : @spi.SnapshotHandle,
) -> UpdateOptions {
  UpdateOptions::{
    base: self.base,
    previous_snapshot: self.previous_snapshot,
    previous_pages: self.previous_pages,
    previous_handle: Some(handle),
  }
}

///|
pub(all) struct UpdateReport {
  run_id : String
  snapshot : @model.Snapshot
  previous_snapshot : @model.Snapshot
  change_report : @change.ChangeReport
  plan : @plan.PlanResult
  regenerated : Array[GeneratedPage]
  carried_forward : Int32
  coverage : @reporting.CoverageSummary
  report : @reporting.Report?
  committed_tokens : Int64
  committed_cost_cents : Int64
  publish_phase : @runner.PublishPhase
  partial : Bool
  no_change : Bool
  chunks_built : Int32
  warnings : Array[String]
  output_format : @document.OutputFormat
  skipped_files : Int32
  skipped_reasons : Array[(String, Int32)]
  editorial_plan : @plan.EditorialPlan?
  index_materialization : IndexMaterialization?
  generation_summary : @reporting.GenerationSummary?
}

///|
pub fn UpdateReport::regenerated_count(self : UpdateReport) -> Int32 {
  let mut n : Int32 = 0
  for p in self.regenerated {
    if p.success {
      n = n + 1
    }
  }
  n
}

///|
pub(all) struct ValidatePageInput {
  page_id : String
  markdown : String
  ir_json : String?
}

///|
pub(all) struct PageValidationResult {
  page_id : String
  is_ok : Bool
  error_count : Int32
  warning_count : Int32
  unverified : Bool
}

///|
pub(all) struct ValidateOptions {
  run_id : String
  pages : Array[ValidatePageInput]
  snapshot : @model.Snapshot?
  evidence : Array[@model.Evidence]
  allowed_paths : Array[String]
}

///|
pub(all) struct ValidateReport {
  run_id : String
  merged : @document.ValidationReport
  page_results : Array[PageValidationResult]
  is_ok : Bool
  unverified : Bool
}

///|
pub(all) struct SearchOptions {
  run_id : String
  source : @spi.Source
  inventory_policy : @spi.InventoryPolicy
  query : String
  limit : Int32
  prebuilt_index_files : Array[(String, String)]?
}

///|
pub(all) struct SearchHit {
  path : String
  start_line : Int32
  end_line : Int32
  score : Double
  text : String
  id : String
  heading_path : Array[String]
  content_hash : String
  snippet : String
}

///|
pub(all) struct SearchReport {
  run_id : String
  query : String
  hits : Array[SearchHit]
  index_chunk_count : Int32
  partial : Bool
  index_source : String
  warnings : Array[String]
}

///|
pub(all) struct IndexOptions {
  run_id : String
  source : @spi.Source
  inventory_policy : @spi.InventoryPolicy
}

///|
pub(all) struct IndexReport {
  run_id : String
  snapshot : @model.Snapshot
  chunk_count : Int32
  files_indexed : Int32
  files_eligible : Int32
  partial : Bool
  evidence : Array[@model.Evidence]
  skipped_files : Int32
  skipped_reasons : Array[(String, Int32)]
}

///|
pub(all) struct RepoConfigView {
  source : String
  present_keys : Array[String]
}

///|
pub(all) struct ConfigViolation {
  key : String
  reason : String
}

///|
pub(all) struct ConfigOptions {
  run_id : String
  repo_config : RepoConfigView
  user_config : RepoConfigView?
}

///|
pub(all) struct ConfigReport {
  run_id : String
  is_ok : Bool
  violations : Array[ConfigViolation]
  repo_ok : Bool
}

///|
pub(all) struct DoctorOptions {
  run_id : String
  source : @spi.Source
  inventory_policy : @spi.InventoryPolicy
  previous_snapshot : @model.Snapshot
  previous_pages : Array[@change.PageState]
}

///|
pub(all) struct DoctorReport {
  run_id : String
  snapshot : @model.Snapshot
  change_report : @change.ChangeReport
  drifted_pages : Array[String]
  missing_pages : Array[String]
  is_consistent : Bool
  warnings : Array[String]
}

///|
#derive(Eq, Debug)
pub(all) struct ModelPrice {
  model : String
  input_micro_usd_per_million : Int64
  output_micro_usd_per_million : Int64
}

///|
#derive(Eq, Debug)
pub(all) struct PricingTable {
  source : String
  updated_at : String
  prices : Array[ModelPrice]
}

///|
#derive(Eq, Debug)
pub(all) struct ConfigKeyFinding {
  key : String
  kind : String
  reason : String
}

///|
pub(all) struct ConfigScan {
  findings : Array[ConfigKeyFinding]
  applied : Array[String]
  ignored : Array[String]
  warnings : Array[String]
}

///|
#derive(Eq, Debug)
pub(all) struct DiagnosticCheck {
  name : String
  status : String
  message : String
}

///|
pub(all) struct DiagnosticInput {
  git_repository : Bool
  project_config_present : Bool
  project_config_ok : Bool
  project_config_warnings : Array[String]
  project_config_ignored : Array[String]
  pricing_present : Bool
  pricing_models : Array[String]
  pricing_updated_at : String
  token_envs_present : Array[String]
  token_envs_missing : Array[String]
  workspace_writable : Bool
  platform : String
  cwd : String
}

///|
pub(all) struct DiagnosticReport {
  checks : Array[DiagnosticCheck]
  failures : Int32
  warnings : Int32
}
