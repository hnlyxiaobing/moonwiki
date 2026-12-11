// platform/local: durable three-phase publish transaction with crash recovery.
//
// Architecture section 7.2 protocol:
//
//   1. stage every artifact into a sibling staging tree (never the target);
//   2. back up the previous content of every existing target;
//   3. append `prepared` (target list + digests + previous digests) to the
//      journal, then `committed` (the durability point);
//   4. rename staged files onto their targets, artifacts first and the
//      `state.json` target LAST, verifying every digest;
//   5. append `done`, then remove staging/backup/journal.
//
// The journal is the recovery authority. `recover_root` (and every `begin`)
// inspects it before any new write:
//
//   * no journal / last record is `prepared` (or earlier) -> the transaction
//     never reached `committed`, so it is rolled back: staging and backups are
//     discarded and the previous version stays complete and untouched;
//   * last record is `committed` -> the work is rolled forward: every target is
//     either already at its expected digest or is applied from staging, with the
//     state target applied last. If a target cannot be completed, the previous
//     content is restored from the backups;
//   * last record is `done` -> only cleanup was interrupted; leftovers are
//     removed;
//   * a target whose content is neither the expected new digest nor its
//     previous digest (external interference, missing backup) -> the workspace
//     reports `FullRebuildRequired` and the scene is preserved for diagnosis.
//
// Explicit limits (architecture section 7.2):
//   * this is not a multi-file atomic replace; readers outside the workspace
//     lock may briefly see a mix of old and new files;
//   * the guarantee is "no half file, recoverable, eventually self-consistent";
//   * file writes use `sync = Full`, but the async fs API exposes no directory
//     fsync, so rename-metadata durability against power loss is `unverified`
//     (process-kill safety, modelled by the injected crash points, is tested);
//   * targets, staging, backups and the journal live on the same filesystem and
//     pre-existing symlinks/reparse points on the target path are rejected, not
//     followed;
//   * a cross-device move is never attempted (staging is a sibling of targets).

// ---------------------------------------------------------------------------
// Errors
// ---------------------------------------------------------------------------

///|
/// Errors returned by the durable publish transaction.
///
/// Every expected failure is a `Result`; the transaction never panics and never
/// leaves a partially written target: it either rolls back to the previous
/// version or reports [`TxnError::FullRebuildRequired`] with the scene
/// preserved.
#derive(Eq, Debug)
pub enum TxnError {
  /// An OS-level failure; carries the platform error text.
  Io(String)
  /// The workspace is locked by another writer (or the lock file is unusable).
  Locked(String)
  /// The run id is empty, too long or contains control characters.
  InvalidRunId(String)
  /// A staged relative target was rejected by the portable path normalizer.
  InvalidTarget(String)
  /// The same relative target was staged twice.
  DuplicateTarget(String)
  /// The staged content violates the artifact contract (for example CRLF).
  InvalidContent(String)
  /// The commit did not name a staged file as its state target.
  MissingStateTarget(String)
  /// The target path crosses a symlink/reparse point, or is a directory.
  UnsafeTarget(String)
  /// The on-disk journal is corrupt or internally inconsistent.
  CorruptJournal(String)
  /// A target digest does not match the journal; the transaction was rolled back.
  HashMismatch(String)
  /// Recovery cannot determine a consistent version; the scene is preserved.
  FullRebuildRequired(String)
  /// The transaction was already finished (committed, rolled back or crashed).
  Closed(String)
  /// A deterministic test fault was injected (never produced in production).
  InjectedFault(String)
  /// A deterministic test crash was injected at a named phase (never in production).
  SimulatedCrash(String)
}

///|
/// Render a stable, human-readable diagnostic for the error.
pub fn TxnError::message(self : TxnError) -> String {
  match self {
    Io(detail) => "publish transaction IO error: " + detail
    Locked(detail) => "publish transaction lock error: " + detail
    InvalidRunId(reason) => "invalid publish run id: " + reason
    InvalidTarget(reason) => "unsafe publish target: " + reason
    DuplicateTarget(relative) => "target staged twice: " + relative
    InvalidContent(reason) => "invalid staged content: " + reason
    MissingStateTarget(relative) => "state target was not staged: " + relative
    UnsafeTarget(path) =>
      "target crosses a symlink/reparse point or is a directory: " + path
    CorruptJournal(reason) => "corrupt publish journal: " + reason
    HashMismatch(path) => "target digest mismatch for: " + path
    FullRebuildRequired(reason) => "full rebuild required: " + reason
    Closed(reason) => "publish transaction is closed: " + reason
    InjectedFault(point) => "injected publish transaction fault: " + point
    SimulatedCrash(point) => "injected publish transaction crash: " + point
  }
}

// ---------------------------------------------------------------------------
// Deterministic failure/crash injection (offline tests only)
// ---------------------------------------------------------------------------

///|
/// Deterministic failure/crash injection points for the offline recovery tests.
///
/// Production callers must use [`TxnFault::NoFault`]. Variants prefixed with
/// `Fail` return an error after performing the documented rollback. Variants
/// prefixed with `Crash` model an abrupt process death: the workspace lock is
/// released (as the OS does on process exit) with no cleanup, leaving the
/// journal/staging/backup exactly as a killed process would, so the recovery
/// path is exercised deterministically without killing a real process.
#derive(Eq, Debug)
pub(all) enum TxnFault {
  /// No injected failure (production).
  NoFault
  /// The first staging write fails (models a full disk).
  FailStageWrite
  /// A recovery-backup write fails.
  FailBackupWrite
  /// Writing the `prepared` journal record fails.
  FailJournalPrepared
  /// Writing the `committed` journal record fails.
  FailJournalCommitted
  /// Applying the target at this 0-based position (artifacts first, state last) fails.
  FailApplyRename(Int32)
  /// Applying the state target fails.
  FailStateRename
  /// Process dies while staging the first artifact.
  CrashDuringStaging
  /// Process dies right after the target at this 0-based stage position was staged.
  CrashAfterStage(Int32)
  /// Process dies right after the `prepared` journal record.
  CrashAfterPrepared
  /// Process dies right after the `committed` journal record.
  CrashAfterCommitted
  /// Process dies after the target at this 0-based position was applied.
  CrashAfterApply(Int32)
  /// Process dies after all artifacts were applied but before the state rename.
  CrashBeforeStateRename
  /// Process dies after all renames and verification but before the `done` record.
  CrashBeforeDone
  /// Process dies after the `done` record but before staging/backup cleanup.
  CrashDuringCleanup
}

