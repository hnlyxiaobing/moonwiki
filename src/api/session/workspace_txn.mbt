///|
const TXN_DIR : String = ".moonwiki/txn"

///|
const TXN_JOURNAL_FILE : String = "journal.log"

///|
const TXN_STAGING_DIR : String = "staging"

///|
const TXN_BACKUP_DIR : String = "backup"

///|
pub(all) struct PublishArtifact {
  relative : String
  content : String
}

///|
#derive(Eq, Debug)
pub(all) enum WorkspaceRecoveryOutcome {
  Clean
  RolledBack
  Completed
  Restored
  FullRebuildRequired(String)
}

///|
pub fn WorkspaceRecovery::full_rebuild_reason(
  self : WorkspaceRecovery,
) -> String? {
  match self.outcome {
    FullRebuildRequired(reason) => Some(reason)
    _ => None
  }
}

///|
pub fn WorkspaceRecoveryOutcome::label(
  self : WorkspaceRecoveryOutcome,
) -> String {
  match self {
    Clean => "clean"
    RolledBack => "rolled_back"
    Completed => "completed"
    Restored => "restored"
    FullRebuildRequired(_) => "full_rebuild_required"
  }
}

///|
pub(all) struct WorkspaceRecovery {
  milestone : @runner.JournalMilestone
  evidence : @runner.RecoveryEvidence
  action : @runner.RecoveryAction
  outcome : WorkspaceRecoveryOutcome
  run_id : String
  target_count : Int32
  warnings : Array[String]
}

///|
pub(all) struct GenerationPublishReport {
  run_id : String
  target_count : Int32
  state_relative : String
  cleanup_deferred : Bool
  recovered : WorkspaceRecoveryOutcome
}

///|
pub fn GenerationPublishReport::warnings(
  self : GenerationPublishReport,
) -> Array[String] {
  let out : Array[String] = []
  match self.recovered {
    Clean => ()
    other =>
      out.push(
        "the publish transaction recovered an interrupted publish first: " +
        other.label(),
      )
  }
  if self.cleanup_deferred {
    out.push(
      "publish committed but cleanup was deferred; the next run removes the leftovers",
    )
  }
  out
}

///|
fn publish_error(message : String) -> SessionError {
  UseCase(@usecases.from_runner(@runner.RunnerError::PublishError(message)))
}

///|
fn corrupt_journal(detail : String) -> SessionError {
  publish_error("corrupt publish journal: " + detail)
}

///|
fn join_under(base : String, relative : String) -> String {
  if base.has_suffix("/") || base.has_suffix("\\") {
    base + relative
  } else {
    base + "/" + relative
  }
}

///|
fn txn_dir_of(root : String) -> String {
  join_under(root, TXN_DIR)
}

///|
fn split_owned(text : String, separator : String) -> Array[String] {
  let out : Array[String] = []
  for part in text.split(separator) {
    out.push(part.to_owned())
  }
  out
}

///|
fn parse_positive_count(text : String) -> Int32? {
  if text.length() == 0 || text.length() > 9 {
    return None
  }
  let mut value : Int32 = 0
  for c in text {
    let digit = c.to_int() - '0'.to_int()
    if digit < 0 || digit > 9 {
      return None
    }
    if value > 214748364 {
      return None
    }
    value = value * 10 + digit.to_int()
  }
  if value <= 0 {
    None
  } else {
    Some(value)
  }
}

///|
priv struct PreparedTarget {
  relative : String
  digest : String
  previous_digest : String?
}

///|
fn decode_prepared(
  payload : String,
) -> Result[Array[PreparedTarget], SessionError] {
  let lines = split_owned(payload, "\n")
  if lines.length() == 0 {
    return Err(corrupt_journal("empty prepared payload"))
  }
  let header = split_owned(lines[0], "\t")
  if header.length() != 2 {
    return Err(corrupt_journal("malformed prepared header"))
  }
  let expected = match parse_positive_count(header[1]) {
    Some(count) => count
    None => return Err(corrupt_journal("invalid prepared target count"))
  }
  let targets : Array[PreparedTarget] = []
  let mut index = 1
  while index < lines.length() {
    let fields = split_owned(lines[index], "\t")
    if fields.length() != 3 {
      return Err(corrupt_journal("malformed prepared target record"))
    }
    let previous = if fields[2] == "-" { None } else { Some(fields[2]) }
    targets.push(PreparedTarget::{
      relative: fields[0],
      digest: fields[1],
      previous_digest: previous,
    })
    index = index + 1
  }
  if targets.length() != expected {
    return Err(corrupt_journal("prepared target count mismatch"))
  }
  Ok(targets)
}

