// Blackbox L1/L4-style offline tests for the durable publish wiring in
// api/session (task-14).
//
// Every fixture uses its own system temporary directory and the *real* platform
// durable transaction (no fake filesystem): interrupted transactions are
// created deterministically through the `@local.TxnFault` injection points
// (never by killing a real process -- that stays `unverified`), then the
// session-level recovery entry is exercised against the resulting on-disk
// journal/staging/backup state. No network, no clock, no real model.

// ---------------------------------------------------------------------------
// Fixtures
// ---------------------------------------------------------------------------

///|
/// The terminal-marker target used by the transaction fixtures.
let wtxn_state_relative : String = ".moonwiki/state.json"

///|
/// The relative targets of one generation, in stage order (the state target is
/// last in the marker sense only -- the transaction decides apply order).
fn wtxn_targets() -> Array[String] {
  [wtxn_state_relative, "wiki.md", "report.json", "wiki/page.md"]
}

///|
fn wtxn_content(relative : String, version : String) -> String {
  if relative == wtxn_state_relative {
    "{\"schema_version\":1,\"generation\":\"" + version + "\"}\n"
  } else if relative == "wiki.md" {
    "# Wiki\n\ngeneration " + version + "\n"
  } else if relative == "report.json" {
    "{\"schema_version\":1,\"report\":\"generation " + version + "\"}\n"
  } else {
    "# Page\n\ngeneration " + version + "\n"
  }
}

///|
fn wtxn_artifact(
  relative : String,
  version : String,
) -> @session.PublishArtifact {
  @session.PublishArtifact::{
    relative,
    content: wtxn_content(relative, version),
  }
}

///|
fn wtxn_artifacts(version : String) -> Array[@session.PublishArtifact] {
  let out : Array[@session.PublishArtifact] = []
  for relative in wtxn_targets() {
    out.push(wtxn_artifact(relative, version))
  }
  out
}

///|
async fn wtxn_mkdir(path : String) -> Unit {
  @fs.mkdir(path, recursive=true, allow_existing=true) catch {
    err => fail("cannot create " + path + ": " + err.to_string())
  }
}

///|
async fn wtxn_read_opt(path : String) -> String? {
  let raw = @fs.read_binary(path) catch { _ => return None }
  Some(@encoding/utf8.decode_lossy(raw))
}

///|
/// Seed a complete generation `version` through the durable transaction itself.
async fn wtxn_seed(dir : String, version : String) -> Unit {
  let tx = match @local.WorkspaceTxn::begin(dir, "run-seed-" + version) {
    Ok(value) => value
    Err(e) => fail("seed begin failed: " + e.message())
  }
  for relative in wtxn_targets() {
    match tx.stage(relative, wtxn_content(relative, version)) {
      Ok(_) => ()
      Err(e) => fail("seed stage failed: " + e.message())
    }
  }
  match tx.commit(wtxn_state_relative) {
    Ok(_) => ()
    Err(e) => fail("seed commit failed: " + e.message())
  }
}

///|
/// Drive one injected-fault transaction to its crash/failure point and leave the
/// scene on disk exactly like a killed process would (the transaction releases
/// the OS lock but does not clean up a crash).
async fn wtxn_run_fault(dir : String, fault : @local.TxnFault) -> Unit {
  let tx = match @local.WorkspaceTxn::begin(dir, "run-fault", fault~) {
    Ok(value) => value
    Err(e) => fail("fault begin failed: " + e.message())
  }
  let mut staged_all = true
  for relative in wtxn_targets() {
    if staged_all {
      match tx.stage(relative, wtxn_content(relative, "v2")) {
        Ok(_) => ()
        Err(_) => staged_all = false
      }
    }
  }
  if staged_all {
    // An injected fault makes this fail at its documented point (or commit a
    // normal transaction when there is none); a crash point releases the lock.
    match tx.commit(wtxn_state_relative) {
      Ok(_) => ()
      Err(_) => ()
    }
  } else {
    // A non-crash staging fault leaves a live transaction: release it. A crash
    // already released the lock, so `abort` is a no-op and keeps the scene.
    tx.abort()
  }
}