///|
/// Every injectable fault point, in documentation order.
///
/// Offline recovery tests iterate this list (and the `NoFault` identity) so a
/// newly added injection point cannot silently be forgotten, and the enum stays
/// constructible inside the package even though production only passes
/// `NoFault`.
pub fn TxnFault::all() -> Array[TxnFault] {
  [
    NoFault,
    FailStageWrite,
    FailBackupWrite,
    FailJournalPrepared,
    FailJournalCommitted,
    FailApplyRename(0),
    FailApplyRename(1),
    FailStateRename,
    CrashDuringStaging,
    CrashAfterStage(0),
    CrashAfterStage(1),
    CrashAfterPrepared,
    CrashAfterCommitted,
    CrashAfterApply(0),
    CrashAfterApply(1),
    CrashBeforeStateRename,
    CrashBeforeDone,
    CrashDuringCleanup,
  ]
}

// ---------------------------------------------------------------------------
// Reports
// ---------------------------------------------------------------------------

///|
/// How a successful commit finished.
#derive(Eq, Debug)
pub(all) enum CommitOutcome {
  /// The journal reached `done` and staging/backups were removed.
  Completed
  /// The publish is committed and consistent, but cleanup could not finish;
  /// the next `begin`/`recover_root` removes the leftovers.
  CleanupDeferred
}

///|
/// Result of one successful publish.
pub(all) struct CommitReport {
  /// Whether cleanup finished immediately.
  outcome : CommitOutcome
  /// The run this publish belongs to.
  run_id : String
  /// Number of published targets (artifacts + manifest/report + state).
  target_count : Int32
  /// The state target, always applied last.
  state_relative : String
}

///|
/// Outcome of a recovery pass.
#derive(Eq, Debug)
pub(all) enum RecoveryOutcome {
  /// No transaction leftovers were present.
  Clean
  /// An uncommitted transaction was discarded; the previous version is intact.
  RolledBack
  /// A committed transaction was completed; the new version is consistent.
  Completed
  /// A committed transaction could not be completed; the previous version was restored.
  Restored
  /// No consistent version can be established; the scene was preserved and the
  /// caller must regenerate from scratch.
  FullRebuildRequired(String)
}

///|
/// Recovery report returned by [`recover_root`] and [`WorkspaceTxn::begin`].
pub(all) struct RecoveryReport {
  /// What the recovery pass did.
  outcome : RecoveryOutcome
  /// The run id found in the journal (empty when there was none).
  run_id : String
  /// Number of targets recorded by the interrupted transaction.
  target_count : Int32
}

// ---------------------------------------------------------------------------
// Journal record encoding
// ---------------------------------------------------------------------------

///|
/// One target recorded in the `prepared` journal record.
struct TxnTarget {
  relative : String
  digest : String
  previous_digest : String?
}

///|
/// Serialize the `prepared` payload: `run_id<TAB>count`, then one
/// `relative<TAB>digest<TAB>previous_or_dash` line per target, in apply order
/// (artifacts first, state last). The journal escapes line breaks so the whole
/// record stays one physical line.
fn encode_prepared(
  run_id : String,
  targets : Array[TxnTarget],
  previous : Array[String?],
) -> String {
  let mut out = run_id + "\t" + targets.length().to_string()
  let mut index = 0
  while index < targets.length() {
    let target = targets[index]
    let previous_digest = match previous[index] {
      Some(digest) => digest
      None => "-"
    }
    out = out + "\n" + target.relative + "\t" + target.digest + "\t" + previous_digest
    index = index + 1
  }
  out
}

///|
/// Parse and validate a `prepared` payload.
fn decode_prepared(
  payload : String,
) -> Result[(String, Array[TxnTarget]), TxnError] {
  let lines = split_by(payload, "\n")
  if lines.length() == 0 {
    return Err(CorruptJournal("empty prepared payload"))
  }
  let header = split_by(lines[0], "\t")
  if header.length() != 2 {
    return Err(CorruptJournal("malformed prepared header"))
  }
  let run_id = header[0]
  if !is_valid_run_id(run_id) {
    return Err(CorruptJournal("prepared record has an invalid run id"))
  }
  let expected_count = match parse_positive_int(header[1]) {
    Some(count) => count
    None => return Err(CorruptJournal("prepared record has an invalid count"))
  }
  let targets : Array[TxnTarget] = []
  let mut index = 1
  while index < lines.length() {
    let fields = split_by(lines[index], "\t")
    if fields.length() != 3 {
      return Err(CorruptJournal("malformed target record"))
    }
    let normalized = match normalize(fields[0]) {
      Ok(normalized) => normalized
      Err(_) => return Err(CorruptJournal("target record has an unsafe path"))
    }
    if normalized != fields[0] {
      return Err(CorruptJournal("target record path is not normalized"))
    }
    if !is_digest(fields[1]) {
      return Err(CorruptJournal("target record has an invalid digest"))
    }
    let previous = if fields[2] == "-" {
      None
    } else if is_digest(fields[2]) && fields[2] != fields[1] {
      Some(fields[2])
    } else {
      return Err(CorruptJournal("target record has an invalid previous digest"))
    }
    targets.push(
      TxnTarget::{
        relative: fields[0],
        digest: fields[1],
        previous_digest: previous,
      },
    )
    index = index + 1
  }
  if targets.length() != expected_count {
    return Err(CorruptJournal("prepared target count mismatch"))
  }
  Ok((run_id, targets))
}

