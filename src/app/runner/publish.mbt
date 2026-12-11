///|
/// Publish transaction skeleton: three-phase state commit (artifacts ->
/// manifest+report -> state) with explicit partial-publish handling.
///
/// Architecture redline (§状态提交顺序): all **artifacts** are written
/// and validated first; the **manifest** and **report** are written second;
/// only when both phases succeed is the **state** last committed. This
/// guarantees a crash at any point before the final state commit leaves
/// the workspace in a self-consistent "no publish yet" state — readers
/// always see either the prior stable state or the brand-new one, never
/// a half-written hybrid.
///
/// Phases are modelled as an enum so the scheduler can check invariants
/// (e.g. "must be Idle before starting") and produce a clear error when
/// a phase transition is illegal.

// ---------------------------------------------------------------------------
// Phase
// ---------------------------------------------------------------------------

///|
/// The three-phase publish transaction phases.
///
/// ```text
/// Idle
///  -> (emit_artifacts)
/// ArtifactsWritten
///  -> (bind_manifest_and_report)
/// ManifestCommitted
///  -> (commit_state)
/// StateCommitted   (final)
/// ```
///
/// Explicit partial publish (some artifacts / manifest steps succeed but
/// state cannot be committed) lands in `PartialPublished`, which keeps
/// every emitted artifact on disk but leaves the state rollback boundary
/// clear for a future repair pass.
#derive(Eq, Debug)
pub(all) enum PublishPhase {
  /// No publish in flight.
  Idle
  /// Artifacts (page files, embeddings, chunk caches) are written but
  /// manifest / report / state are not yet committed.
  ArtifactsWritten
  /// Manifest and report are written and validated; state is still not
  /// committed.
  ManifestCommitted
  /// State commit is done — publish fully visible to readers.
  StateCommitted
  /// Explicit partial publish: some artifacts were written but the run
  /// could not commit state (budget exhaustion, cancellation, ...).
  PartialPublished(String)
}

///|
/// Stable label for the phase.
pub fn PublishPhase::label(self : PublishPhase) -> String {
  match self {
    Idle => "Idle"
    ArtifactsWritten => "ArtifactsWritten"
    ManifestCommitted => "ManifestCommitted"
    StateCommitted => "StateCommitted"
    PartialPublished(_) => "PartialPublished"
  }
}

// ---------------------------------------------------------------------------
// PublishTransaction
// ---------------------------------------------------------------------------

///|
/// A single three-phase publish transaction.
///
/// For L0 the transaction is pure: it never writes real files. Each
/// phase transition records itself by appending a stable event string to
/// `log`; callers provide the actual artifact / manifest / state content
/// via setter methods (opaque `String` blobs — will be typed by M2+).
///
/// MoonBit record fields are immutable by default; mutable state lives
/// in `Array[...]` wrappers so phase transitions can be recorded in place.
pub struct PublishTransaction {
  run_id : String
  phase : Array[PublishPhase]
  artifacts : Array[String]
  manifest_blob : Array[String?]
  report_blob : Array[String?]
  state_blob : Array[String?]
  log : Array[String]
  budget : BudgetLedger
}

///|
/// Start a new publish transaction. The caller owns the `BudgetLedger`
/// reference (not copied) so the transaction can sanity-check reserved
/// totals before state commit.
pub fn PublishTransaction::start(
  run_id : String,
  budget : BudgetLedger,
) -> PublishTransaction {
  PublishTransaction::{
    run_id,
    phase: [Idle],
    artifacts: [],
    manifest_blob: [None],
    report_blob: [None],
    state_blob: [None],
    log: ["start run=" + run_id],
    budget,
  }
}

///|
/// Current phase (read-only).
pub fn PublishTransaction::phase(self : PublishTransaction) -> PublishPhase {
  self.phase[0]
}

///|
/// The run_id this transaction belongs to.
pub fn PublishTransaction::run_id(self : PublishTransaction) -> String {
  self.run_id
}

///|
/// Event log (read-only). One stable string per phase transition.
pub fn PublishTransaction::log(self : PublishTransaction) -> ArrayView[String] {
  self.log.clamped_view()
}

///|
fn set_phase(self : PublishTransaction, p : PublishPhase) -> Unit {
  self.phase[0] = p
  ()
}

///|
/// Add one artifact id to the transaction's artifact list. Idempotent by
/// string content; only rejects when the phase is past `ArtifactsWritten`
/// (callers must write all artifacts before advancing).
pub fn PublishTransaction::add_artifact(
  self : PublishTransaction,
  id : String,
) -> Result[Unit, RunnerError] {
  let cur = self.phase[0]
  match cur {
    Idle | ArtifactsWritten => ()
    _ => return Err(PublishError("cannot add artifact in phase " + cur.label()))
  }
  for a in self.artifacts {
    if a == id {
      return Ok(())
    }
  }
  self.artifacts.push(id)
  Ok(())
}

