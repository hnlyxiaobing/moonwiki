// Public DTOs for app:usecases@v1.
//
// `Services` is the injected SPI container: api/session assembles the real
// platform adapters (or the spi fakes for L0) and passes one value per use
// case. The use-case layer never constructs a concrete provider — it only
// calls through the `pub(open)` trait bounds (architecture §4.1 / §5.4).
//
// Trait bounds are declared only on the use-case functions that actually
// exercise a trait method; `Services::make` and the struct itself carry no
// bounds (MoonBit rejects unused trait bounds under `-d`, and a pure data
// constructor exercises none).
//
// GenerateOptions / GenerateReport are the generate use-case contract.
// Remaining use-case DTOs are added alongside their modules in milestone M2.

// ---------------------------------------------------------------------------
// Services
// ---------------------------------------------------------------------------

///|
/// Result of a model-response cache lookup (architecture §7.3).
///
/// The cache is an optimization only: corrupt/incompatible entries become a
/// warning miss and the provider is called normally. A `Hit` response is
/// already zero-cost for this run (it must carry zero usage so a cache hit is
/// never billed twice and never settles tokens on the budget ledger).
#derive(Eq, Debug)
pub(all) enum ModelCacheLookup {
  /// A validated cached response (zero usage; no provider call, no reserve).
  Hit(@spi.ModelResponse)
  /// No usable entry exists; call the provider normally.
  Miss
  /// A corrupt/incompatible entry or cache failure was ignored; surface the
  /// fixed warning and call the provider normally.
  WarningMiss(String)
}

///|
/// Result of a put-if-absent cache store attempt.
///
/// A conflict is reported as a warning and never overwrites the existing
/// entry; a store failure is likewise non-fatal (cache is an optimization).
#derive(Eq, Debug)
pub(all) enum ModelCacheStore {
  /// The response was stored without replacing an existing entry.
  Stored
  /// The target already exists; the existing entry was left untouched.
  Conflict(String)
  /// The entry could not be stored; the run continues without failing.
  Failed(String)
}

///|
/// Injected model-response cache seam (architecture §7.3).
///
/// Like the sleeper seam, this is a caller-injected boundary, not a new public
/// SPI: `app/**` performs no filesystem I/O and owns no cache path. The
/// api/session assembly root builds these closures from `platform:local`'s
/// owner-only cache store and the complete request identity key.
struct ModelCacheHooks {
  load : (@spi.ModelRequest) -> ModelCacheLookup
  save : (@spi.ModelRequest, @spi.ModelResponse) -> ModelCacheStore
}

///|
/// Build model-cache hooks from the injected lookup and store functions.
pub fn ModelCacheHooks::make(
  load : (@spi.ModelRequest) -> ModelCacheLookup,
  save : (@spi.ModelRequest, @spi.ModelResponse) -> ModelCacheStore,
) -> ModelCacheHooks {
  ModelCacheHooks::{ load, save, }
}

///|
/// Look up one request in the injected cache.
pub fn ModelCacheHooks::load(
  self : ModelCacheHooks,
  request : @spi.ModelRequest,
) -> ModelCacheLookup {
  (self.load)(request)
}

///|
/// Store one successful response in the injected cache (put-if-absent).
pub fn ModelCacheHooks::save(
  self : ModelCacheHooks,
  request : @spi.ModelRequest,
  response : @spi.ModelResponse,
) -> ModelCacheStore {
  (self.save)(request, response)
}

///|
/// Result of a deterministic compiler cache lookup (ADR-033 Phase 4).
///
/// The cache is an optimization only: corrupt/incompatible entries become a
/// fixed warning miss and the deterministic base is recompiled normally. A
/// `Hit` carries the cached strict PageIr JSON payload, which the app layer
/// re-parses with `@document.PageIr::parse_json` before use.
#derive(Eq, Debug)
pub(all) enum DeterministicCacheLookup {
  Hit(String)
  Miss
  WarningMiss(String)
}

///|
/// Result of a put-if-absent deterministic cache store attempt.
#derive(Eq, Debug)
pub(all) enum DeterministicCacheStore {
  Stored
  Conflict(String)
  Failed(String)
}