// ---------------------------------------------------------------------------
// The transaction
// ---------------------------------------------------------------------------

///|
/// A durable single-writer publish transaction.
///
/// Acquires the workspace write lock in [`WorkspaceTxn::begin`] and releases it
/// in [`WorkspaceTxn::commit`], [`WorkspaceTxn::abort`] or at a simulated crash.
/// Exactly one transaction may be live per workspace; a second writer fails fast
/// with [`TxnError::Locked`] instead of interleaving writes.
pub struct WorkspaceTxn {
  priv root : String
  priv run_id : String
  priv staging_dir : String
  priv backup_dir : String
  priv journal_path : String
  priv lock : WorkspaceLock
  priv targets : Array[TxnTarget]
  priv fault : TxnFault
  priv mut active : Bool
  priv recovery_report : RecoveryReport
}

///|
/// Open a publish transaction for one workspace.
///
/// The workspace root is created when missing. The workspace lock is acquired
/// first (a second concurrent writer gets [`TxnError::Locked`]); then any
/// leftovers of an interrupted earlier transaction are recovered *before* this
/// transaction may stage anything. The reported recovery outcome is available
/// through [`WorkspaceTxn::recovery`].
///
/// `fault` exists only for deterministic offline tests; production callers pass
/// [`TxnFault::NoFault`].
pub async fn WorkspaceTxn::begin(
  root : String,
  run_id : String,
  fault~ : TxnFault = NoFault,
) -> Result[WorkspaceTxn, TxnError] {
  let root_clean = match clean_root(root) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  if !is_valid_run_id(run_id) {
    return Err(
      InvalidRunId("run id must be 1..=128 printable non-tab characters"),
    )
  }
  let txn_dir = join_path(root_clean, ".moonwiki/txn")
  match make_dir(root_clean) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match make_dir(txn_dir) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let lock = match WorkspaceLock::acquire(join_path(txn_dir, "workspace.lock")) {
    Ok(lock) => lock
    Err(Busy(path)) => return Err(Locked("workspace is already locked: " + path))
    Err(Io(detail)) => return Err(Locked(detail))
  }
  let recovery_report = match recover_locked(root_clean, txn_dir) {
    Ok(report) => report
    Err(e) => {
      lock.release()
      return Err(e)
    }
  }
  let staging_dir = join_path(txn_dir, "staging")
  let backup_dir = join_path(txn_dir, "backup")
  ignore(remove_tree(staging_dir))
  ignore(remove_tree(backup_dir))
  match make_dir(staging_dir) {
    Ok(_) => ()
    Err(e) => {
      lock.release()
      return Err(e)
    }
  }
  match make_dir(backup_dir) {
    Ok(_) => ()
    Err(e) => {
      lock.release()
      return Err(e)
    }
  }
  Ok(
    WorkspaceTxn::{
      root: root_clean,
      run_id,
      staging_dir,
      backup_dir,
      journal_path: join_path(txn_dir, "journal.log"),
      lock,
      targets: [],
      fault,
      active: true,
      recovery_report,
    },
  )
}

///|
/// The run id of this transaction.
pub fn WorkspaceTxn::run_id(self : WorkspaceTxn) -> String {
  self.run_id
}

///|
/// Number of targets staged so far.
pub fn WorkspaceTxn::target_count(self : WorkspaceTxn) -> Int32 {
  self.targets.length()
}

///|
/// The recovery outcome produced by [`WorkspaceTxn::begin`] before this
/// transaction started staging.
pub fn WorkspaceTxn::recovery(self : WorkspaceTxn) -> RecoveryReport {
  self.recovery_report
}

///|
/// Whether the transaction still owns the workspace lock.
pub fn WorkspaceTxn::is_active(self : WorkspaceTxn) -> Bool {
  self.active
}

///|
/// The relative paths staged so far, in stage order.
pub fn WorkspaceTxn::staged_targets(self : WorkspaceTxn) -> Array[String] {
  let out : Array[String] = []
  for target in self.targets {
    out.push(target.relative)
  }
  out
}

///|
/// Stage one artifact: write it into the private staging tree.
///
/// The relative path is normalized by the portable path rules first (no `..`,
/// absolute paths, drive letters, UNC paths, reserved Windows names, ...). The
/// content must be LF-only: product artifacts are UTF-8/LF on every platform, so
/// a CR in generated content is rejected instead of being silently emitted.
/// Staging never touches a target; a failed stage cleans the staging tree and
/// leaves the previous version untouched.
pub async fn WorkspaceTxn::stage(
  self : WorkspaceTxn,
  relative : String,
  content : String,
) -> Result[Unit, TxnError] {
  if !self.active {
    return Err(Closed("cannot stage after the transaction finished"))
  }
  let normalized = match normalize(relative) {
    Ok(value) => value
    Err(e) => return Err(InvalidTarget(e.message()))
  }
  for target in self.targets {
    if target.relative == normalized {
      return Err(DuplicateTarget(normalized))
    }
  }
  if content.contains_code_unit(0) {
    return Err(InvalidContent("staged artifact contains a NUL byte"))
  }
  if !is_lf_only(content) {
    return Err(
      InvalidContent("staged artifact must use LF line endings, not CRLF/CR"),
    )
  }
  match self.fault {
    CrashDuringStaging => {
      crash(self)
      return Err(SimulatedCrash("crash during artifact staging"))
    }
    FailStageWrite => {
      ignore(remove_tree(self.staging_dir))
      return Err(InjectedFault("stage write (simulated disk full)"))
    }
    _ => ()
  }
  let path = join_path(self.staging_dir, normalized)
  match make_parent_dir(path) {
    Ok(_) => ()
    Err(e) => {
      ignore(remove_tree(self.staging_dir))
      return Err(e)
    }
  }
  match atomic_write_text(path, content) {
    Ok(_) => ()
    Err(e) => {
      ignore(remove_tree(self.staging_dir))
      return Err(Io(e.message()))
    }
  }
  self.targets.push(
    TxnTarget::{
      relative: normalized,
      digest: content_digest(content),
      previous_digest: None,
    },
  )
  match self.fault {
    CrashAfterStage(at) if at == self.targets.length() - 1 => {
      crash(self)
      return Err(SimulatedCrash("crash after staging an artifact"))
    }
    _ => ()
  }
  Ok(())
}