///|
/// Declare all artifacts written. Validates that every registered artifact
/// is present (in L0 we only track ids — actual content is M2+).
pub fn PublishTransaction::emit_artifacts(
  self : PublishTransaction,
) -> Result[Unit, RunnerError] {
  match self.phase[0] {
    Idle => ()
    other =>
      return Err(
        PublishError("emit_artifacts requires Idle phase, got " + other.label()),
      )
  }
  if self.artifacts.length() == 0 {
    return Err(PublishError("emit_artifacts requires at least one artifact"))
  }
  set_phase(self, ArtifactsWritten)
  self.log.push(
    "artifacts_written count=" + self.artifacts.length().to_string(),
  )
  Ok(())
}

///|
/// Bind the serialized manifest + report blob and validate they are both
/// present and non-empty.
pub fn PublishTransaction::bind_manifest_and_report(
  self : PublishTransaction,
  manifest : String,
  report : String,
) -> Result[Unit, RunnerError] {
  match self.phase[0] {
    ArtifactsWritten => ()
    other =>
      return Err(
        PublishError(
          "bind_manifest requires ArtifactsWritten phase, got " + other.label(),
        ),
      )
  }
  if manifest.length() == 0 {
    return Err(PublishError("manifest blob is empty"))
  }
  if report.length() == 0 {
    return Err(PublishError("report blob is empty"))
  }
  self.manifest_blob[0] = Some(manifest)
  self.report_blob[0] = Some(report)
  set_phase(self, ManifestCommitted)
  self.log.push("manifest_committed")
  Ok(())
}

///|
/// Final state commit. The transaction checks the ledger is idle (no
/// pending reserves) and that manifest/report are both present before
/// binding `state`. After this call the publish is fully visible to
/// readers.
pub fn PublishTransaction::commit_state(
  self : PublishTransaction,
) -> Result[Unit, RunnerError] {
  match self.phase[0] {
    ManifestCommitted => ()
    other =>
      return Err(
        PublishError(
          "commit_state requires ManifestCommitted phase, got " + other.label(),
        ),
      )
  }
  match self.manifest_blob[0] {
    Some(_) => ()
    None =>
      return Err(PublishError("manifest blob missing before state commit"))
  }
  match self.report_blob[0] {
    Some(_) => ()
    None => return Err(PublishError("report blob missing before state commit"))
  }
  if !self.budget.is_idle() {
    return Err(
      PublishError(
        "budget ledger not idle at state commit; pending_count=" +
        self.budget.pending_count().to_string(),
      ),
    )
  }
  self.state_blob[0] = Some("committed")
  set_phase(self, StateCommitted)
  self.log.push("state_committed")
  Ok(())
}

///|
/// Explicit partial publish: caller decided the run cannot finish and
/// wants to stop here. `reason` is a stable human-readable string.
///
/// Any phase can transition to `PartialPublished` — it is a terminal
/// short-circuit that records the reason and preserves every earlier
/// transition event.
pub fn PublishTransaction::partial_publish(
  self : PublishTransaction,
  reason : String,
) -> Result[Unit, RunnerError] {
  let cur = self.phase[0]
  match cur {
    StateCommitted | PartialPublished(_) =>
      return Err(PublishError("partial_publish invalid after " + cur.label()))
    _ => ()
  }
  set_phase(self, PartialPublished(reason))
  self.log.push("partial_publish reason=" + reason)
  Ok(())
}

// ---------------------------------------------------------------------------
// Workspace state policy (architecture section 7.1)
// ---------------------------------------------------------------------------
//
// `.moonwiki/state.json` is the durable incremental baseline. The api layer
// owns its schema (canonical JSON, versioning), the platform layer owns the
// atomic persistence, and this package owns the *pure policy* that decides what
// the state may claim:
//
//   * which per-page disposition a finished run may record;
//   * whether a run is allowed to claim `complete=true`;
//   * whether an existing state file may be used as the baseline or must be
//     rebuilt explicitly (never silently overwritten).
//
// The on-wire tokens are kept here as literals so app/runner and the api
// serializer can be checked independently against the same contract (the same
// technique as the publish-journal milestone tokens in recovery.mbt).

///|
/// The workspace-relative location of the generation state file.
///
/// Kept as a literal on purpose: the api/platform layers already know this
/// cross-package contract (architecture section 7.1 / product-spec section
/// 5.2), and pinning it here lets their tests assert the same value without
/// importing each other.
pub let state_file_relative : String = ".moonwiki/state.json"

///|
/// How one page's provenance is recorded in `.moonwiki/state.json`.
///
/// Only outcomes a finished run can actually observe are modelled: a page is
/// generated, its generation failed (no artifact published), or it was planned
/// but never attempted (cancellation). Manual-edit preservation is an
/// incremental-update concern and is deliberately not implied here.
#derive(Eq, Debug)
pub(all) enum StatePageStatus {
  /// The page was generated and published in this run.
  Generated
  /// The page was planned but generation failed; no page artifact was
  /// published and the next run must try again.
  Failed
  /// The page was planned but never attempted (cancellation); the next run
  /// must generate it.
  Pending
}