///|
/// Injected deterministic fact/compile cache seam (ADR-033 Phase 4).
///
/// Like the model-response cache seam, `app/**` performs no filesystem I/O and
/// owns no cache path: the api/session assembly root builds these closures
/// from `platform:local`'s owner-only storage and the deterministic cache key.
struct DeterministicCacheHooks {
  load : (String) -> DeterministicCacheLookup
  save : (String, String) -> DeterministicCacheStore
}

///|
/// Build deterministic-cache hooks from injected lookup and store functions.
pub fn DeterministicCacheHooks::make(
  load : (String) -> DeterministicCacheLookup,
  save : (String, String) -> DeterministicCacheStore,
) -> DeterministicCacheHooks {
  DeterministicCacheHooks::{ load, save, }
}

///|
/// Look up one deterministic cache key.
pub fn DeterministicCacheHooks::load(
  self : DeterministicCacheHooks,
  key : String,
) -> DeterministicCacheLookup {
  (self.load)(key)
}

///|
/// Store one deterministic cache payload (put-if-absent).
pub fn DeterministicCacheHooks::save(
  self : DeterministicCacheHooks,
  key : String,
  payload : String,
) -> DeterministicCacheStore {
  (self.save)(key, payload)
}

///|
/// Optional out-of-process model-call runner (ADR-029).
///
/// The app layer owns every scheduling, budget and determinism decision; the
/// runner only executes a batch of independent `ModelRequest` values through
/// isolated native worker processes and returns one result per input position.
/// Injected by the assembly root for opt-in `--concurrency > 1`; absent in the
/// default serial path and in most L0 tests.
struct PageWorkerRunner {
  run_batch : (Array[@spi.ModelRequest], Int32, () -> Bool) -> Array[
    Result[@spi.ModelResponse, @spi.SpiError],
  ]
  batch_reasoning : Ref[Array[Int32?]]
  batch_elapsed : Ref[Array[Int64?]]
}

///|
/// Build a page-worker runner from its batch closure.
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
/// Build a page-worker runner sharing an explicit indexed reasoning slot
/// (ADR-043). After each `run_batch` the slot holds one `Int32?` per input
/// position (or `None` where unknown), read via `take_batch_reasoning`.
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
/// Build a page-worker runner with explicit reasoning and elapsed-ms slots.
/// `batch_elapsed` carries one `Int64?` per input position (worker-measured
/// `provider_complete` duration in ms) and is read via `take_batch_elapsed_ms`.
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
/// Consume the per-position `reasoning_tokens` of the last executed batch
/// (clears the slot so a skipped/failed batch never reuses stale entries).
pub fn PageWorkerRunner::take_batch_reasoning(
  self : PageWorkerRunner,
) -> Array[Int32?] {
  let out = self.batch_reasoning.val
  self.batch_reasoning.val = []
  out
}

///|
/// Consume the per-position worker-measured `elapsed_ms` of the last executed
/// batch (clears the slot so a skipped/failed batch never reuses stale values).
pub fn PageWorkerRunner::take_batch_elapsed_ms(
  self : PageWorkerRunner,
) -> Array[Int64?] {
  let out = self.batch_elapsed.val
  self.batch_elapsed.val = []
  out
}

///|
/// Execute one batch of model requests. The returned array must have the same
/// length and order as `requests`; missing entries are treated as worker
/// failures by the caller.
pub fn PageWorkerRunner::run_batch(
  self : PageWorkerRunner,
  requests : Array[@spi.ModelRequest],
  concurrency : Int32,
  is_cancelled : () -> Bool,
) -> Array[Result[@spi.ModelResponse, @spi.SpiError]] {
  (self.run_batch)(requests, concurrency, is_cancelled)
}

