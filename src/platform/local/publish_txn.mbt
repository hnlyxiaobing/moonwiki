///|
#derive(Eq, Debug)
pub enum TxnError {
  Io(String)
  Locked(String)
  InvalidRunId(String)
  InvalidTarget(String)
  DuplicateTarget(String)
  InvalidContent(String)
  MissingStateTarget(String)
  UnsafeTarget(String)
  CorruptJournal(String)
  HashMismatch(String)
  FullRebuildRequired(String)
  Closed(String)
  InjectedFault(String)
  SimulatedCrash(String)
}

///|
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

///|
#derive(Eq, Debug)
pub(all) enum TxnFault {
  NoFault
  FailStageWrite
  FailBackupWrite
  FailJournalPrepared
  FailJournalCommitted
  FailJournalDone
  FailApplyRename(Int32)
  FailStateRename
  CrashDuringStaging
  CrashAfterStage(Int32)
  CrashAfterPrepared
  CrashAfterCommitted
  CrashAfterApply(Int32)
  CrashBeforeStateRename
  CrashBeforeDone
  CrashDuringCleanup
}

///|
pub fn TxnFault::all() -> Array[TxnFault] {
  [
    NoFault,
    FailStageWrite,
    FailBackupWrite,
    FailJournalPrepared,
    FailJournalCommitted,
    FailJournalDone,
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

///|
#derive(Eq, Debug)
pub(all) enum CommitOutcome {
  Completed
  CleanupDeferred
}

///|
pub(all) struct CommitReport {
  outcome : CommitOutcome
  run_id : String
  target_count : Int32
  state_relative : String
}

///|
#derive(Eq, Debug)
pub(all) enum RecoveryOutcome {
  Clean
  RolledBack
  Completed
  Restored
  FullRebuildRequired(String)
}

///|
pub(all) struct RecoveryReport {
  outcome : RecoveryOutcome
  run_id : String
  target_count : Int32
}

///|
priv struct TxnTarget {
  relative : String
  digest : String
  previous_digest : String?
}

///|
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
    out = out +
      "\n" +
      target.relative +
      "\t" +
      target.digest +
      "\t" +
      previous_digest
    index = index + 1
  }
  out
}

///|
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
    targets.push(TxnTarget::{
      relative: fields[0],
      digest: fields[1],
      previous_digest: previous,
    })
    index = index + 1
  }
  if targets.length() != expected_count {
    return Err(CorruptJournal("prepared target count mismatch"))
  }
  Ok((run_id, targets))
}

///|
struct WorkspaceTxn {
  root : String
  run_id : String
  staging_dir : String
  backup_dir : String
  journal_path : String
  lock : WorkspaceLock
  targets : Array[TxnTarget]
  fault : TxnFault
  mut active : Bool
  recovery_report : RecoveryReport
}

///|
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
  let lock = match
    WorkspaceLock::acquire(join_path(txn_dir, "workspace.lock")) {
    Ok(lock) => lock
    Err(Busy(path)) =>
      return Err(Locked("workspace is already locked: " + path))
    Err(Io(detail)) => return Err(Locked(detail))
  }
  let recovery_report = match recover_locked(root_clean, txn_dir) {
    Ok(report) => report
    Err(e) => {
      lock.release()
      return Err(e)
    }
  }
  match recovery_report.outcome {
    FullRebuildRequired(reason) => {
      lock.release()
      return Err(FullRebuildRequired(reason))
    }
    _ => ()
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
  Ok(WorkspaceTxn::{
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
  })
}

///|
pub fn WorkspaceTxn::run_id(self : WorkspaceTxn) -> String {
  self.run_id
}

///|
pub fn WorkspaceTxn::target_count(self : WorkspaceTxn) -> Int32 {
  self.targets.length()
}

///|
pub fn WorkspaceTxn::recovery(self : WorkspaceTxn) -> RecoveryReport {
  self.recovery_report
}

///|
pub fn WorkspaceTxn::is_active(self : WorkspaceTxn) -> Bool {
  self.active
}

///|
pub fn WorkspaceTxn::staged_targets(self : WorkspaceTxn) -> Array[String] {
  let out : Array[String] = []
  for target in self.targets {
    out.push(target.relative)
  }
  out
}