///|
fn milestone_evidence(
  milestone : @runner.JournalMilestone,
) -> @runner.RecoveryEvidence {
  @runner.RecoveryEvidence::{
    milestone,
    expected_targets: 0,
    applied_targets: 0,
    completable_targets: 0,
    restorable_applied_targets: 0,
    unknown_targets: 0,
  }
}

///|
async fn digest_or_absent(path : String) -> String? {
  let exists = @fs.exists(path) catch { _ => false }
  if !exists {
    return None
  }
  let bytes = @fs.read_binary(path) catch { _ => return None }
  Some(@local.content_digest_bytes(bytes))
}

///|
async fn observe_committed(
  root : String,
  entries : Array[@local.JournalRecord],
) -> Result[@runner.RecoveryEvidence, SessionError] {
  let txn_dir = txn_dir_of(root)
  let staging_dir = join_under(txn_dir, TXN_STAGING_DIR)
  let backup_dir = join_under(txn_dir, TXN_BACKUP_DIR)
  let mut prepared_payload : String? = None
  for entry in entries {
    if entry.kind == @runner.journal_token_prepared {
      prepared_payload = Some(entry.payload)
    }
  }
  let payload = match prepared_payload {
    Some(value) => value
    None =>
      return Err(corrupt_journal("committed record without a prepared record"))
  }
  let targets = match decode_prepared(payload) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let mut applied : Int32 = 0
  let mut completable : Int32 = 0
  let mut restorable : Int32 = 0
  let mut unknown : Int32 = 0
  for target in targets {
    let current = digest_or_absent(join_under(root, target.relative))
    if current == Some(target.digest) {
      applied = applied + 1
      let can_restore = match target.previous_digest {
        Some(previous) =>
          match digest_or_absent(join_under(backup_dir, target.relative)) {
            Some(digest) => digest == previous
            None => false
          }
        None => true
      }
      if can_restore {
        restorable = restorable + 1
      }
    } else if digest_or_absent(join_under(staging_dir, target.relative)) ==
      Some(target.digest) {
      completable = completable + 1
    } else {
      let matches_previous = match target.previous_digest {
        Some(previous) =>
          match current {
            Some(digest) => digest == previous
            None => true
          }
        None => current == None
      }
      if !matches_previous {
        unknown = unknown + 1
      }
    }
  }
  Ok(@runner.RecoveryEvidence::{
    milestone: @runner.Committed,
    expected_targets: targets.length(),
    applied_targets: applied,
    completable_targets: completable,
    restorable_applied_targets: restorable,
    unknown_targets: unknown,
  })
}

///|
async fn observe_recovery_evidence(
  root : String,
) -> Result[@runner.RecoveryEvidence, SessionError] {
  let journal_path = join_under(txn_dir_of(root), TXN_JOURNAL_FILE)
  let journal_exists = @fs.exists(journal_path) catch {
    err =>
      return Err(
        publish_error("cannot inspect the publish journal: " + err.to_string()),
      )
  }
  if !journal_exists {
    return Ok(milestone_evidence(@runner.NoJournal))
  }
  let journal = match @local.Journal::open(journal_path) {
    Ok(value) => value
    Err(e) => return Err(corrupt_journal(e.message()))
  }
  let entries = journal.entries()
  if entries.length() == 0 {
    return Ok(milestone_evidence(@runner.NoJournal))
  }
  let last = entries[entries.length() - 1]
  let milestone = match @runner.milestone_of_record_kind(last.kind) {
    Ok(Some(value)) => value
    Ok(None) => @runner.Prepared
    Err(message) => return Err(corrupt_journal(message))
  }
  match milestone {
    @runner.Committed => observe_committed(root, entries)
    other => Ok(milestone_evidence(other))
  }
}

