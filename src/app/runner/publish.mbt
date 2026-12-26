///|
#derive(Eq, Debug)
pub(all) enum PublishPhase {
  Idle
  ArtifactsWritten
  ManifestCommitted
  StateCommitted
  PartialPublished(String)
}

///|
pub fn PublishPhase::label(self : PublishPhase) -> String {
  match self {
    Idle => "Idle"
    ArtifactsWritten => "ArtifactsWritten"
    ManifestCommitted => "ManifestCommitted"
    StateCommitted => "StateCommitted"
    PartialPublished(_) => "PartialPublished"
  }
}

///|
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
pub fn PublishTransaction::phase(self : PublishTransaction) -> PublishPhase {
  self.phase[0]
}

///|
pub fn PublishTransaction::run_id(self : PublishTransaction) -> String {
  self.run_id
}

///|
pub fn PublishTransaction::log(self : PublishTransaction) -> ArrayView[String] {
  self.log.clamped_view()
}

///|
fn set_phase(self : PublishTransaction, p : PublishPhase) -> Unit {
  self.phase[0] = p
  ()
}

///|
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

///|
pub let state_file_relative : String = ".moonwiki/state.json"

///|
#derive(Eq, Debug)
pub(all) enum StatePageStatus {
  Generated
  Failed
  Pending
}

///|
pub fn StatePageStatus::token(self : StatePageStatus) -> String {
  match self {
    Generated => "generated"
    Failed => "failed"
    Pending => "pending"
  }
}

///|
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
pub fn StatePageStatus::needs_regeneration(self : StatePageStatus) -> Bool {
  match self {
    Generated => false
    Failed | Pending => true
  }
}

///|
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

///|
#derive(Eq, Debug)
pub(all) enum StateHealth {
  Missing
  Usable
  CorruptJson(String)
  InvalidState(String)
  MissingSchemaVersion
  FutureSchemaVersion(Int32)
  HashMismatch(String)
}

///|
#derive(Eq, Debug)
pub(all) enum StateGate {
  Proceed
  RebuildRequired(String)
}

///|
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
pub fn state_rebuild_guidance(reason : String) -> String {
  "workspace state cannot be used (" +
  reason +
  "); rebuild it explicitly: remove '" +
  state_file_relative +
  "' and run a complete generate so the publish transaction recreates it as its final step " +
  "(the existing file was left untouched for diagnosis)"
}