///|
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
  self.targets.push(TxnTarget::{
    relative: normalized,
    digest: content_digest(content),
    previous_digest: None,
  })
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
  match
    journal.append("prepared", encode_prepared(self.run_id, ordered, previous)) {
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
  index = 0
  while index < ordered.length() {
    let target = ordered[index]
    let is_state = target.relative == state_normalized
    match self.fault {
      FailApplyRename(fail_index) if fail_index == index =>
        return self.rollback_after_apply_failure(
          ordered,
          previous,
          InjectedFault("target rename"),
        )
      FailStateRename if is_state =>
        return self.rollback_after_apply_failure(
          ordered,
          previous,
          InjectedFault("state rename"),
        )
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
      err =>
        return self.rollback_after_apply_failure(
          ordered,
          previous,
          Io(err.to_string()),
        )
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
  for target in ordered {
    let actual = match target_digest(join_path(self.root, target.relative)) {
      Ok(actual) => actual
      Err(e) => return self.rollback_after_apply_failure(ordered, previous, e)
    }
    if actual != target.digest {
      return self.rollback_after_apply_failure(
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
  let done_result = if self.fault is FailJournalDone {
    Some(
      "injected publish transaction fault: done journal record (simulated disk full)",
    )
  } else {
    match journal.append("done", self.run_id) {
      Ok(_) => None
      Err(e) => Some(e.message())
    }
  }
  match done_result {
    Some(_) => {
      release(self)
      return Ok(CommitReport::{
        outcome: CleanupDeferred,
        run_id: self.run_id,
        target_count: ordered.length(),
        state_relative: state_normalized,
      })
    }
    None => ()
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
  Ok(CommitReport::{
    outcome,
    run_id: self.run_id,
    target_count: ordered.length(),
    state_relative: state_normalized,
  })
}

///|
pub async fn WorkspaceTxn::abort(self : WorkspaceTxn) -> Unit {
  if !self.active {
    return
  }
  ignore(self.cleanup())
  release(self)
}

///|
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
  let lock = match
    WorkspaceLock::acquire(join_path(txn_dir, "workspace.lock")) {
    Ok(lock) => lock
    Err(Busy(path)) =>
      return Err(Locked("workspace is already locked: " + path))
    Err(Io(detail)) => return Err(Locked(detail))
  }
  let result = recover_locked(root_clean, txn_dir)
  lock.release()
  result
}

///|
fn release(self : WorkspaceTxn) -> Unit {
  self.lock.release()
  self.active = false
  ()
}

///|
fn crash(self : WorkspaceTxn) -> Unit {
  release(self)
}

///|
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
async fn WorkspaceTxn::rollback_after_apply_failure(
  self : WorkspaceTxn,
  ordered : Array[TxnTarget],
  previous : Array[String?],
  cause : TxnError,
) -> Result[CommitReport, TxnError] {
  match
    restore_previous_targets(self.root, self.backup_dir, ordered, previous) {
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

///|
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
    return Ok(RecoveryReport::{ outcome, run_id: "", target_count: 0, })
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
    return Ok(RecoveryReport::{
      outcome: RecoveryOutcome::Completed,
      run_id: last.payload,
      target_count: 0,
    })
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
      root, staging_dir, backup_dir, journal_path, run_id, targets,
    )
  }
  if last.kind == "prepared" || last.kind == "begin" {
    return finish_rolled_back(staging_dir, backup_dir, journal_path)
  }
  Err(CorruptJournal("unknown journal record kind: " + last.kind))
}

///|
async fn finish_rolled_back(
  staging_dir : String,
  backup_dir : String,
  journal_path : String,
) -> Result[RecoveryReport, TxnError] {
  ignore(remove_tree(staging_dir))
  ignore(remove_tree(backup_dir))
  ignore(remove_file(journal_path))
  ignore(remove_file(journal_path + ".tmp"))
  Ok(RecoveryReport::{ outcome: RolledBack, run_id: "", target_count: 0, })
}

///|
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
      Ok(RecoveryReport::{
        outcome: RecoveryOutcome::Completed,
        run_id,
        target_count: targets.length(),
      })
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
          Ok(RecoveryReport::{
            outcome: Restored,
            run_id,
            target_count: targets.length(),
          })
        }
        Ok(Some(restore_reason)) =>
          Ok(RecoveryReport::{
            outcome: RecoveryOutcome::FullRebuildRequired(
              reason + "; " + restore_reason,
            ),
            run_id,
            target_count: targets.length(),
          })
        Err(e) =>
          Ok(RecoveryReport::{
            outcome: RecoveryOutcome::FullRebuildRequired(e.message()),
            run_id,
            target_count: targets.length(),
          })
      }
    }
    Err(e) => Err(e)
  }
}