///|
/// The four injected public SPI implementations for one use-case run, plus the
/// injected backoff sleeper used by the provider retry loop and an optional
/// model-response cache seam.
///
/// Generic over the concrete provider types so the use-case layer stays
/// provider-agnostic: api/session passes platform adapters, L0 tests pass
/// the spi Recording/Replay fakes. Fields are package-private; callers
/// construct with `Services::make` and pass the value to a use-case function.
///
/// The `sleeper` field is an injection seam, not a new public port: `app/**`
/// must never read a clock or block, so provider-retry backoff is delegated to
/// the caller-injected delay function (`Services::with_sleeper`). The default
/// from `Services::make` is a no-op, which keeps offline L0 tests instant and
/// deterministic; the real assembly root (task-10) injects
/// `platform/local`'s blocking sleep.
///
/// The `model_cache` field is an optional injection seam for the user-level
/// model response cache (architecture §7.3); `None` means no cache access at
/// all (the default for L0 tests and `--no-cache` runs).
///
/// The `snapshot_commit_resolver` field is an optional injection seam for the
/// resolved snapshot commit (ADR-031). The frozen `GitAccess` trait exposes
/// only a `SnapshotHandle`, so the default assembly root injects a lookup over
/// the concrete git adapter; the default returns `None` (existing tests and
/// fake-git callers keep their exact behavior).
pub struct Services[G, M, E, P] {
  git : G
  model : M
  embedding : E
  progress : P
  sleeper : (Int64) -> Unit
  model_cache : ModelCacheHooks?
  /// Optional deterministic fact/compile cache seam (ADR-033 Phase 4);
  /// `None` means no deterministic cache access at all (default and
  /// `--no-cache` runs).
  deterministic_cache : DeterministicCacheHooks?
  snapshot_commit_resolver : (@spi.SnapshotHandle) -> String?
  /// Optional offline profiling hook (ADR-033 Phase 0; never set by product
  /// entry points). App code reports stage marks to the injected callback and
  /// never reads a clock itself.
  profile_hook : ((String) -> Unit)?
  /// Optional native multi-process worker runner (ADR-029); `None` keeps the
  /// serial default path byte-identical.
  page_worker : PageWorkerRunner?
  /// Optional per-run reasoning_tokens diagnostic tracker (ADR-043); `None`
  /// keeps default behavior and diagnostics byte-identical.
  reasoning_tracker : ReasoningTracker?
}

///|
/// Build a Services bundle from the four SPI implementations. Unconstrained:
/// it is a pure data constructor. Trait bounds live on the use-case callers.
/// The retry sleeper defaults to a no-op (instant, test-safe); replace it with
/// `Services::with_sleeper` when a real blocking sleep is wanted. The model
/// cache is disabled by default; attach it with `Services::with_model_cache`.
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
/// Attach the injected backoff sleeper used between provider retry attempts.
///
/// Additive: the four-argument `Services::make` still works (no-op sleeper), so
/// existing callers and assertions are unchanged. The sleeper receives the
/// delay in milliseconds; it must not decide anything (the retry policy is pure
/// and already computed the delay).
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
/// Attach the injected model-response cache hooks (architecture §7.3).
///
/// Additive: without this call `Services` behaves exactly as before and makes
/// no cache/filesystem access. The api/session facade attaches hooks only when
/// the CLI did not pass `--no-cache`.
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
/// Attach the injected deterministic fact/compile cache hooks (ADR-033
/// Phase 4). Additive: without this call `Services` makes no deterministic
/// cache access; the api/session facade attaches hooks only when the CLI did
/// not pass `--no-cache`.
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
/// Attach an optional resolved-snapshot-commit lookup (ADR-031).
///
/// Additive: without this call `Services` behaves exactly as before and
/// canonical snapshots derive `commit`/`source_kind` from `Source` alone. The
/// real assembly root installs a lookup over the concrete git adapter so a
/// local Git repository path records its resolved HEAD (and a remote branch /
/// tag / default records the resolved commit) instead of degrading to
/// `local-directory-no-commit` / `git-commit-missing`.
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
/// Attach an optional offline profiling hook (additive; default `None`).
/// App code reports fixed stage names to the hook and never reads a clock.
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
/// Attach the opt-in native multi-process worker runner (ADR-029).
/// Additive; absent means the serial parent process remains the only model
/// caller. The app layer uses it only when `concurrency > 1` and generator is
/// `llm`.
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
/// Attach the per-run reasoning_tokens diagnostic tracker (ADR-043).
/// Additive: without this call `Services` never records reasoning diagnostics.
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
/// Sleep for `delay_ms` through the injected sleeper. The use-case layer never
/// reads a clock; with the default no-op sleeper this is a pure no-op.
pub fn[G, M, E, P] Services::sleep(
  self : Services[G, M, E, P],
  delay_ms : Int64,
) -> Unit {
  (self.sleeper)(delay_ms)
}

