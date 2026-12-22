// Re-export of app:usecases@v1 public DTOs + error type (api:session@v2).
//
// Downstream consumers (cli, eval) must be able to construct option DTOs and
// read report fields without importing app/usecases directly: the dependency
// audit (`scripts/audit_deps.mbtx`) forbids cli from depending on app. These
// `pub type` aliases make the usecases public types reachable through
// `@session.*` while leaving the original definitions — and the v1 facade
// signatures, which still name `@usecases.*` — untouched. The aliases are
// transparent, so a value constructed as `@session.GenerateOptions` is the
// exact same type the facades accept and return.
//
// Only the types actually referenced by the public facade surface plus the
// shared error type are re-exported; the remaining usecases DTOs (e.g. the
// nested `GeneratedPage` / `SearchHit` record types) stay reachable through
// field reads on the re-exported reports, where downstream code uses type
// inference and never needs to name them.

// --- Option / report DTOs -------------------------------------------------

///|
/// Inputs for the `generate` use case (re-exported from app:usecases@v1).
pub type GenerateOptions = @usecases.GenerateOptions

///|
/// Result of the `generate` use case (re-exported from app:usecases@v1).
pub type GenerateReport = @usecases.GenerateReport

///|
/// Inputs for the `update` use case (re-exported from app:usecases@v1).
pub type UpdateOptions = @usecases.UpdateOptions

///|
/// Result of the `update` use case (re-exported from app:usecases@v1).
pub type UpdateReport = @usecases.UpdateReport

///|
/// Inputs for the `validate` use case (re-exported from app:usecases@v1).
pub type ValidateOptions = @usecases.ValidateOptions

///|
/// Result of the `validate` use case (re-exported from app:usecases@v1).
pub type ValidateReport = @usecases.ValidateReport

///|
/// Inputs for the `search` use case (re-exported from app:usecases@v1).
pub type SearchOptions = @usecases.SearchOptions

///|
/// Result of the `search` use case (re-exported from app:usecases@v1).
pub type SearchReport = @usecases.SearchReport

///|
/// Inputs for the `rebuild_index` use case (re-exported from app:usecases@v1).
pub type IndexOptions = @usecases.IndexOptions

///|
/// Result of the `rebuild_index` use case (re-exported from app:usecases@v1).
pub type IndexReport = @usecases.IndexReport

///|
/// Page output protocol format (re-exported from core:document@v1). PageIr
/// JSON is the sole publishable protocol (ADR-010); the Markdown variant is a
/// retired legacy token kept for source compatibility and old-state
/// recognition, rejected by `with_output_format` before any model call.
pub type OutputFormat = @document.OutputFormat

///|
/// Persisted editorial plan type (ADR-023; re-exported from core:plan@v1).
pub type EditorialPlan = @plan.EditorialPlan

///|
/// Bounded prebuilt retrieval materialization (ADR-033 Phase 1 additive).
pub type IndexMaterialization = @usecases.IndexMaterialization

///|
/// Generator mode vocabulary (ADR-033 Phase 3 additive, re-exported).
pub type GeneratorMode = @document.GeneratorMode

// --- Error type -----------------------------------------------------------

///|
/// The unified use-case error type (re-exported from app:usecases@v1). Wrapped
/// by `SessionError::UseCase` so downstream code can match on it and call
/// `kind()` / `message()` for exit-code mapping without importing app.
pub type UseCaseError = @usecases.UseCaseError

// --- Crash-recovery policy vocabulary (app:runner@v1, additive task-14) ----

///|
/// The durable publish journal milestone (re-exported from app:runner@v1) so a
/// caller of the recovery entry can inspect the observed journal state without
/// importing app.
pub type JournalMilestone = @runner.JournalMilestone

///|
/// The verified recovery evidence (re-exported from app:runner@v1): what the
/// assembly root observed before recovery drove the policy decision.
pub type RecoveryEvidence = @runner.RecoveryEvidence

///|
/// The pure recovery policy action (re-exported from app:runner@v1): discard an
/// uncommitted transaction, complete a committed one, restore the previous
/// version, or require a full rebuild.
pub type RecoveryAction = @runner.RecoveryAction