///|
/// Commit the transaction: back up previous targets, journal `prepared` and
/// `committed`, apply the staged files (state last), verify every digest,
/// journal `done`, and clean the transaction tree.
///
/// `state_relative` names the staged file that carries the run state; it must
/// have been staged, and it is always renamed into place after every other
/// target. On a failure after the durability point the transaction rolls back to
/// the previous version using the recovery backups; if that is impossible it
/// reports [`TxnError::FullRebuildRequired`] and preserves the scene.
pub async fn WorkspaceTxn::commit(
  self : WorkspaceTxn,
  state_relative : String,
) -> Result[CommitReport, TxnError] {
  if !self.active {
    return Err(Closed("cannot commit a finished transaction"))
  }
  if self.targets.length() == 0 {
    return Err(InvalidContent("commit requires at least one staged artifact"))
  }
  let state_normalized = match normalize(state_relative) {
    Ok(value) => value
    Err(e) => return Err(MissingStateTarget(e.message()))
  }
  let mut state_target : TxnTarget? = None
  for target in self.targets {
    if target.relative == state_normalized {
      state_target = Some(target)
    }
  }
  let state_target = match state_target {
    Some(target) => target
    None => return Err(MissingStateTarget(state_normalized))
  }
  // Apply order: every artifact first (stage order), the state target last.
  let ordered : Array[TxnTarget] = []
  for target in self.targets {
    if target.relative != state_normalized {
      ordered.push(target)
    }
  }
  ordered.push(state_target)
  let previous : Array[String?] = []
  let mut index = 0
  while index < ordered.length() {
    previous.push(None)
    index = index + 1
  }
  // Refuse to write through a symlink/reparse point before touching anything.
  for target in ordered {
    match ensure_safe_target(self.root, target.relative) {
      Ok(_) => ()
      Err(e) => {
        ignore(self.cleanup())
        release(self)
        return Err(e)
      }
    }
  }
  // Phase 1: back up the previous content of every existing target.
  index = 0
  while index < ordered.length() {
    let target = ordered[index]
    let target_path = join_path(self.root, target.relative)
    let bytes = match read_target_bytes(target_path) {
      Ok(bytes) => bytes
      Err(e) => {
        ignore(self.cleanup())
        release(self)
        return Err(e)
      }
    }
    match bytes {
      Some(content) => {
        if self.fault is FailBackupWrite {
          ignore(self.cleanup())
          release(self)
          return Err(InjectedFault("backup write (simulated disk full)"))
        }
        let backup_path = join_path(self.backup_dir, target.relative)
        match write_bytes_synced(backup_path, content) {
          Ok(_) => ()
          Err(e) => {
            ignore(self.cleanup())
            release(self)
            return Err(e)
          }
        }
        previous[index] = Some(content_digest_bytes(content))
      }
      None => ()
    }
    index = index + 1
  }
  // Phase 2: journal `prepared`, then `committed` (the durability point).
  let journal = match Journal::open(self.journal_path) {
    Ok(journal) => journal
    Err(e) => {
      ignore(self.cleanup())
      release(self)
      return Err(Io(e.message()))
    }
  }
  if self.fault is FailJournalPrepared {
    ignore(self.cleanup())
    release(self)
    return Err(InjectedFault("journal prepared record (simulated disk full)"))
  }
  match journal.append("prepared", encode_prepared(self.run_id, ordered, previous)) {
    Ok(_) => ()
    Err(e) => {
      ignore(self.cleanup())
      release(self)
      return Err(Io(e.message()))
    }
  }
  if self.fault is CrashAfterPrepared {
    crash(self)
    return Err(SimulatedCrash("crash after the prepared journal record"))
  }
  if self.fault is FailJournalCommitted {
    ignore(self.cleanup())
    release(self)
    return Err(InjectedFault("journal committed record (simulated disk full)"))
  }
  match journal.append("committed", self.run_id) {
    Ok(_) => ()
    Err(e) => {
      ignore(self.cleanup())
      release(self)
      return Err(Io(e.message()))
    }
  }
  if self.fault is CrashAfterCommitted {
    crash(self)
    return Err(SimulatedCrash("crash after the committed journal record"))
  }
  // Phase 3: apply staged files, state last.
  index = 0
  while index < ordered.length() {
    let target = ordered[index]
    let is_state = target.relative == state_normalized
    match self.fault {
      FailApplyRename(fail_index) if fail_index == index =>
        return self
          .rollback_after_apply_failure(ordered, previous, InjectedFault("target rename"))
      FailStateRename if is_state =>
        return self
          .rollback_after_apply_failure(ordered, previous, InjectedFault("state rename"))
      CrashBeforeStateRename if is_state => {
        crash(self)
        return Err(SimulatedCrash("crash before the state rename"))
      }
      _ => ()
    }
    let staging_path = join_path(self.staging_dir, target.relative)
    let target_path = join_path(self.root, target.relative)
    match make_parent_dir(target_path) {
      Ok(_) => ()
      Err(e) => return self.rollback_after_apply_failure(ordered, previous, e)
    }
    @fs.rename(staging_path, target_path, replace=true) catch {
      err => {
        return self
          .rollback_after_apply_failure(ordered, previous, Io(err.to_string()))
      }
    }
    match self.fault {
      CrashAfterApply(at) if at == index => {
        crash(self)
        return Err(SimulatedCrash("crash after applying a target"))
      }
      _ => ()
    }
    index = index + 1
  }
  // Verify every target before declaring the publish committed.
  for target in ordered {
    let actual = match target_digest(join_path(self.root, target.relative)) {
      Ok(actual) => actual
      Err(e) => return self.rollback_after_apply_failure(ordered, previous, e)
    }
    if actual != target.digest {
      return self
        .rollback_after_apply_failure(
          ordered,
          previous,
          HashMismatch(target.relative),
        )
    }
  }
  if self.fault is CrashBeforeDone {
    crash(self)
    return Err(SimulatedCrash("crash before the done journal record"))
  }
  match journal.append("done", self.run_id) {
    Ok(_) => ()
    Err(e) => {
      // The new version is already consistent; keep the journal so the next
      // recovery only has to clean up.
      release(self)
      return Err(Io(e.message()))
    }
  }
  if self.fault is CrashDuringCleanup {
    crash(self)
    return Err(SimulatedCrash("crash during cleanup"))
  }
  let outcome = if self.cleanup() {
    CommitOutcome::Completed
  } else {
    CommitOutcome::CleanupDeferred
  }
  release(self)
  Ok(
    CommitReport::{
      outcome,
      run_id: self.run_id,
      target_count: ordered.length(),
      state_relative: state_normalized,
    },
  )
}

