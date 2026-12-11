// api/session: durable publish transaction + crash-recovery wiring (additive
// to api:session@v2, task-14).
//
// Two responsibilities live here, both at the assembly root:
//
//   * `recover_workspace` composes the durable *mechanism* owned by
//     `platform:local` (`@local.recover_root`) with the pure crash-recovery
//     *policy* owned by `app:runner` (`@runner.plan_recovery` /
//     `RecoveryEvidence` / `RecoveryAction`). It observes the publish journal
//     through the public `@local.Journal` API, describes the observation as
//     `@runner.RecoveryEvidence`, asks `@runner.plan_recovery` what the resumed
//     run should do, and then executes that recovery through
//     `@local.recover_root` (which acquires the workspace lock and refuses an
//     active writer). The session-level view reports the observed evidence, the
//     policy action, the executed outcome and the warnings to surface.
//
//   * `commit_generation_artifacts` publishes a group of artifacts through
//     `@local.WorkspaceTxn` (stage -> journal `prepared` -> `committed` ->
//     apply artifacts, terminal marker LAST -> `done` -> cleanup). A killed
//     process leaves either the previous version or the committed new version
//     behind, never a half-written artifact, and the next `recover_workspace`
//     (or the next publish) completes or rolls it back.
//
// Cross-package contracts (documented on purpose, the platform exposes no
// inspection API and `@runner` already pins the journal milestone tokens):
//
//   * the transaction directory is `<root>/.moonwiki/txn` with
//     `journal.log`, `staging/` and `backup/` -- the layout implemented by
//     `platform/local/publish_txn.mbt`;
//   * the journal `prepared` payload is `run_id<TAB>count` followed by one
//     `relative<TAB>digest<TAB>previous_or_dash` line per target, in apply
//     order (artifacts first, terminal marker last); digests are the FNV-1a
//     hex form produced by `@local.content_digest_bytes`;
//   * the milestone record kinds are the `@runner.journal_token_*` literals.
//
// The observation is only a *pre-recovery snapshot*: the workspace lock is
// taken by `recover_root` after the observation, so a concurrent writer that
// wins the race either makes `recover_root` fail with a lock error or changes
// the outcome; in the latter case the executed transaction outcome is
// authoritative and the view says so in `warnings`.
//
// `run_async_main` is the same synchronous bridge `platform:local` uses for its
// HTTP client: the async functions are the implementation, the synchronous ones
// are what the synchronous cli `main` calls.
//
// The publish transaction takes an explicit `state_relative` *terminal marker*
// from the caller -- the artifact that must become visible only after every
// other artifact.
//
//   * A complete generate publish passes `.moonwiki/state.json`
//     (architecture section 7.1): the schema-v1 state is the run's terminal
//     record, applied after every page, navigation, report and index artifact.
//     The state target is additionally guarded before staging: an existing
//     state file that cannot be identified (valid JSON object with a supported
//     schema major) is a configuration error, never silently overwritten.
//   * An index rebuild passes the index `manifest.json`: architecture section
//     7.2 makes the manifest the index commit marker, and index rebuild must
//     not advance the page-generation state (`state.json` is not written or
//     touched).

// ---------------------------------------------------------------------------
// Layout constants (mirrors platform/local/publish_txn.mbt)
// ---------------------------------------------------------------------------

///|
/// The transaction directory below the workspace root.
const TXN_DIR : String = ".moonwiki/txn"

///|
/// The append-only publish journal inside the transaction directory.
const TXN_JOURNAL_FILE : String = "journal.log"

///|
/// The private staging tree inside the transaction directory.
const TXN_STAGING_DIR : String = "staging"

///|
/// The recovery-backup tree inside the transaction directory.
const TXN_BACKUP_DIR : String = "backup"

// ---------------------------------------------------------------------------
// Public value types
// ---------------------------------------------------------------------------

///|
/// One artifact to publish: a workspace-relative portable path plus its exact
/// UTF-8 content.
///
/// The relative path follows the platform path rules (no `..`, no absolute
/// path, no drive letter, no Windows reserved name, ...). Content is normalized
/// to LF before staging; a NUL byte is rejected rather than written.
pub(all) struct PublishArtifact {
  /// Workspace-relative target path, forward-slash separated.
  relative : String
  /// Exact artifact content (UTF-8; CRLF/CR is normalized to LF on publish).
  content : String
}