///|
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
      Some(digest) => if digest == target.digest { continue }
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
      Err(_) =>
        return Ok(Some("cannot create target parent: " + target.relative))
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
          return Ok(
            Some("applied target digest mismatch for: " + target.relative),
          )
        }
      None => return Ok(Some("applied target is missing: " + target.relative))
    }
  }
  Ok(None)
}

///|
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
              done = match
                restore_one_target(
                  target_path, backup_dir, target, previous_digest,
                ) {
                Ok(restored) => restored
                Err(e) => return Err(e)
              }
            }
          None =>
            done = match
              restore_one_target(
                target_path, backup_dir, target, previous_digest,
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
      return Ok(
        Some("cannot restore the previous version for: " + target.relative),
      )
    }
    index = index + 1
  }
  Ok(None)
}

///|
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
    Some(digest) => if digest != previous_digest { return Ok(false) }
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

///|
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
fn same_path(left : String, right : String) -> Bool {
  same_path_impl(normalized_separators(left), normalized_separators(right))
}

///|
fn normalized_separators(path : String) -> String {
  path.replace_all(old="\\", new="/")
}

///|
#cfg(platform="windows")
fn same_path_impl(left : String, right : String) -> Bool {
  left.equal_ignore_ascii_case(right)
}

///|
#cfg(not(platform="windows"))
fn same_path_impl(left : String, right : String) -> Bool {
  left == right
}

///|
async fn read_target_bytes(path : String) -> Result[Bytes?, TxnError] {
  let exists = @fs.exists(path) catch { err => return Err(Io(err.to_string())) }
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
async fn target_digest_or_absent(path : String) -> Result[String?, TxnError] {
  let exists = @fs.exists(path) catch { err => return Err(Io(err.to_string())) }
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
async fn target_digest(path : String) -> Result[String, TxnError] {
  match target_digest_or_absent(path) {
    Ok(Some(digest)) => Ok(digest)
    Ok(None) => Err(Io("expected file is missing: " + path))
    Err(e) => Err(e)
  }
}

///|
async fn read_file_bytes(path : String) -> Result[Bytes, TxnError] {
  let bytes = @fs.read_binary(path) catch {
    err => return Err(Io(err.to_string()))
  }
  Ok(bytes)
}

///|
async fn write_bytes_synced(
  path : String,
  bytes : Bytes,
) -> Result[Unit, TxnError] {
  match make_parent_dir(path) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  @fs.write_binary(path, bytes, create_mode=@fs.CreateOrTruncate, sync=@fs.Full) catch {
    err => return Err(Io(err.to_string()))
  }
  Ok(())
}

///|
async fn make_dir(path : String) -> Result[Unit, TxnError] {
  @fs.mkdir(path, recursive=true, allow_existing=true) catch {
    err => return Err(Io(err.to_string()))
  }
  Ok(())
}

///|
async fn make_parent_dir(path : String) -> Result[Unit, TxnError] {
  match parent_of(path) {
    Some(parent) => make_dir(parent)
    None => Ok(())
  }
}

///|
async fn remove_file(path : String) -> Bool {
  @fs.remove(path, allow_missing=true) catch {
    _ => return false
  }
  true
}

///|
async fn remove_tree(path : String) -> Bool {
  @fs.remove(path, recursive=true, allow_missing=true) catch {
    _ => return false
  }
  true
}

///|
fn join_path(base : String, relative : String) -> String {
  if base.has_suffix("/") || base.has_suffix("\\") {
    base + relative
  } else {
    base + "/" + relative
  }
}

///|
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
fn split_by(text : String, separator : String) -> Array[String] {
  let parts : Array[String] = []
  for part in text.split(separator) {
    parts.push(part.to_owned())
  }
  parts
}

///|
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