// ---------------------------------------------------------------------------
// GenerateOptions
// ---------------------------------------------------------------------------

///|
/// Inputs for the `generate` use case. All time / identity values are injected
/// by the caller — the use-case layer reads no clock and generates no random
/// ids (architecture §4.3 / redlines).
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
  /// Page-count cap for the planner: `0` means "auto" (derived from repository
  /// size by `core:plan`), a positive value is clamped to the 30-page hard cap.
  max_pages : Int32
  /// Per-page model output budget in tokens. `0` (default) derives a
  /// deterministic budget from the page `DocKind` and its evidence size
  /// (ADR-012 §A); a positive value overrides it (clamped to the documented
  /// bounds). This is a request parameter, not a budget-ledger change.
  max_output_tokens : Int32
  /// ADR-022: when true, completeness (short/section/source/diagram) findings
  /// and the aggregate source-citation-ratio gate block publication as before;
  /// the default (false) records them as warnings and publishes trust-verified
  /// pages. Hard trust/structural gates are always blocking.
  strict_quality : Bool
  /// ADR-023 planning mode: deterministic (default, file-count auto tiers) or
  /// llm (bounded editorial planner with deterministic expansion/fallback).
  planning : @plan.PlanningMode
  /// ADR-023 persisted editorial plan offered for reuse when its structure key
  /// and model/prompt identity still match the current candidate set.
  previous_editorial_plan : @plan.EditorialPlan?
  /// ADR-033 Phase 3 generator mode (`llm` default, `hybrid`, `deterministic`).
  generator : @document.GeneratorMode
  bytes_per_token : Double
  price_per_1k : Double
  /// User-maintained price-table path that produced `price_per_1k`
  /// (product-spec §10.2: the report must name the table and its update time).
  /// `None` when no price row was applied, so `report.json` says
  /// `"pricing":null` instead of claiming a source it never used.
  pricing_source : String?
  /// The price table's own `updated_at` provenance value (may be empty).
  pricing_updated_at : String?
  source_link_mode : @document.SourceLinkMode
  source_link_commit : String?
  source_link_remote_base : String?
  /// Number of directory segments between the repository root and the output
  /// root (`wiki` -> 1, `docs/wiki` -> 2). Relative source links for a page at
  /// `<out>/<tree_id>/<leaf>.md` climb `output_dir_depth + tree_id_depth`
  /// levels; additive with default 1 so existing callers are unchanged.
  output_dir_depth : Int32
  /// Model output protocol: strict PageIr JSON (the sole publish protocol).
  /// `OutputFormat::Markdown` is kept only for source compatibility and old
  /// state recognition: `generate` / `update` / `update_incremental` reject it
  /// with `InvalidInput` before any snapshot or model call, and Markdown is
  /// produced only as a rendering product of PageJson (ADR-010 §A/§B).
  output_format : @document.OutputFormat
  /// Tool version recorded in `report.json` (`moonwiki <version>`), injected
  /// by the entry layer so the report never claims a milestone placeholder.
  tool_version : String
  /// Maximum package depth planned before deeper packages are folded into
  /// their ancestor module page (monorepo.max_deep_packages; 8 by default).
  max_deep_packages : Int32
  /// Whether unresolved/dangling citations are a blocking validation error.
  require_citations : Bool
  /// Whether unsupported/unsafe Mermaid diagrams are blocked (or degraded).
  require_mermaid_check : Bool
  /// Emit a quality warning when documented coverage falls below this ratio.
  coverage_warn_below : Double
  /// Minimum source-code share of valid citations required before publishing
  /// (ADR-017), in basis points (6000 = 60%); `0` explicitly disables the gate.
  min_source_citation_ratio_bps : Int32
  /// Thin-package max eligible files (ADR-013): `0` uses the built-in default
  /// `1`; valid range `0..=8`.
  thin_max_files : Int32
  /// Thin-package max eligible bytes (ADR-013): `0` uses the built-in default
  /// `4096`; valid range `4096..=65536`.
  thin_max_bytes : Int64
  /// Effective response/header/generation timeout in ms (ADR-037) used only
  /// for diagnostics/circuit-breaker warnings; the transport receives the
  /// same value through the trusted assembly. `0` resolves to the default
  /// 300 000 ms.
  response_timeout_ms : Int32
  /// Opt-in model-page concurrency (ADR-029): 1 is the default serial path;
  /// explicit values above 4 clamp to 4 at the CLI boundary. Only the default
  /// `llm` generator uses native workers; synthetic/deterministic/planning
  /// tasks stay serial in the parent.
  concurrency : Int32
}