///|
fn action_matches_outcome(
  action : @runner.RecoveryAction,
  outcome : WorkspaceRecoveryOutcome,
) -> Bool {
  match action {
    @runner.DiscardUncommitted =>
      match outcome {
        Clean => true
        RolledBack => true
        _ => false
      }
    @runner.CompleteCommit =>
      match outcome {
        Completed => true
        _ => false
      }
    @runner.RestorePrevious =>
      match outcome {
        Restored => true
        _ => false
      }
    @runner.FullRebuild(_) =>
      match outcome {
        FullRebuildRequired(_) => true
        _ => false
      }
  }
}

///|
fn action_label(action : @runner.RecoveryAction) -> String {
  match action {
    @runner.DiscardUncommitted => "discard_uncommitted"
    @runner.CompleteCommit => "complete_commit"
    @runner.RestorePrevious => "restore_previous"
    @runner.FullRebuild(_) => "full_rebuild"
  }
}

///|
fn recovery_warnings(
  action : @runner.RecoveryAction,
  outcome : WorkspaceRecoveryOutcome,
  run_id : String,
  milestone : @runner.JournalMilestone,
) -> Array[String] {
  let out : Array[String] = []
  if !action_matches_outcome(action, outcome) {
    out.push(
      "publish recovery plan (" +
      action_label(action) +
      ") differs from the transaction outcome (" +
      outcome.label() +
      "); the transaction outcome is authoritative",
    )
  }
  let run_suffix = if run_id.length() > 0 {
    " (run " + run_id + ")"
  } else {
    ""
  }
  match outcome {
    Clean => ()
    RolledBack =>
      out.push(
        "recovered an interrupted publish: discarded an uncommitted transaction" +
        run_suffix,
      )
    Completed =>
      match milestone {
        @runner.Done =>
          out.push(
            "recovered an interrupted publish: removed the leftovers of an already committed publish" +
            run_suffix,
          )
        _ =>
          out.push(
            "recovered an interrupted publish: completed the committed transaction" +
            run_suffix,
          )
      }
    Restored =>
      out.push(
        "recovered an interrupted publish: restored the previous version after an interrupted commit" +
        run_suffix,
      )
    FullRebuildRequired(reason) =>
      out.push(@runner.full_rebuild_state_advice(reason))
  }
  out
}

///|
fn recovery_view(
  evidence : @runner.RecoveryEvidence,
  action : @runner.RecoveryAction,
  report : @local.RecoveryReport,
) -> WorkspaceRecovery {
  let outcome = match report.outcome {
    @local.Clean => WorkspaceRecoveryOutcome::Clean
    @local.RolledBack => WorkspaceRecoveryOutcome::RolledBack
    @local.Completed => WorkspaceRecoveryOutcome::Completed
    @local.Restored => WorkspaceRecoveryOutcome::Restored
    @local.FullRebuildRequired(reason) =>
      WorkspaceRecoveryOutcome::FullRebuildRequired(reason)
  }
  WorkspaceRecovery::{
    milestone: evidence.milestone,
    evidence,
    action,
    outcome,
    run_id: report.run_id,
    target_count: report.target_count,
    warnings: recovery_warnings(
      action,
      outcome,
      report.run_id,
      evidence.milestone,
    ),
  }
}

///|
pub async fn recover_workspace_async(
  root : String,
) -> Result[WorkspaceRecovery, SessionError] {
  let evidence = match observe_recovery_evidence(root) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let action = @runner.plan_recovery(evidence)
  let report = match @local.recover_root(root) {
    Ok(value) => value
    Err(e) => return Err(publish_error(e.message()))
  }
  Ok(recovery_view(evidence, action, report))
}

///|
pub fn recover_workspace(
  root : String,
) -> Result[WorkspaceRecovery, SessionError] {
  let slot : Ref[Result[WorkspaceRecovery, SessionError]?] = Ref(None)
  @async.run_async_main(async fn() {
    slot.val = Some(recover_workspace_async(root))
  })
  match slot.val {
    Some(result) => result
    None =>
      Err(
        publish_error(
          "workspace recovery returned without a result (event loop aborted)",
        ),
      )
  }
}