///|
/// Abort a transaction before commit: discard staging/backups and release the
/// workspace lock without touching any target. Idempotent and always safe to
/// call from an error path.
pub async fn WorkspaceTxn::abort(self : WorkspaceTxn) -> Unit {
  if !self.active {
    return
  }
  ignore(self.cleanup())
  release(self)
}

// ---------------------------------------------------------------------------
// Recovery entry point
// ---------------------------------------------------------------------------

///|
/// Recover one workspace without starting a new transaction.
///
/// Acquires the workspace lock (fails with [`TxnError::Locked`] when a live
/// writer holds it), inspects the publish journal and either rolls an
/// uncommitted transaction back, completes a committed one, or reports
/// [`RecoveryOutcome::FullRebuildRequired`] while preserving the scene.
pub async fn recover_root(root : String) -> Result[RecoveryReport, TxnError] {
  let root_clean = match clean_root(root) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let txn_dir = join_path(root_clean, ".moonwiki/txn")
  match make_dir(root_clean) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match make_dir(txn_dir) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let lock = match WorkspaceLock::acquire(join_path(txn_dir, "workspace.lock")) {
    Ok(lock) => lock
    Err(Busy(path)) => return Err(Locked("workspace is already locked: " + path))
    Err(Io(detail)) => return Err(Locked(detail))
  }
  let result = recover_locked(root_clean, txn_dir)
  lock.release()
  result
}

// ---------------------------------------------------------------------------
// Internals: transaction lifecycle
// ---------------------------------------------------------------------------

///|
/// Release the workspace lock and mark the transaction finished.
fn release(self : WorkspaceTxn) -> Unit {
  self.lock.release()
  self.active = false
  ()
}

///|
/// Model an abrupt process death: release the OS lock (the OS does that on
/// process exit) but leave the journal/staging/backup untouched.
fn crash(self : WorkspaceTxn) -> Unit {
  release(self)
}

///|
/// Remove staging, backups, journal and stale journal temp files. Best effort:
/// returns whether everything could be removed so the caller can report a
/// deferred cleanup instead of a data-loss error.
async fn WorkspaceTxn::cleanup(self : WorkspaceTxn) -> Bool {
  let mut ok = true
  if !remove_tree(self.staging_dir) {
    ok = false
  }
  if !remove_tree(self.backup_dir) {
    ok = false
  }
  if !remove_file(self.journal_path) {
    ok = false
  }
  if !remove_file(self.journal_path + ".tmp") {
    ok = false
  }
  ok
}

///|
/// Roll back after a failure that happened after the `committed` durability
/// point: restore every already-applied target from its recovery backup (or
/// remove it when it did not exist before), then clean the transaction tree.
/// On failure the scene is preserved and [`TxnError::FullRebuildRequired`] is
/// reported.
async fn WorkspaceTxn::rollback_after_apply_failure(
  self : WorkspaceTxn,
  ordered : Array[TxnTarget],
  previous : Array[String?],
  cause : TxnError,
) -> Result[CommitReport, TxnError] {
  match restore_previous_targets(self.root, self.backup_dir, ordered, previous) {
    Ok(None) => {
      ignore(self.cleanup())
      release(self)
      Err(cause)
    }
    Ok(Some(reason)) => {
      release(self)
      Err(FullRebuildRequired(reason))
    }
    Err(e) => {
      release(self)
      Err(FullRebuildRequired(e.message()))
    }
  }
}

// ---------------------------------------------------------------------------
// Internals: recovery
// ---------------------------------------------------------------------------