///|
/// What the executed recovery pass did, in session terms.
///
/// This mirrors `platform:local`'s `RecoveryOutcome` without exposing the
/// platform enum in the api contract.
#derive(Eq, Debug)
pub(all) enum WorkspaceRecoveryOutcome {
  /// No transaction leftovers were present.
  Clean
  /// An uncommitted transaction was discarded; the previous version is intact.
  RolledBack
  /// A committed transaction was completed; the new version is consistent.
  Completed
  /// A committed transaction could not be completed; the previous version was
  /// restored.
  Restored
  /// No consistent version could be established; the scene was preserved and
  /// the caller must regenerate from scratch.
  FullRebuildRequired(String)
}

///|
/// Compute the stable machine-readable label of a recovery outcome.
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
/// Session-level view of one workspace recovery pass.
///
/// `evidence` is what the assembly root observed in the journal/workspace
/// *before* recovery; `action` is the pure `@runner.plan_recovery` decision
/// derived from it; `outcome` is what the durable transaction actually did.
/// They agree for every reachable state unless the workspace was modified by an
/// external actor between the observation and the recovery, which is reported
/// in `warnings`.
pub(all) struct WorkspaceRecovery {
  /// The journal milestone observed before recovery.
  milestone : @runner.JournalMilestone
  /// The verified recovery evidence observed before recovery.
  evidence : @runner.RecoveryEvidence
  /// The recovery policy action planned from `evidence`.
  action : @runner.RecoveryAction
  /// What the durable transaction actually did.
  outcome : WorkspaceRecoveryOutcome
  /// Run id recorded in the interrupted journal (empty when there was none).
  run_id : String
  /// Number of targets recorded by the interrupted transaction.
  target_count : Int32
  /// Human-readable diagnostics to surface to the user (never secrets).
  warnings : Array[String]
}

///|
/// Result of one transactional artifact publish.
pub(all) struct GenerationPublishReport {
  /// The run id this publish belongs to.
  run_id : String
  /// Number of published targets (artifacts + terminal marker).
  target_count : Int32
  /// The terminal marker artifact, always applied last.
  state_relative : String
  /// The publish is committed and consistent, but cleanup could not finish;
  /// the next publish/recovery removes the leftovers.
  cleanup_deferred : Bool
  /// Outcome of the recovery that `WorkspaceTxn::begin` performed before this
  /// publish started staging.
  recovered : WorkspaceRecoveryOutcome
}

///|
/// The diagnostics a completed publish should surface.
///
/// Empty for a normal publish; non-empty when a deferred cleanup must be
/// reported or when the publish first repaired an interrupted transaction.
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

// ---------------------------------------------------------------------------
// Error mapping
// ---------------------------------------------------------------------------

///|
/// Map a platform transaction diagnostic into the session error surface.
///
/// Publish/transaction failures are internal-runner conditions (cli exit code
/// 8 through the existing `UseCaseError::Runner` mapping); they are never
/// reported as a domain validation result.
fn publish_error(message : String) -> SessionError {
  UseCase(@usecases.from_runner(@runner.RunnerError::PublishError(message)))
}

///|
/// A corrupt/inconsistent journal was found while inspecting the workspace.
fn corrupt_journal(detail : String) -> SessionError {
  publish_error("corrupt publish journal: " + detail)
}

// ---------------------------------------------------------------------------
// Small path / parsing helpers
// ---------------------------------------------------------------------------

///|
/// Join a root with a relative forward-slash path.
fn join_under(base : String, relative : String) -> String {
  if base.has_suffix("/") || base.has_suffix("\\") {
    base + relative
  } else {
    base + "/" + relative
  }
}

///|
/// The transaction directory of one workspace.
fn txn_dir_of(root : String) -> String {
  join_under(root, TXN_DIR)
}

///|
/// Split `text` on `separator` into owned strings.
fn split_owned(text : String, separator : String) -> Array[String] {
  let out : Array[String] = []
  for part in text.split(separator) {
    out.push(part.to_owned())
  }
  out
}

///|
/// Parse a positive decimal `Int32` count; zero, overflow and garbage are
/// rejected (mirrors the platform journal decoder).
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
/// One target decoded from the journal's `prepared` record.
priv struct PreparedTarget {
  relative : String
  digest : String
  previous_digest : String?
}

///|
/// Decode and validate the `prepared` journal payload (the same layout the
/// platform transaction writes).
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

// ---------------------------------------------------------------------------
// Recovery evidence observation
// ---------------------------------------------------------------------------

///|
/// Zero evidence for the milestones whose counts do not drive the policy.
///
/// Before `committed` no target has been touched and the only meaningful
/// observation is the milestone itself; `plan_recovery` decides those branches
/// from the milestone alone, so the per-target counts are reported as 0 rather
/// than asserting something the transaction never claimed. The counts are only
/// defined for the `committed` milestone and are always verified there.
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
/// The digest of a file, or `None` when it does not exist / cannot be read.
///
/// An unreadable file can never match an expected digest, so it is treated as
/// "not applied"; the durable recovery pass itself reports the authoritative
/// IO diagnostic afterwards.
async fn digest_or_absent(path : String) -> String? {
  let exists = @fs.exists(path) catch { _ => false }
  if !exists {
    return None
  }
  let bytes = @fs.read_binary(path) catch { _ => return None }
  Some(@local.content_digest_bytes(bytes))
}