///|
/// The on-wire `status` token for the page disposition.
pub fn StatePageStatus::token(self : StatePageStatus) -> String {
  match self {
    Generated => "generated"
    Failed => "failed"
    Pending => "pending"
  }
}

///|
/// Parse an on-wire `status` token.
///
/// Unknown tokens are rejected instead of being guessed at: a state file that
/// this build cannot interpret must be reported (and rebuilt explicitly), never
/// silently reinterpreted.
pub fn StatePageStatus::from_token(
  token : String,
) -> Result[StatePageStatus, String] {
  if token == "generated" {
    Ok(Generated)
  } else if token == "failed" {
    Ok(Failed)
  } else if token == "pending" {
    Ok(Pending)
  } else {
    Err("unknown workspace state page status: " + token)
  }
}

///|
/// Whether the recorded page still needs a run before the workspace is
/// complete.
pub fn StatePageStatus::needs_regeneration(self : StatePageStatus) -> Bool {
  match self {
    Generated => false
    Failed | Pending => true
  }
}

///|
/// Whether one finished generate run produced a *complete* workspace.
///
/// `complete=true` in state.json promises that the recorded `commit` describes
/// every planned page (architecture section 7.1). A run may only claim it when
/// every included page was accepted, nothing was partial, the plan was not
/// shrunk by the budget (`plan_full`), and the publish transaction actually
/// reached its state-commit phase; otherwise per-page provenance is the only
/// fact. `planned_included == 0` is never "complete".
pub fn generation_is_complete(
  planned_included : Int32,
  accepted_pages : Int32,
  partial : Bool,
  plan_full : Bool,
  state_committed : Bool,
) -> Bool {
  state_committed &&
  !partial &&
  plan_full &&
  planned_included > 0 &&
  accepted_pages == planned_included
}

// ---------------------------------------------------------------------------
// Existing-state gate (architecture sections 7.1 / 7.2 / 9.3)
// ---------------------------------------------------------------------------

///|
/// What the caller observed about the persisted `.moonwiki/state.json`.
///
/// This is the observation half of the decision table: the api layer maps its
/// schema parser to one of these cases, and the pure policy below decides
/// whether the run may continue. The taxonomy is deliberately small and stable
/// so a corrupt or future-major state can never be silently rewritten.
#derive(Eq, Debug)
pub(all) enum StateHealth {
  /// No state file: a fresh workspace (the next publish creates it).
  Missing
  /// A complete schema-v1 state that may be used as the incremental baseline.
  Usable
  /// The file is not valid JSON.
  CorruptJson(String)
  /// The JSON is well-formed but violates the state schema.
  InvalidState(String)
  /// The JSON object has no `schema_version` field.
  MissingSchemaVersion
  /// The schema major is newer than this build understands.
  FutureSchemaVersion(Int32)
  /// The on-disk bytes do not match the digest the caller expected.
  HashMismatch(String)
}

///|
/// What a run may do with the observed state.
#derive(Eq, Debug)
pub(all) enum StateGate {
  /// Continue: a fresh workspace or a usable baseline.
  Proceed
  /// Stop and report the explicit rebuild path; never silently overwrite.
  RebuildRequired(String)
}

///|
/// Decide whether a run may proceed with the existing workspace state.
///
/// The decision is deterministic and total: a missing or usable state proceeds,
/// and every unusable state stops the run with an actionable reason. A corrupt
/// state is never "repaired" in place -- the caller reports the rebuild path and
/// leaves the file untouched for diagnosis.
pub fn plan_state_gate(health : StateHealth) -> StateGate {
  match health {
    Missing | Usable => Proceed
    CorruptJson(detail) =>
      RebuildRequired("the workspace state is not valid JSON: " + detail)
    InvalidState(detail) =>
      RebuildRequired(
        "the workspace state violates the state schema: " + detail,
      )
    MissingSchemaVersion =>
      RebuildRequired("the workspace state has no schema_version field")
    FutureSchemaVersion(version) =>
      RebuildRequired(
        "the workspace state uses schema version " +
        version.to_string() +
        ", which is newer than this build supports (1)",
      )
    HashMismatch(detail) =>
      RebuildRequired(
        "the workspace state does not match its committed content digest: " +
        detail,
      )
  }
}

///|
/// The explicit rebuild path for an unusable state file.
///
/// The user is told exactly what to remove so the next complete generate
/// recreates the state atomically as its final publish step. Nothing is deleted
/// or rewritten by the tool on its own: the corrupt file stays available for
/// diagnosis.
pub fn state_rebuild_guidance(reason : String) -> String {
  "workspace state cannot be used (" +
  reason +
  "); rebuild it explicitly: remove '" +
  state_file_relative +
  "' and run a complete generate so the publish transaction recreates it as its final step " +
  "(the existing file was left untouched for diagnosis)"
}