///|
fn prepare_publish(
  run_id : String,
  artifacts : Array[PublishArtifact],
  state_relative : String,
) -> Result[Array[PublishArtifact], SessionError] {
  if run_id.length() == 0 {
    return Err(InvalidInput("publish run id must not be empty"))
  }
  if artifacts.length() == 0 {
    return Err(InvalidInput("publish requires at least one artifact"))
  }
  let normalized : Array[PublishArtifact] = []
  for artifact in artifacts {
    let relative = match @local.normalize(artifact.relative) {
      Ok(value) => value
      Err(e) =>
        return Err(
          InvalidInput(
            "invalid publish target " + artifact.relative + ": " + e.message(),
          ),
        )
    }
    for existing in normalized {
      if existing.relative == relative {
        return Err(InvalidInput("publish target staged twice: " + relative))
      }
    }
    if artifact.content.contains_code_unit(0) {
      return Err(
        InvalidInput(
          "invalid publish content for " + relative + ": contains a NUL byte",
        ),
      )
    }
    normalized.push(PublishArtifact::{
      relative,
      content: @local.normalize_newlines(artifact.content),
    })
  }
  let marker = match @local.normalize(state_relative) {
    Ok(value) => value
    Err(e) =>
      return Err(
        InvalidInput(
          "invalid publish state target " + state_relative + ": " + e.message(),
        ),
      )
  }
  let mut found = false
  for artifact in normalized {
    if artifact.relative == marker {
      found = true
    }
  }
  if !found {
    return Err(
      InvalidInput(
        "publish state target was not among the artifacts: " + marker,
      ),
    )
  }
  Ok(normalized)
}

///|
pub async fn commit_generation_artifacts_async(
  root : String,
  run_id : String,
  artifacts : Array[PublishArtifact],
  state_relative : String,
) -> Result[GenerationPublishReport, SessionError] {
  if root.length() == 0 {
    return Err(InvalidInput("workspace root must not be empty"))
  }
  let prepared = match prepare_publish(run_id, artifacts, state_relative) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let marker = match @local.normalize(state_relative) {
    Ok(value) => value
    Err(_) =>
      return Err(
        InvalidInput("invalid publish state target: " + state_relative),
      )
  }
  if marker == @local.workspace_state_relative {
    match state_target_gate(root) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  let txn = match @local.WorkspaceTxn::begin(root, run_id) {
    Ok(value) => value
    Err(e) => return Err(publish_error(e.message()))
  }
  let recovered = match txn.recovery().outcome {
    @local.Clean => WorkspaceRecoveryOutcome::Clean
    @local.RolledBack => WorkspaceRecoveryOutcome::RolledBack
    @local.Completed => WorkspaceRecoveryOutcome::Completed
    @local.Restored => WorkspaceRecoveryOutcome::Restored
    @local.FullRebuildRequired(reason) => {
      txn.abort()
      return Err(publish_error("full rebuild required: " + reason))
    }
  }
  for artifact in prepared {
    match txn.stage(artifact.relative, artifact.content) {
      Ok(_) => ()
      Err(e) => {
        txn.abort()
        return Err(publish_error(e.message()))
      }
    }
  }
  match txn.commit(marker) {
    Ok(report) =>
      Ok(GenerationPublishReport::{
        run_id: report.run_id,
        target_count: report.target_count,
        state_relative: report.state_relative,
        cleanup_deferred: report.outcome is @local.CleanupDeferred,
        recovered,
      })
    Err(e) => Err(publish_error(e.message()))
  }
}

///|
pub fn commit_generation_artifacts(
  root : String,
  run_id : String,
  artifacts : Array[PublishArtifact],
  state_relative : String,
) -> Result[GenerationPublishReport, SessionError] {
  let slot : Ref[Result[GenerationPublishReport, SessionError]?] = Ref(None)
  @async.run_async_main(async fn() {
    slot.val = Some(
      commit_generation_artifacts_async(root, run_id, artifacts, state_relative),
    )
  })
  match slot.val {
    Some(result) => result
    None =>
      Err(
        publish_error(
          "publish transaction returned without a result (event loop aborted)",
        ),
      )
  }
}
