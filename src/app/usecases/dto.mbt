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
/// The four injected public SPI implementations for one use-case run.
///
/// Generic over the concrete provider types so the use-case layer stays
/// provider-agnostic: api/session passes platform adapters, L0 tests pass
/// the spi Recording/Replay fakes. Fields are package-private; callers
/// construct with `Services::make` and pass the value to a use-case function.
pub struct Services[G, M, E, P] {
  git : G
  model : M
  embedding : E
  progress : P
}

///|
/// Build a Services bundle from the four SPI implementations. Unconstrained:
/// it is a pure data constructor. Trait bounds live on the use-case callers.
pub fn[G, M, E, P] Services::make(
  git : G,
  model : M,
  embedding : E,
  progress : P,
) -> Services[G, M, E, P] {
  Services::{ git, model, embedding, progress, }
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
  bytes_per_token : Double
  price_per_1k : Double
  source_link_mode : @document.SourceLinkMode
  source_link_commit : String?
  source_link_remote_base : String?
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
    bytes_per_token: 4.0,
    price_per_1k: 0.0,
    source_link_mode: @document.SourceLinkMode::Relative,
    source_link_commit: None,
    source_link_remote_base: None,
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
#derive(@debug.Debug)
pub(all) struct GeneratedPage {
  page_id : String
  package_root : String
  markdown : String
  fingerprint : String
  validation_ok : Bool
  success : Bool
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