///|
/// Observe the `committed` milestone: verify every journal target against the
/// live targets, the staging tree and the recovery backups.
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
      // A target created by the interrupted transaction has no previous
      // version: restoring it means removing it, which is always possible.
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
      // Neither the committed content nor verifiable staged content: report it
      // as external interference unless the target already holds (or can be
      // restored to) the previous version.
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
/// Observe the pre-recovery state of one workspace as `@runner.RecoveryEvidence`.
///
/// Reads only the publish journal (public `@local.Journal` API) plus the
/// target/staging/backup contents the journal names; it never writes and never
/// takes the workspace lock (the executing recovery does that).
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
    // `begin`/`target` are known non-milestone records: the transaction never
    // reached a milestone, so the pending work is uncommitted.
    Ok(None) => @runner.Prepared
    Err(message) => return Err(corrupt_journal(message))
  }
  match milestone {
    @runner.Committed => observe_committed(root, entries)
    other => Ok(milestone_evidence(other))
  }
}

// ---------------------------------------------------------------------------
// Recovery entry point
// ---------------------------------------------------------------------------

///|
/// Whether the executed outcome is consistent with the planned policy action.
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
/// The stable label of a planned recovery action.
fn action_label(action : @runner.RecoveryAction) -> String {
  match action {
    @runner.DiscardUncommitted => "discard_uncommitted"
    @runner.CompleteCommit => "complete_commit"
    @runner.RestorePrevious => "restore_previous"
    @runner.FullRebuild(_) => "full_rebuild"
  }
}

///|
/// Build the user-facing diagnostics for one recovery pass.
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
/// Map a platform recovery report into the session recovery view.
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
/// Recover one workspace: observe the journal, plan with the shared recovery
/// policy, then execute through the durable transaction under the workspace
/// lock.
///
/// The workspace lock is acquired by `@local.recover_root`; an active writer
/// makes the call fail instead of interleaving writes. A corrupt journal is an
/// explicit `SessionError` and the scene is preserved (nothing is deleted).
///
/// This is the asynchronous implementation; the synchronous [`recover_workspace`]
/// is what the synchronous cli entry point calls.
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
/// Recover one workspace from a synchronous context (the production cli path).
///
/// Blocks on [`recover_workspace_async`] through the same one-shot event-loop
/// bridge `platform:local` uses for its synchronous HTTP client. Must not be
/// called from inside an async context.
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

// ---------------------------------------------------------------------------
// Transactional artifact publish
// ---------------------------------------------------------------------------

///|
/// Validate and normalize one publish request before the transaction touches the
/// disk: portable relative paths, no duplicates, LF-only UTF-8 content and a
/// terminal marker that is one of the artifacts.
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
/// Publish a group of generation artifacts through the durable transaction.
///
/// Every artifact is staged into the private transaction tree first; the
/// journal then records `prepared` (target list + digests + previous digests)
/// and `committed` (the durability point) before any target is renamed, and the
/// `state_relative` terminal marker is always applied *after* every other
/// artifact. On failure the previous version stays complete (or the scene is
/// preserved with `FullRebuildRequired`) and this returns a `SessionError`
/// instead of leaving half-written files.
///
/// `WorkspaceTxn::begin` first recovers any interrupted earlier transaction and
/// acquires the workspace lock; the recovery outcome is exposed in the report.
///
/// This is the asynchronous implementation; the synchronous
/// [`commit_generation_artifacts`] is what the synchronous cli entry point calls.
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
  // A generate publish carries the schema-v1 state as its terminal marker: the
  // existing state file must be identifiable *before* the transaction stages
  // anything, otherwise a corrupt or future-major state would be silently
  // overwritten. An index publish keeps its manifest marker and never touches
  // the page-generation state.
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
    @local.FullRebuildRequired(reason) =>
      WorkspaceRecoveryOutcome::FullRebuildRequired(reason)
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
  // `commit` releases the lock on every one of its own error paths; it must not
  // be followed by `abort`, which would delete the diagnostic scene the
  // transaction preserves for `FullRebuildRequired`.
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
/// Publish a group of generation artifacts from a synchronous context (the
/// production cli path).
///
/// Blocks on [`commit_generation_artifacts_async`] through the same one-shot
/// event-loop bridge as [`recover_workspace`]. Must not be called from inside an
/// async context.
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