///|
/// Sensible offline-safe defaults: unlimited budget, auto scope, relative
/// source links, zero pricing (so cost estimates are deterministic 0 in L0).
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

// ---------------------------------------------------------------------------
// GenerateReport
// ---------------------------------------------------------------------------

///|
/// One generated (or failed) page artifact. `markdown` is the rendered page
/// body; `validation_ok` mirrors the document-layer report; `success` is
/// false when the page could not be produced (model failure, budget,
/// cancellation) and a placeholder was emitted instead.
///
/// `ir_json` is the strict PageIr JSON rendered for the page (the model IR
/// after the deterministic template layer, so it is the exact IR the page was
/// rendered from; audit P0-1/P0-3). It drives reference validation, the
/// rendered-citation audit and the rendered Markdown, and is persisted as a
/// sidecar so `mw validate` can re-check the same references and page
/// contract. `None` means the page was withheld before a publishable PageIr
/// could be produced (no IR sidecar is written for a withheld page).
#derive(@debug.Debug)
pub(all) struct GeneratedPage {
  page_id : String
  package_root : String
  markdown : String
  fingerprint : String
  validation_ok : Bool
  success : Bool
  ir_json : String?
  /// Evidence ids the page's own context pack contained (sorted/deduped by
  /// reporting), plus the effective selector budget used to build it.
  evidence_ids : Array[String]
  evidence_top_k : Int32
  evidence_budget_chars : Int32
  /// Real validation findings recorded for the page and which validation
  /// families actually ran on its body. A PageJson page that reached the
  /// post-render gate runs all five families (including the rendered-citation
  /// audit under `references`); a page withheld before validation (provider
  /// error or malformed output) leaves them `false`, and `not_run` reports
  /// those honestly.
  validation_items : Array[@reporting.ValidationItem]
  links_checked : Bool
  references_checked : Bool
  mermaid_checked : Bool
  frontmatter_checked : Bool
  /// Whether the page contract (required sections, diagrams, sources,
  /// minimum length, TOC) was executed for this page. Additive; the PageJson
  /// gate always executes it before publication.
  contract_checked : Bool
  /// ADR-027 compact contract provenance: the reduced body-length floor
  /// derived from a granted output budget below the full contract requirement
  /// (None when the page used the full contract). Persisted in workspace state
  /// so `mw validate --strict` re-checks the same effective contract.
  compact_min_chars : Int32?
}

///|
/// Result of the `generate` use case. Aggregates the canonical snapshot, the
/// plan, every produced page, coverage, the rendered report (None on
/// dry-run), budget totals and the final publish phase.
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
  /// Additive ADR-019 C0: eligible files skipped while chunking.
  skipped_files : Int32
  /// Additive ADR-019 C0: deterministic `(reason, count)` skip breakdown.
  skipped_reasons : Array[(String, Int32)]
  /// Additive ADR-023: accepted/reused editorial plan to persist (only when
  /// `--planning llm` produced or reused one; `None` on deterministic/fallback).
  editorial_plan : @plan.EditorialPlan?
  /// Additive ADR-033 Phase 1: bounded prebuilt retrieval materialization for
  /// the shared index export path (`None` when unavailable or over bound).
  index_materialization : IndexMaterialization?
  /// Additive ADR-033 Phase 3: non-default generator summary (`None` for the
  /// historical `llm` generator so existing report/state bytes stay unchanged).
  generation_summary : @reporting.GenerationSummary?
}