///|
/// Recover one locked workspace: inspect the journal and act on its last record.
async fn recover_locked(
  root : String,
  txn_dir : String,
) -> Result[RecoveryReport, TxnError] {
  let journal_path = join_path(txn_dir, "journal.log")
  let staging_dir = join_path(txn_dir, "staging")
  let backup_dir = join_path(txn_dir, "backup")
  let journal_exists = @fs.exists(journal_path) catch {
    err => return Err(Io(err.to_string()))
  }
  if !journal_exists {
    let staged = @fs.exists(staging_dir) catch {
      err => return Err(Io(err.to_string()))
    }
    let backed_up = @fs.exists(backup_dir) catch {
      err => return Err(Io(err.to_string()))
    }
    ignore(remove_tree(staging_dir))
    ignore(remove_tree(backup_dir))
    ignore(remove_file(journal_path + ".tmp"))
    let outcome = if staged || backed_up { RolledBack } else { Clean }
    return Ok(RecoveryReport::{ outcome, run_id: "", target_count: 0 })
  }
  let journal = match Journal::open(journal_path) {
    Ok(journal) => journal
    Err(Corrupt(reason, line)) =>
      return Err(
        CorruptJournal("journal line " + line.to_string() + ": " + reason),
      )
    Err(e) => return Err(Io(e.message()))
  }
  let entries = journal.entries()
  if entries.length() == 0 {
    return finish_rolled_back(staging_dir, backup_dir, journal_path)
  }
  let last = entries[entries.length() - 1]
  if last.kind == "done" {
    ignore(remove_tree(staging_dir))
    ignore(remove_tree(backup_dir))
    ignore(remove_file(journal_path))
    ignore(remove_file(journal_path + ".tmp"))
    return Ok(
      RecoveryReport::{
        outcome: RecoveryOutcome::Completed,
        run_id: last.payload,
        target_count: 0,
      },
    )
  }
  if last.kind == "committed" {
    let run_id = last.payload
    let mut prepared_payload : String? = None
    for entry in entries {
      if entry.kind == "prepared" {
        prepared_payload = Some(entry.payload)
      }
    }
    let payload = match prepared_payload {
      Some(value) => value
      None => return Err(CorruptJournal("committed without a prepared record"))
    }
    let (prepared_run_id, targets) = match decode_prepared(payload) {
      Ok(value) => value
      Err(e) => return Err(e)
    }
    if prepared_run_id != run_id {
      return Err(CorruptJournal("prepared/committed run id mismatch"))
    }
    return roll_forward(
      root,
      staging_dir,
      backup_dir,
      journal_path,
      run_id,
      targets,
    )
  }
  if last.kind == "prepared" || last.kind == "begin" {
    return finish_rolled_back(staging_dir, backup_dir, journal_path)
  }
  Err(CorruptJournal("unknown journal record kind: " + last.kind))
}

///|
/// Discard an uncommitted transaction and report the rollback.
async fn finish_rolled_back(
  staging_dir : String,
  backup_dir : String,
  journal_path : String,
) -> Result[RecoveryReport, TxnError] {
  ignore(remove_tree(staging_dir))
  ignore(remove_tree(backup_dir))
  ignore(remove_file(journal_path))
  ignore(remove_file(journal_path + ".tmp"))
  Ok(RecoveryReport::{ outcome: RolledBack, run_id: "", target_count: 0 })
}

///|
/// Complete a `committed` transaction from staging and its recovery backups.
async fn roll_forward(
  root : String,
  staging_dir : String,
  backup_dir : String,
  journal_path : String,
  run_id : String,
  targets : Array[TxnTarget],
) -> Result[RecoveryReport, TxnError] {
  match try_complete_targets(root, staging_dir, targets) {
    Ok(None) => {
      let journal = match Journal::open(journal_path) {
        Ok(journal) => journal
        Err(e) => return Err(Io(e.message()))
      }
      match journal.append("done", run_id) {
        Ok(_) => ()
        Err(e) => return Err(Io(e.message()))
      }
      ignore(remove_tree(staging_dir))
      ignore(remove_tree(backup_dir))
      ignore(remove_file(journal_path))
      ignore(remove_file(journal_path + ".tmp"))
      Ok(
        RecoveryReport::{
          outcome: RecoveryOutcome::Completed,
          run_id,
          target_count: targets.length(),
        },
      )
    }
    Ok(Some(reason)) => {
      let previous : Array[String?] = []
      for target in targets {
        previous.push(target.previous_digest)
      }
      match restore_previous_targets(root, backup_dir, targets, previous) {
        Ok(None) => {
          ignore(remove_tree(staging_dir))
          ignore(remove_tree(backup_dir))
          ignore(remove_file(journal_path))
          ignore(remove_file(journal_path + ".tmp"))
          Ok(
            RecoveryReport::{
              outcome: Restored,
              run_id,
              target_count: targets.length(),
            },
          )
        }
        Ok(Some(restore_reason)) =>
          Ok(
            RecoveryReport::{
              outcome: RecoveryOutcome::FullRebuildRequired(reason + "; " + restore_reason),
              run_id,
              target_count: targets.length(),
            },
          )
        Err(e) =>
          Ok(
            RecoveryReport::{
              outcome: RecoveryOutcome::FullRebuildRequired(e.message()),
              run_id,
              target_count: targets.length(),
            },
          )
      }
    }
    Err(e) => Err(e)
  }
}

///|
/// Try to roll a committed transaction forward: every target must already be at
/// its expected digest, or be applied from staging. Returns `Some(reason)` when
/// the committed set cannot be completed.
async fn try_complete_targets(
  root : String,
  staging_dir : String,
  targets : Array[TxnTarget],
) -> Result[String?, TxnError] {
  for target in targets {
    let target_path = join_path(root, target.relative)
    let current = match target_digest_or_absent(target_path) {
      Ok(value) => value
      Err(e) => return Err(e)
    }
    match current {
      Some(digest) =>
        if digest == target.digest {
          continue
        }
      None => ()
    }
    let staging_path = join_path(staging_dir, target.relative)
    let staged = match target_digest_or_absent(staging_path) {
      Ok(value) => value
      Err(e) => return Err(e)
    }
    let staged_digest = match staged {
      Some(digest) =>
        if digest == target.digest {
          digest
        } else {
          return Ok(
            Some("staged content digest mismatch for: " + target.relative),
          )
        }
      None => return Ok(Some("staged content missing for: " + target.relative))
    }
    ignore(staged_digest)
    match make_parent_dir(target_path) {
      Ok(_) => ()
      Err(_) => return Ok(Some("cannot create target parent: " + target.relative))
    }
    @fs.rename(staging_path, target_path, replace=true) catch {
      _ => return Ok(Some("cannot apply target: " + target.relative))
    }
    let applied = match target_digest_or_absent(target_path) {
      Ok(value) => value
      Err(e) => return Err(e)
    }
    match applied {
      Some(digest) =>
        if digest != target.digest {
          return Ok(Some("applied target digest mismatch for: " + target.relative))
        }
      None => return Ok(Some("applied target is missing: " + target.relative))
    }
  }
  Ok(None)
}