///|
fn wtxn_txn_dir(dir : String) -> String {
  dir + "/.moonwiki/txn"
}

///|
/// Assert no staging/backup/journal leftovers remain after a recovery pass.
async fn wtxn_assert_no_leftovers(dir : String) -> Unit {
  let txn_dir = wtxn_txn_dir(dir)
  assert_false(@fs.exists(txn_dir + "/staging"), msg="staging left over")
  assert_false(@fs.exists(txn_dir + "/backup"), msg="backup left over")
  assert_false(@fs.exists(txn_dir + "/journal.log"), msg="journal left over")
}

///|
/// Assert every target holds exactly generation `version` (no old/new mix).
async fn wtxn_assert_generation(dir : String, version : String) -> Unit {
  for relative in wtxn_targets() {
    let expected = wtxn_content(relative, version)
    match wtxn_read_opt(dir + "/" + relative) {
      Some(actual) =>
        assert_true(
          actual == expected,
          msg="target not at " + version + ": " + relative + " -> " + actual,
        )
      None => fail("missing target after recovery: " + relative)
    }
  }
}

///|
fn wtxn_has_warning(view : @session.WorkspaceRecovery, needle : String) -> Bool {
  for warning in view.warnings {
    if warning.contains(needle) {
      return true
    }
  }
  false
}

///|
/// A stable label for one injected fault (used in assertion diagnostics).
fn wtxn_fault_label(fault : @local.TxnFault) -> String {
  match fault {
    @local.NoFault => "NoFault"
    @local.FailStageWrite => "FailStageWrite"
    @local.FailBackupWrite => "FailBackupWrite"
    @local.FailJournalPrepared => "FailJournalPrepared"
    @local.FailJournalCommitted => "FailJournalCommitted"
    @local.FailApplyRename(index) =>
      "FailApplyRename(" + index.to_string() + ")"
    @local.FailStateRename => "FailStateRename"
    @local.CrashDuringStaging => "CrashDuringStaging"
    @local.CrashAfterStage(index) =>
      "CrashAfterStage(" + index.to_string() + ")"
    @local.CrashAfterPrepared => "CrashAfterPrepared"
    @local.CrashAfterCommitted => "CrashAfterCommitted"
    @local.CrashAfterApply(index) =>
      "CrashAfterApply(" + index.to_string() + ")"
    @local.CrashBeforeStateRename => "CrashBeforeStateRename"
    @local.CrashBeforeDone => "CrashBeforeDone"
    @local.CrashDuringCleanup => "CrashDuringCleanup"
  }
}

///|
/// The expected (outcome label, generation) of every injected fault after one
/// recovery pass. Any fault before the `committed` durability point keeps the
/// previous generation; any fault after it is rolled forward to the new one.
fn wtxn_expectation(fault : @local.TxnFault) -> (String, String) {
  match fault {
    // A clean run commits the new generation and leaves nothing to recover.
    @local.NoFault => ("clean", "v2")
    // Everything from the `committed` durability point onward is rolled forward
    // by the recovery pass.
    @local.CrashAfterCommitted => ("completed", "v2")
    @local.CrashAfterApply(_) => ("completed", "v2")
    @local.CrashBeforeStateRename => ("completed", "v2")
    @local.CrashBeforeDone => ("completed", "v2")
    @local.CrashDuringCleanup => ("completed", "v2")
    _ => ("previous", "v1")
  }
}

// ---------------------------------------------------------------------------
// Recovery entry: roll forward / roll back
// ---------------------------------------------------------------------------