///|
/// Total accepted pages (success == true).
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
/// Total failed / placeholder pages.
pub fn GenerateReport::failed_count(self : GenerateReport) -> Int32 {
  self.pages.length() - self.accepted_count()
}

// ---------------------------------------------------------------------------
// UpdateOptions
// ---------------------------------------------------------------------------

///|
/// Inputs for the `update` use case (architecture §6.2). The previous canonical
/// snapshot and the page states recorded at the last generation are injected by
/// the caller (api/session loads them from persisted state — the use-case layer
/// reads no disk). `base` carries the common generation options; `previous_
/// handle` is the optional previously-prepared snapshot handle used only to
/// query `GitAccess::compare` for a candidate-change hint (the manifest /
/// fingerprint comparison in core:change is the final authority, §6.2 rule 1).
pub(all) struct UpdateOptions {
  base : GenerateOptions
  previous_snapshot : @model.Snapshot
  previous_pages : Array[@change.PageState]
  previous_handle : @spi.SnapshotHandle?
}

///|
/// Build update options from the common generation options plus the previous
/// snapshot and page states. The compare hint handle defaults to `None`.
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
/// Attach a previously-prepared snapshot handle so the update queries
/// `GitAccess::compare` for candidate changes (hint only).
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

// ---------------------------------------------------------------------------
// UpdateReport
// ---------------------------------------------------------------------------

///|
/// Result of the `update` use case. `regenerated` lists pages produced in this
/// run (only invalidated pages); `carried_forward` counts pages left untouched
/// because they were up to date. `no_change` mirrors the change report: true
/// when nothing changed and no page was invalidated — zero model calls and the
/// publish transaction stays `Idle`.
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
  /// Additive ADR-019 C0: eligible files skipped while chunking.
  skipped_files : Int32
  /// Additive ADR-019 C0: deterministic `(reason, count)` skip breakdown.
  skipped_reasons : Array[(String, Int32)]
  /// Additive ADR-023: accepted/reused editorial plan for `.moonwiki/plan.json`.
  editorial_plan : @plan.EditorialPlan?
  /// Additive ADR-033 Phase 1: bounded prebuilt retrieval materialization.
  index_materialization : IndexMaterialization?
  /// Additive ADR-033 Phase 3: non-default generator summary.
  generation_summary : @reporting.GenerationSummary?
}

///|
/// Number of regenerated pages that succeeded.
pub fn UpdateReport::regenerated_count(self : UpdateReport) -> Int32 {
  let mut n : Int32 = 0
  for p in self.regenerated {
    if p.success {
      n = n + 1
    }
  }
  n
}

// ===========================================================================
// M2: validate / search / index / config / doctor DTOs
// ===========================================================================

// ---------------------------------------------------------------------------
// validate
// ---------------------------------------------------------------------------

///|
/// One page to validate: its rendered markdown and the optional PageIr JSON
/// front-matter block used for reference validation.
pub(all) struct ValidatePageInput {
  page_id : String
  markdown : String
  ir_json : String?
}

///|
/// Per-page validation outcome. `unverified` is true when source-line /
/// reference checks could not run for this page (no snapshot, empty evidence
/// pool, or no parseable PageIr JSON), so validate never claims a full pass it
/// did not perform (architecture §6.3).
pub(all) struct PageValidationResult {
  page_id : String
  is_ok : Bool
  error_count : Int32
  warning_count : Int32
  unverified : Bool
}

///|
/// Inputs for the `validate` use case. `snapshot` is optional: when `None`,
/// only markdown structure + internal links are validated and every result is
/// marked `unverified`. `evidence` is the evidence list used by
/// `document.validate_references`; when empty, reference checks cannot run and
/// every page is likewise marked `unverified`.
pub(all) struct ValidateOptions {
  run_id : String
  pages : Array[ValidatePageInput]
  snapshot : @model.Snapshot?
  evidence : Array[@model.Evidence]
  allowed_paths : Array[String]
}

///|
/// Result of the `validate` use case: the merged report across all pages plus
/// a per-page breakdown.
pub(all) struct ValidateReport {
  run_id : String
  merged : @document.ValidationReport
  page_results : Array[PageValidationResult]
  is_ok : Bool
  unverified : Bool
}