///|
/// Restore the previous content of every target touched by the interrupted
/// transaction. A target that still holds its previous content is left alone;
/// anything else is restored from the recovery backup (or removed when it did
/// not exist before). This also covers tampered content that no longer equals
/// the digest the transaction itself staged. Returns `Some(reason)` when a
/// consistent previous version cannot be established.
async fn restore_previous_targets(
  root : String,
  backup_dir : String,
  targets : Array[TxnTarget],
  previous : Array[String?],
) -> Result[String?, TxnError] {
  let mut index = 0
  while index < targets.length() {
    let target = targets[index]
    let target_path = join_path(root, target.relative)
    let current = match target_digest_or_absent(target_path) {
      Ok(value) => value
      Err(e) => return Err(e)
    }
    let mut done = false
    match previous[index] {
      Some(previous_digest) =>
        match current {
          Some(digest) =>
            if digest == previous_digest {
              done = true
            } else {
              done = match restore_one_target(
                target_path,
                backup_dir,
                target,
                previous_digest,
              ) {
                Ok(restored) => restored
                Err(e) => return Err(e)
              }
            }
          None =>
            done = match restore_one_target(
              target_path,
              backup_dir,
              target,
              previous_digest,
            ) {
              Ok(restored) => restored
              Err(e) => return Err(e)
            }
        }
      None =>
        match current {
          Some(_) => {
            @fs.remove(target_path, allow_missing=true) catch {
              err =>
                return Ok(
                  Some(
                    "cannot remove newly-created target " +
                    target.relative +
                    ": " +
                    err.to_string(),
                  ),
                )
            }
            let removed = match target_digest_or_absent(target_path) {
              Ok(value) => value
              Err(e) => return Err(e)
            }
            done = match removed {
              Some(_) => false
              None => true
            }
          }
          None => done = true
        }
    }
    if !done {
      return Ok(Some("cannot restore the previous version for: " + target.relative))
    }
    index = index + 1
  }
  Ok(None)
}

///|
/// Restore one target from its recovery backup and verify the restored digest.
async fn restore_one_target(
  target_path : String,
  backup_dir : String,
  target : TxnTarget,
  previous_digest : String,
) -> Result[Bool, TxnError] {
  let backup_path = join_path(backup_dir, target.relative)
  let backup = match target_digest_or_absent(backup_path) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  match backup {
    Some(digest) =>
      if digest != previous_digest {
        return Ok(false)
      }
    None => return Ok(false)
  }
  let bytes = match read_file_bytes(backup_path) {
    Ok(bytes) => bytes
    Err(e) => return Err(e)
  }
  match atomic_write_bytes(target_path, bytes, overwrite=true) {
    Ok(_) => ()
    Err(_) => return Ok(false)
  }
  let restored = match target_digest_or_absent(target_path) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  match restored {
    Some(digest) => Ok(digest == previous_digest)
    None => Ok(false)
  }
}

// ---------------------------------------------------------------------------
// Internals: paths and IO
// ---------------------------------------------------------------------------

///|
/// Reject a target path that crosses an existing symlink/reparse point or names
/// an existing directory; missing path components are created fresh by commit.
async fn ensure_safe_target(
  root : String,
  relative : String,
) -> Result[Unit, TxnError] {
  let real_root = @fs.realpath(root) catch {
    err => return Err(Io(err.to_string()))
  }
  let segments = split_by(relative, "/")
  let mut prefix = root
  let mut expected = real_root
  let mut index = 0
  while index < segments.length() {
    let segment = segments[index]
    if segment.length() == 0 {
      index = index + 1
      continue
    }
    prefix = join_path(prefix, segment)
    let exists = @fs.exists(prefix) catch {
      err => return Err(Io(err.to_string()))
    }
    if !exists {
      return Ok(())
    }
    let kind = @fs.kind(prefix, follow_symlink=false) catch {
      err => return Err(Io(err.to_string()))
    }
    let is_last = index == segments.length() - 1
    if kind is SymLink {
      return Err(UnsafeTarget(prefix))
    }
    if is_last && kind is Directory {
      return Err(UnsafeTarget(prefix))
    }
    let real = @fs.realpath(prefix) catch {
      err => return Err(Io(err.to_string()))
    }
    if !same_path(real, expected + "/" + segment) {
      return Err(UnsafeTarget("reparse point: " + prefix))
    }
    expected = real
    index = index + 1
  }
  Ok(())
}

///|
/// Whether two absolute path strings name the same location (case-insensitive on
/// Windows, after separator normalization).
fn same_path(left : String, right : String) -> Bool {
  same_path_impl(normalized_separators(left), normalized_separators(right))
}

///|
/// Fold backslashes to forward slashes (realpath may return either form).
fn normalized_separators(path : String) -> String {
  path.replace_all(old="\\", new="/")
}

///|
/// Windows path comparison is case-insensitive.
#cfg(platform="windows")
fn same_path_impl(left : String, right : String) -> Bool {
  left.equal_ignore_ascii_case(right)
}

///|
/// POSIX path comparison is case-sensitive.
#cfg(not(platform="windows"))
fn same_path_impl(left : String, right : String) -> Bool {
  left == right
}