///|
async test "recovery completes a crashed committed publish (roll forward)" {
  let dir = @fs.tmpdir(prefix="moonwiki-api-recovery-forward-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  wtxn_seed(dir, "v1")
  wtxn_run_fault(dir, @local.CrashAfterCommitted)
  let view = match @session.recover_workspace_async(dir) {
    Ok(value) => value
    Err(e) => fail("recovery failed: " + e.message())
  }
  assert_true(
    view.evidence.milestone == @runner.Committed,
    msg="committed milestone observed",
  )
  assert_true(
    view.action == @runner.CompleteCommit,
    msg="policy plans a roll forward",
  )
  assert_true(
    view.outcome == @session.WorkspaceRecoveryOutcome::Completed,
    msg="committed transaction completed",
  )
  assert_true(view.target_count == 4, msg="journal target count reported")
  assert_true(
    wtxn_has_warning(view, "completed the committed transaction"),
    msg="recovery warning surfaced",
  )
  wtxn_assert_generation(dir, "v2")
  wtxn_assert_no_leftovers(dir)
}

///|
async test "recovery rolls an uncommitted crash back and keeps the previous version" {
  let dir = @fs.tmpdir(prefix="moonwiki-api-recovery-back-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  wtxn_seed(dir, "v1")
  wtxn_run_fault(dir, @local.CrashAfterPrepared)
  let view = match @session.recover_workspace_async(dir) {
    Ok(value) => value
    Err(e) => fail("recovery failed: " + e.message())
  }
  assert_true(
    view.evidence.milestone == @runner.Prepared,
    msg="prepared milestone observed",
  )
  assert_true(
    view.action == @runner.DiscardUncommitted,
    msg="policy discards the uncommitted transaction",
  )
  assert_true(
    view.outcome == @session.WorkspaceRecoveryOutcome::RolledBack,
    msg="uncommitted transaction discarded",
  )
  assert_true(
    wtxn_has_warning(view, "discarded an uncommitted transaction"),
    msg="rollback warning surfaced",
  )
  wtxn_assert_generation(dir, "v1")
  wtxn_assert_no_leftovers(dir)
}

///|
async test "recovery completes a commit that never renamed the state target (state last)" {
  let dir = @fs.tmpdir(prefix="moonwiki-api-recovery-state-last-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  wtxn_seed(dir, "v1")
  wtxn_run_fault(dir, @local.CrashBeforeStateRename)
  // Every artifact is applied, only the terminal state marker is missing.
  let evidence = match @session.recover_workspace_async(dir) {
    Ok(view) => view.evidence
    Err(e) => fail("recovery failed: " + e.message())
  }
  assert_true(
    evidence.expected_targets == 4,
    msg="journal recorded four targets",
  )
  assert_true(
    evidence.applied_targets + evidence.completable_targets ==
    evidence.expected_targets,
    msg="every target is applied or completable",
  )
  assert_true(
    evidence.unknown_targets == 0,
    msg="no target is unknown before the state rename",
  )
  wtxn_assert_generation(dir, "v2")
  wtxn_assert_no_leftovers(dir)
}

///|
async test "recovery reports a corrupt journal explicitly and preserves the scene" {
  let dir = @fs.tmpdir(prefix="moonwiki-api-recovery-corrupt-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  wtxn_mkdir(wtxn_txn_dir(dir))
  @fs.write_text(
    wtxn_txn_dir(dir) + "/journal.log",
    "this is not a journal record\n",
    create_mode=@fs.CreateOrTruncate,
  ) catch {
    err => fail("cannot write corrupt journal: " + err.to_string())
  }
  match @session.recover_workspace_async(dir) {
    Ok(_) => fail("a corrupt journal must not be silently accepted")
    Err(e) => {
      let message = e.message()
      assert_true(message.contains("corrupt"), msg=message)
      assert_true(message.contains("journal"), msg=message)
      assert_true(
        message.contains("PublishError") || message.contains("publish"),
        msg=message,
      )
    }
  }
  // The scene is preserved for diagnosis instead of being deleted.
  assert_true(
    @fs.exists(wtxn_txn_dir(dir) + "/journal.log"),
    msg="corrupt journal preserved",
  )
}

///|
async test "recovery refuses while another writer holds the workspace lock" {
  let dir = @fs.tmpdir(prefix="moonwiki-api-recovery-locked-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  wtxn_seed(dir, "v1")
  let tx = match @local.WorkspaceTxn::begin(dir, "run-live-writer") {
    Ok(value) => value
    Err(e) => fail("begin failed: " + e.message())
  }
  match @session.recover_workspace_async(dir) {
    Ok(_) => fail("recovery must refuse an active writer")
    Err(e) =>
      assert_true(
        e.message().contains("lock"),
        msg="lock refusal reported: " + e.message(),
      )
  }
  // The live writer still owns the lock and can finish normally.
  match tx.stage("wiki.md", wtxn_content("wiki.md", "v2")) {
    Ok(_) => ()
    Err(e) => fail("live writer stage failed: " + e.message())
  }
  tx.abort()
}

///|
async test "every injected transaction fault recovers to one consistent version" {
  for fault in @local.TxnFault::all() {
    let dir = @fs.tmpdir(prefix="moonwiki-api-recovery-all-")
    wtxn_seed(dir, "v1")
    wtxn_run_fault(dir, fault)
    let view = match @session.recover_workspace_async(dir) {
      Ok(value) => value
      Err(e) =>
        fail(
          "recovery failed for " + wtxn_fault_label(fault) + ": " + e.message(),
        )
    }
    let (expected_outcome, expected_generation) = wtxn_expectation(fault)
    if expected_outcome == "clean" {
      assert_true(
        view.outcome == @session.WorkspaceRecoveryOutcome::Clean,
        msg="fault " + wtxn_fault_label(fault) + " must need no recovery",
      )
    } else if expected_outcome == "completed" {
      assert_true(
        view.outcome == @session.WorkspaceRecoveryOutcome::Completed,
        msg="fault " + wtxn_fault_label(fault) + " must roll forward",
      )
    } else {
      let previous_intact = match view.outcome {
        @session.WorkspaceRecoveryOutcome::Clean => true
        @session.WorkspaceRecoveryOutcome::RolledBack => true
        _ => false
      }
      assert_true(
        previous_intact,
        msg="fault " +
          wtxn_fault_label(fault) +
          " must keep the previous version",
      )
    }
    // The pure policy plan and the executed outcome must agree for every
    // recoverable fault: the recovery wiring and the shared decision table are
    // checked against the same platform behaviour.
    for warning in view.warnings {
      assert_false(
        warning.contains("differs"),
        msg="policy/outcome divergence for " +
          wtxn_fault_label(fault) +
          ": " +
          warning,
      )
    }
    wtxn_assert_generation(dir, expected_generation)
    wtxn_assert_no_leftovers(dir)
    @fs.remove(dir, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  }
}

// ---------------------------------------------------------------------------
// Transactional publish entry
// ---------------------------------------------------------------------------

///|
async test "commit publishes every artifact and keeps the transaction tree clean" {
  let dir = @fs.tmpdir(prefix="moonwiki-api-publish-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let report = match
    @session.commit_generation_artifacts_async(
      dir,
      "run-publish",
      wtxn_artifacts("v2"),
      wtxn_state_relative,
    ) {
    Ok(value) => value
    Err(e) => fail("publish failed: " + e.message())
  }
  assert_true(report.run_id == "run-publish", msg="run id echoed")
  assert_true(report.target_count == 4, msg="every artifact published")
  assert_true(
    report.state_relative == wtxn_state_relative,
    msg="terminal marker echoed",
  )
  assert_false(report.cleanup_deferred, msg="cleanup finished")
  assert_true(
    report.recovered == @session.WorkspaceRecoveryOutcome::Clean,
    msg="a clean workspace needed no recovery",
  )
  assert_true(report.warnings().length() == 0, msg="no publish warnings")
  wtxn_assert_generation(dir, "v2")
  wtxn_assert_no_leftovers(dir)
}

///|
async test "commit rejects unsafe, duplicate and NUL artifacts before touching disk" {
  let dir = @fs.tmpdir(prefix="moonwiki-api-publish-bad-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let root = dir + "/workspace"
  let cases : Array[Array[@session.PublishArtifact]] = [
    [
      @session.PublishArtifact::{ relative: "../escape.md", content: "x\n", },
      @session.PublishArtifact::{
        relative: ".moonwiki/state.json",
        content: "{}",
      },
    ],
    [
      @session.PublishArtifact::{ relative: "a.md", content: "x\n", },
      @session.PublishArtifact::{ relative: "a.md", content: "y\n", },
      @session.PublishArtifact::{
        relative: ".moonwiki/state.json",
        content: "{}",
      },
    ],
    [
      @session.PublishArtifact::{ relative: "a.md", content: "nul\u{0}byte", },
      @session.PublishArtifact::{
        relative: ".moonwiki/state.json",
        content: "{}",
      },
    ],
  ]
  for artifacts in cases {
    match
      @session.commit_generation_artifacts_async(
        root, "run-bad", artifacts, wtxn_state_relative,
      ) {
      Ok(_) => fail("an invalid publish must be rejected")
      Err(e) =>
        assert_true(
          e is @session.SessionError::InvalidInput(_),
          msg="invalid publish input maps to InvalidInput: " + e.message(),
        )
    }
  }
  // A rejected publish is validated before the transaction exists: no workspace
  // directory and no transaction tree were created.
  assert_false(@fs.exists(root), msg="rejected publish touches no workspace")
}

///|
async test "commit keeps the previous version when a target cannot be applied" {
  let dir = @fs.tmpdir(prefix="moonwiki-api-publish-rollback-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  wtxn_seed(dir, "v1")
  // Block the parent directory of one artifact with a regular file: the
  // committed transaction cannot apply it and must roll the whole set back.
  wtxn_mkdir(dir + "/blocked")
  @fs.write_text(
    dir + "/blocked/keep.txt",
    "keep me\n",
    create_mode=@fs.CreateOrTruncate,
  ) catch {
    err => fail("cannot write blocker: " + err.to_string())
  }
  let artifacts : Array[@session.PublishArtifact] = [
    wtxn_artifact("blocked/page.md", "v1"),
    @session.PublishArtifact::{
      relative: "blocked",
      content: "a file cannot also be a page directory\n",
    },
    wtxn_artifact(wtxn_state_relative, "v2"),
  ]
  match
    @session.commit_generation_artifacts_async(
      dir, "run-blocked", artifacts, wtxn_state_relative,
    ) {
    Ok(_) => fail("the publish must fail when a target cannot be applied")
    Err(_) => ()
  }
  // Nothing was half-published: the previous state and its generation are
  // intact and the diagnostic scene is cleaned up.
  match wtxn_read_opt(dir + "/" + wtxn_state_relative) {
    Some(state) =>
      assert_true(state == wtxn_content(wtxn_state_relative, "v1"), msg=state)
    None => fail("previous state was lost")
  }
  wtxn_assert_generation(dir, "v1")
  wtxn_assert_no_leftovers(dir)
}

///|
async test "commit auto-recovers an interrupted publish before staging" {
  let dir = @fs.tmpdir(prefix="moonwiki-api-publish-recover-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  wtxn_seed(dir, "v1")
  wtxn_run_fault(dir, @local.CrashAfterCommitted)
  let report = match
    @session.commit_generation_artifacts_async(
      dir,
      "run-after-crash",
      wtxn_artifacts("v3"),
      wtxn_state_relative,
    ) {
    Ok(value) => value
    Err(e) => fail("publish after crash failed: " + e.message())
  }
  assert_true(
    report.recovered == @session.WorkspaceRecoveryOutcome::Completed,
    msg="begin rolled the interrupted commit forward first",
  )
  assert_true(
    report.warnings().length() > 0,
    msg="the automatic recovery is surfaced as a warning",
  )
  wtxn_assert_generation(dir, "v3")
  wtxn_assert_no_leftovers(dir)
}

// ---------------------------------------------------------------------------
// Workspace state integrity across crash recovery (architecture 7.1 / 7.2)
// ---------------------------------------------------------------------------

///|
async test "a tampered state target after a committed crash restores the previous generation" {
  let dir = @fs.tmpdir(prefix="moonwiki-api-state-tamper-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  wtxn_seed(dir, "v1")
  wtxn_run_fault(dir, @local.CrashBeforeDone)
  // An external actor rewrites the terminal state marker after the crash.
  @fs.write_text(
    dir + "/" + wtxn_state_relative,
    "{\"schema_version\":1,\"tampered\":true}\n",
    create_mode=@fs.CreateOrTruncate,
  ) catch {
    err => fail("cannot tamper with the state target: " + err.to_string())
  }
  let view = match @session.recover_workspace_async(dir) {
    Ok(view) => view
    Err(e) => fail("recovery failed: " + e.message())
  }
  assert_true(
    view.outcome == @session.WorkspaceRecoveryOutcome::Restored,
    msg="a tampered state target is rolled back to the previous generation",
  )
  // The plan (full rebuild) and the executed restore differ on purpose; the
  // view reports that divergence as a warning instead of hiding it.
  assert_true(
    wtxn_has_warning(view, "differs"),
    msg="the divergence between plan and executed outcome is surfaced",
  )
  // State never advanced: the whole workspace is back at v1.
  wtxn_assert_generation(dir, "v1")
  wtxn_assert_no_leftovers(dir)
}

///|
async test "a full rebuild verdict carries the explicit state rebuild path" {
  let dir = @fs.tmpdir(prefix="moonwiki-api-state-rebuild-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  wtxn_seed(dir, "v1")
  wtxn_run_fault(dir, @local.CrashBeforeStateRename)
  // Make completion impossible (staged state gone) and rollback impossible for
  // an applied artifact (its recovery backup is gone), so the only consistent
  // verdict is a full rebuild.
  @fs.remove(
    dir + "/.moonwiki/txn/staging/" + wtxn_state_relative,
    allow_missing=true,
  ) catch {
    err => fail("cannot remove staged state: " + err.to_string())
  }
  @fs.remove(dir + "/.moonwiki/txn/backup/wiki.md", allow_missing=true) catch {
    err => fail("cannot remove recovery backup: " + err.to_string())
  }
  let view = match @session.recover_workspace_async(dir) {
    Ok(view) => view
    Err(e) => fail("recovery failed: " + e.message())
  }
  match view.outcome {
    @session.WorkspaceRecoveryOutcome::FullRebuildRequired(_) =>
      assert_true(
        wtxn_has_warning(view, "full rebuild required"),
        msg="the warning names the full rebuild",
      )
    other =>
      fail(
        "expected FullRebuildRequired, got " +
        other.label() +
        " warnings=" +
        view.warnings.map(fn(line) { line }).join(" | "),
      )
  }
  assert_true(
    wtxn_has_warning(view, ".moonwiki/state.json"),
    msg="the warning carries the state rebuild path",
  )
  assert_true(
    wtxn_has_warning(view, "left untouched"),
    msg="the preserved scene is not silently deleted",
  )
  // The scene is preserved for diagnosis.
  assert_true(
    @fs.exists(dir + "/.moonwiki/txn/journal.log"),
    msg="journal preserved for diagnosis",
  )
}
// ---------------------------------------------------------------------------
// Task-6: concurrent writers / state isolation (architecture sections 7.2 / 9.3)
// ---------------------------------------------------------------------------
//
// Two writers on the same workspace must never interleave: the second writer is
// refused by the OS workspace lock (no waiting-and-stealing, no TTL expiry while
// the first is alive), and `.moonwiki/state.json` only ever advances from one
// complete generation to the next.

///|
/// Stage one full generation into an already-begun transaction.
async fn wtxn_stage_all(tx : @local.WorkspaceTxn, version : String) -> Unit {
  for relative in wtxn_targets() {
    match tx.stage(relative, wtxn_content(relative, version)) {
      Ok(_) => ()
      Err(e) => fail("stage " + relative + " failed: " + e.message())
    }
  }
}

///|
async test "a second writer is refused while the first publishes and never crosses its state" {
  let dir = @fs.tmpdir(prefix="moonwiki-api-two-writers-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  wtxn_seed(dir, "v1")
  let first = match @local.WorkspaceTxn::begin(dir, "run-writer-1") {
    Ok(value) => value
    Err(e) => fail("first writer begin failed: " + e.message())
  }
  wtxn_stage_all(first, "v2")
  // A second raw transaction and the session-level publish entry both observe
  // the live OS lock and are refused instead of interleaving writes.
  match @local.WorkspaceTxn::begin(dir, "run-writer-2") {
    Ok(second) => {
      second.abort()
      fail("a second live writer must be refused")
    }
    Err(e) => assert_true(e is @local.Locked(_), msg=e.message())
  }
  match
    @session.commit_generation_artifacts_async(
      dir,
      "run-writer-3",
      wtxn_artifacts("v3"),
      wtxn_state_relative,
    ) {
    Ok(_) => fail("the session publish must be refused while a writer is live")
    Err(e) => assert_true(e.message().contains("lock"), msg=e.message())
  }
  // The first writer is the only one allowed to advance the state.
  match first.commit(wtxn_state_relative) {
    Ok(_) => ()
    Err(e) => fail("first writer commit failed: " + e.message())
  }
  wtxn_assert_generation(dir, "v2")
  wtxn_assert_no_leftovers(dir)
  // No interleaved state: the next writer starts from a clean recovery and
  // publishes the following complete generation.
  let after = match @local.WorkspaceTxn::begin(dir, "run-writer-4") {
    Ok(value) => value
    Err(e) => fail("next writer begin failed: " + e.message())
  }
  assert_true(
    after.recovery().outcome == @local.RecoveryOutcome::Clean,
    msg="the finished publish leaves no state to recover",
  )
  wtxn_stage_all(after, "v3")
  match after.commit(wtxn_state_relative) {
    Ok(_) => ()
    Err(e) => fail("next writer commit failed: " + e.message())
  }
  wtxn_assert_generation(dir, "v3")
  wtxn_assert_no_leftovers(dir)
}

///|
async test "an active writer is never stolen by recovery retries or a TTL" {
  let dir = @fs.tmpdir(prefix="moonwiki-api-no-steal-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  wtxn_seed(dir, "v1")
  let writer = match @local.WorkspaceTxn::begin(dir, "run-hold") {
    Ok(value) => value
    Err(e) => fail("writer begin failed: " + e.message())
  }
  wtxn_stage_all(writer, "v2")
  // Recovery (the session-level "next run" path) must never force-release a
  // live writer: every attempt fails on the lock and the writer stays alive.
  let mut attempt = 0
  while attempt < 8 {
    match @session.recover_workspace_async(dir) {
      Ok(_) =>
        fail(
          "recovery must not steal an active writer (attempt " +
          attempt.to_string() +
          ")",
        )
      Err(e) => assert_true(e.message().contains("lock"), msg=e.message())
    }
    attempt = attempt + 1
  }
  assert_true(writer.is_active(), msg="the active writer still owns the lock")
  // Only the owner releases; its commit is the single state advance.
  match writer.commit(wtxn_state_relative) {
    Ok(_) => ()
    Err(e) => fail("writer commit failed: " + e.message())
  }
  wtxn_assert_generation(dir, "v2")
  wtxn_assert_no_leftovers(dir)
  // Once the owner released, the next recovery is a clean no-op.
  let view = match @session.recover_workspace_async(dir) {
    Ok(view) => view
    Err(e) => fail("recovery after release failed: " + e.message())
  }
  assert_true(
    view.outcome == @session.WorkspaceRecoveryOutcome::Clean,
    msg="the released workspace needs no recovery",
  )
}