// ---------------------------------------------------------------------------
// search
// ---------------------------------------------------------------------------

///|
/// Inputs for the `search` use case (BM25 over the snapshot's chunk index).
/// Zero model, zero network (architecture §6.3).
pub(all) struct SearchOptions {
  run_id : String
  source : @spi.Source
  inventory_policy : @spi.InventoryPolicy
  query : String
  limit : Int32
  /// Optional prebuilt BM25 store files (ADR-020), as `(relative_name,
  /// content)` pairs (`manifest.json`/`docs.jsonl`/`postings.jsonl`, with or
  /// without the `bm25/` prefix). When present and valid, `search` queries the
  /// parsed index directly without touching the snapshot or source; when
  /// missing, corrupt or incompatible it falls back to rebuilding the index
  /// from source and reports a fixed warning.
  prebuilt_index_files : Array[(String, String)]?
}

///|
/// One search hit (a scored chunk).
pub(all) struct SearchHit {
  path : String
  start_line : Int32
  end_line : Int32
  score : Double
  text : String
  /// Stable chunk id (`path:start-end`), additive per ADR-020.
  id : String
  /// Heading breadcrumb of the chunk, additive per ADR-020.
  heading_path : Array[String]
  /// Content hash of the source file the chunk came from (ADR-020).
  content_hash : String
  /// Deterministic single-line, length-bounded excerpt of `text` (ADR-020).
  snippet : String
}

///|
/// Result of the `search` use case. `partial` is true when the index was built
/// over an incomplete manifest (some eligible files failed to read / chunk) —
/// §6.3 requires that status to be surfaced, never hidden.
///
/// `index_source` is `"prebuilt"` when the index came from `prebuilt_index_files`
/// and `"memory"` when it was rebuilt from source (ADR-020). `warnings` carries
/// fixed, content-free diagnostics such as a prebuilt-index fallback.
pub(all) struct SearchReport {
  run_id : String
  query : String
  hits : Array[SearchHit]
  index_chunk_count : Int32
  partial : Bool
  /// `"prebuilt"` or `"memory"` (ADR-020).
  index_source : String
  /// Fixed, stable warnings surfaced by the search path (ADR-020).
  warnings : Array[String]
}

// ---------------------------------------------------------------------------
// index rebuild
// ---------------------------------------------------------------------------

///|
/// Inputs for the `rebuild_index` use case. Index rebuild only refreshes the
/// retrieval index + manifest; it never calls the model and never advances the
/// page-generation publish state (architecture §6.3).
pub(all) struct IndexOptions {
  run_id : String
  source : @spi.Source
  inventory_policy : @spi.InventoryPolicy
}

///|
/// Result of an index rebuild. `files_indexed` counts eligible files that
/// produced at least one chunk; `partial` is true when any eligible file was
/// skipped.
pub(all) struct IndexReport {
  run_id : String
  snapshot : @model.Snapshot
  chunk_count : Int32
  files_indexed : Int32
  files_eligible : Int32
  partial : Bool
  /// The evidence pool derived from the rebuilt chunks. `mw validate` reuses it
  /// so reference checks can run without re-chunking (audit P0-2). Additive to
  /// the `api:session@v2` re-export surface.
  evidence : Array[@model.Evidence]
  /// Additive ADR-019 C0: eligible files skipped while chunking.
  skipped_files : Int32
  /// Additive ADR-019 C0: deterministic `(reason, count)` skip breakdown.
  skipped_reasons : Array[(String, Int32)]
}

// ---------------------------------------------------------------------------
// config (trust-domain validation)
// ---------------------------------------------------------------------------

///|
/// A parsed view of one config source's top-level keys. The use-case layer
/// does not parse TOML or read files — the caller (api/session) parses the
/// config and injects this view. `source` labels the origin ("repo" / "user").
pub(all) struct RepoConfigView {
  source : String
  present_keys : Array[String]
}

///|
/// One trust-domain violation.
pub(all) struct ConfigViolation {
  key : String
  reason : String
}

///|
/// Inputs for the `validate_config` use case: the repository config view (which
/// must never carry connection / credential / pricing fields per the trust
/// redlines) and the optional user-level config view (where those fields are
/// allowed to originate).
pub(all) struct ConfigOptions {
  run_id : String
  repo_config : RepoConfigView
  user_config : RepoConfigView?
}