///|
/// Read a target's bytes, rejecting symlinks and directories.
async fn read_target_bytes(path : String) -> Result[Bytes?, TxnError] {
  let exists = @fs.exists(path) catch {
    err => return Err(Io(err.to_string()))
  }
  if !exists {
    return Ok(None)
  }
  let kind = @fs.kind(path, follow_symlink=false) catch {
    err => return Err(Io(err.to_string()))
  }
  if kind is SymLink {
    return Err(UnsafeTarget(path))
  }
  if kind is Directory {
    return Err(UnsafeTarget(path))
  }
  let bytes = match read_file_bytes(path) {
    Ok(bytes) => bytes
    Err(e) => return Err(e)
  }
  Ok(Some(bytes))
}

///|
/// Digest of a file, or `None` when it does not exist.
async fn target_digest_or_absent(path : String) -> Result[String?, TxnError] {
  let exists = @fs.exists(path) catch {
    err => return Err(Io(err.to_string()))
  }
  if !exists {
    return Ok(None)
  }
  let bytes = match read_file_bytes(path) {
    Ok(bytes) => bytes
    Err(e) => return Err(e)
  }
  Ok(Some(content_digest_bytes(bytes)))
}

///|
/// Digest a file that must exist.
async fn target_digest(path : String) -> Result[String, TxnError] {
  match target_digest_or_absent(path) {
    Ok(Some(digest)) => Ok(digest)
    Ok(None) => Err(Io("expected file is missing: " + path))
    Err(e) => Err(e)
  }
}

///|
/// Read a file's raw bytes.
async fn read_file_bytes(path : String) -> Result[Bytes, TxnError] {
  let bytes = @fs.read_binary(path) catch {
    err => return Err(Io(err.to_string()))
  }
  Ok(bytes)
}

///|
/// Write bytes with a full sync, creating parent directories first.
async fn write_bytes_synced(
  path : String,
  bytes : Bytes,
) -> Result[Unit, TxnError] {
  match make_parent_dir(path) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  @fs.write_binary(
    path,
    bytes,
    create_mode=@fs.CreateOrTruncate,
    sync=@fs.Full,
  ) catch {
    err => return Err(Io(err.to_string()))
  }
  Ok(())
}

///|
/// Create a directory (and its parents); an existing directory is not an error.
async fn make_dir(path : String) -> Result[Unit, TxnError] {
  @fs.mkdir(path, recursive=true, allow_existing=true) catch {
    err => return Err(Io(err.to_string()))
  }
  Ok(())
}

///|
/// Create the parent directory of a file path.
async fn make_parent_dir(path : String) -> Result[Unit, TxnError] {
  match parent_of(path) {
    Some(parent) => make_dir(parent)
    None => Ok(())
  }
}

///|
/// Remove a file if present; returns whether the removal finished.
async fn remove_file(path : String) -> Bool {
  @fs.remove(path, allow_missing=true) catch {
    _ => return false
  }
  true
}

///|
/// Remove a directory tree if present; returns whether the removal finished.
async fn remove_tree(path : String) -> Bool {
  @fs.remove(path, recursive=true, allow_missing=true) catch {
    _ => return false
  }
  true
}

///|
/// Join an absolute directory with a relative path, tolerating a drive/root.
fn join_path(base : String, relative : String) -> String {
  if base.has_suffix("/") || base.has_suffix("\\") {
    base + relative
  } else {
    base + "/" + relative
  }
}

///|
/// The parent directory of a forward-slash path, or `None` at the root.
fn parent_of(path : String) -> String? {
  let mut last_separator = -1
  let mut index = 0
  while index < path.length() {
    let code = path.at(index)
    if code == 47 || code == 92 {
      last_separator = index
    }
    index = index + 1
  }
  if last_separator <= 0 {
    return None
  }
  Some(path[:last_separator].to_owned())
}

///|
/// Split `text` on `separator` into owned strings.
fn split_by(text : String, separator : String) -> Array[String] {
  let parts : Array[String] = []
  for part in text.split(separator) {
    parts.push(part.to_owned())
  }
  parts
}

///|
/// Parse a positive decimal `Int32` count; zero, overflow and garbage are
/// rejected.
fn parse_positive_int(text : String) -> Int32? {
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
/// Whether `text` is exactly 16 lowercase hex digits (the digest wire form).
fn is_digest(text : String) -> Bool {
  if text.length() != 16 {
    return false
  }
  for c in text {
    let code = c.to_int()
    let is_digit = code >= 48 && code <= 57
    let is_lower_hex = code >= 97 && code <= 102
    if !is_digit && !is_lower_hex {
      return false
    }
  }
  true
}

///|
/// Validate a run id: 1..=128 printable non-tab characters. It is stored in the
/// journal, so line breaks and tabs are rejected rather than escaped.
fn is_valid_run_id(run_id : String) -> Bool {
  if run_id.length() == 0 || run_id.length() > 128 {
    return false
  }
  for c in run_id {
    let code = c.to_int()
    if code < 0x20 || code == 0x7F || c == '\t' {
      return false
    }
  }
  true
}

///|
/// Validate and normalize the workspace root (trusted configuration, but still
/// rejected when empty or containing a NUL/control byte).
fn clean_root(root : String) -> Result[String, TxnError] {
  if root.length() == 0 {
    return Err(Io("workspace root must not be empty"))
  }
  if root.contains_code_unit(0) {
    return Err(Io("workspace root contains a NUL byte"))
  }
  for c in root {
    if c.to_int() < 0x20 {
      return Err(Io("workspace root contains a control character"))
    }
  }
  let mut end = root.length()
  while end > 1 {
    let last = root.at(end - 1)
    if last == 47 || last == 92 {
      end = end - 1
    } else {
      break
    }
  }
  if end == root.length() {
    Ok(root)
  } else {
    Ok(root[:end].to_owned())
  }
}
