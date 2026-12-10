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
    _ =>
      return Err(
        PublishError(
          "cannot add artifact in phase " + cur.label(),
        ),
      )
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
pub fn PublishTransaction::emit_artifacts(self : PublishTransaction) -> Result[Unit, RunnerError] {
  match self.phase[0] {
    Idle => ()
    other =>
      return Err(
        PublishError(
          "emit_artifacts requires Idle phase, got " + other.label(),
        ),
      )
  }
  if self.artifacts.length() == 0 {
    return Err(PublishError("emit_artifacts requires at least one artifact"))
  }
  set_phase(self, ArtifactsWritten)
  self.log.push("artifacts_written count=" + self.artifacts.length().to_string())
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
pub fn PublishTransaction::commit_state(self : PublishTransaction) -> Result[Unit, RunnerError] {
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
    None =>
      return Err(PublishError("report blob missing before state commit"))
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
      return Err(
        PublishError(
          "partial_publish invalid after " + cur.label(),
        ),
      )
    _ => ()
  }
  set_phase(self, PartialPublished(reason))
  self.log.push("partial_publish reason=" + reason)
  Ok(())
}