///|
/// Result of config trust-domain validation. `is_ok` is true only when the
/// repository config carries none of the forbidden keys.
pub(all) struct ConfigReport {
  run_id : String
  is_ok : Bool
  violations : Array[ConfigViolation]
  repo_ok : Bool
}

// ---------------------------------------------------------------------------
// doctor (consistency diagnostics)
// ---------------------------------------------------------------------------

///|
/// Inputs for the `doctor` use case: the previously generated canonical
/// snapshot + page states, compared against a freshly built current snapshot
/// to surface drift / missing pages (architecture §6.3 diagnostics). Zero
/// model, zero network.
pub(all) struct DoctorOptions {
  run_id : String
  source : @spi.Source
  inventory_policy : @spi.InventoryPolicy
  previous_snapshot : @model.Snapshot
  previous_pages : Array[@change.PageState]
}

///|
/// Result of a consistency diagnostic. `is_consistent` is true when the
/// current snapshot shows no content/manifest change and no previously
/// generated page is invalidated or missing.
pub(all) struct DoctorReport {
  run_id : String
  snapshot : @model.Snapshot
  change_report : @change.ChangeReport
  drifted_pages : Array[String]
  missing_pages : Array[String]
  is_consistent : Bool
  warnings : Array[String]
}

// ===========================================================================
// task-7: pricing-table / config-trust / environment-diagnosis DTOs
//
// These are additive M3 (task-7) contracts. They carry no behaviour: the pure
// semantics live in pricing.mbt / config.mbt / doctor.mbt, and the entry layer
// (cli) parses user input into them through the api:session re-export wall.
// ===========================================================================

// ---------------------------------------------------------------------------
// pricing table (product-spec §6.5 / §10.2)
// ---------------------------------------------------------------------------

///|
/// One user-maintained model price row, in integer micro-USD per million tokens
/// (exact; no floating-point rounding in the trust/budget decision).
#derive(Eq, Debug)
pub(all) struct ModelPrice {
  model : String
  input_micro_usd_per_million : Int64
  output_micro_usd_per_million : Int64
}

///|
/// A parsed user-maintained price table. \`source\` and \`updated_at\` are
/// provenance strings only (reported by the cli / doctor, never used for
/// accounting); \`prices\` keeps the caller order.
#derive(Eq, Debug)
pub(all) struct PricingTable {
  source : String
  updated_at : String
  prices : Array[ModelPrice]
}

// ---------------------------------------------------------------------------
// repository-config trust scan
// ---------------------------------------------------------------------------

///|
/// One classified repository-config key with a primitive \`kind\` spelling
/// (\`"safe"\` / \`"narrow"\` / \`"forbidden"\` / \`"unknown"\`).
#derive(Eq, Debug)
pub(all) struct ConfigKeyFinding {
  key : String
  kind : String
  reason : String
}

///|
/// Result of scanning a repository config: honoured keys, dropped keys and
/// actionable warnings. The scan never retains a dropped value.
pub(all) struct ConfigScan {
  findings : Array[ConfigKeyFinding]
  applied : Array[String]
  ignored : Array[String]
  warnings : Array[String]
}

// ---------------------------------------------------------------------------
// environment diagnosis (mw doctor, product-spec §6.1)
// ---------------------------------------------------------------------------

///|
/// One environment check. \`status\` is a primitive spelling:
/// \`"ok"\` / \`"warn"\` / \`"fail"\` (failures map to exit code 2 at the cli).
#derive(Eq, Debug)
pub(all) struct DiagnosticCheck {
  name : String
  status : String
  message : String
}

///|
/// Primitive environment facts collected at the entry boundary (no I/O or env
/// read happens in this layer, and no credential VALUE is ever carried: only
/// the presence of a named environment variable).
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
/// Result of the environment diagnosis: every check in deterministic order plus
/// failure / warning counts (the cli maps \`failures > 0\` to exit code 2).
pub(all) struct DiagnosticReport {
  checks : Array[DiagnosticCheck]
  failures : Int32
  warnings : Int32
}
