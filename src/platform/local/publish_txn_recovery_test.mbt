// Blackbox L1/L4-style offline crash-recovery tests for the durable publish
// transaction.
//
// A crash is modelled deterministically through `TxnFault::Crash*` injection
// points: the transaction releases the OS lock exactly as process exit would and
// leaves journal/staging/backup on disk (no real process is killed). The
// recovery entry point must then produce one of the two self-consistent
// outcomes: the previous version stays complete (rollback) or the committed
// version is completed (roll forward). It must never expose a half JSON file,
// advance state before the artifacts, or leave staging behind.

///|
async fn crash_workspace(prefix : String, fault : @local.TxnFault) -> String {
  let dir = temp_dir(prefix)
  txn_seed_old(dir)
  let tx = txn_begin_or_fail(dir, "run-2", fault~)
  txn_stage_generation(tx, "v2")
  // Crash points inside staging/commit make the commit call fail; a crash point
  // before those phases is triggered by an earlier call and never reaches here.
  match tx.commit(txn_state_relative) {
    Ok(_) => fail("injected crash must not commit successfully")
    Err(e) => assert_true(e is @local.SimulatedCrash(_), msg=e.message())
  }
  assert_false(tx.is_active(), msg="crash releases the workspace lock")
  dir
}

///|
async test "crash while staging artifacts keeps the old version and state" {
  let dir = temp_dir("moonwiki-crash-staging-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  txn_seed_old(dir)
  let tx = txn_begin_or_fail(dir, "run-2", fault=@local.CrashDuringStaging)
  match tx.stage("wiki.md", txn_wiki_content("v2")) {
    Ok(_) => fail("injected crash must not return Ok")
    Err(e) => assert_true(e is @local.SimulatedCrash(_), msg=e.message())
  }
  // Old version is still complete and the state did not advance.
  txn_assert_old(dir)
  let report = txn_recover_or_fail(dir)
  assert_true(
    report.outcome == @local.RecoveryOutcome::RolledBack,
    msg="artifacts-phase crash is rolled back",
  )
  txn_assert_old(dir)
  txn_assert_no_leftovers(dir)
}

///|
async test "crash after two artifacts were staged rolls the staging tree back" {
  let dir = temp_dir("moonwiki-crash-staged-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  txn_seed_old(dir)
  let tx = txn_begin_or_fail(dir, "run-2", fault=@local.CrashAfterStage(1))
  txn_stage_or_fail(tx, txn_state_relative, txn_state_content("v2"))
  match tx.stage("wiki.md", txn_wiki_content("v2")) {
    Ok(_) => fail("injected crash must not return Ok")
    Err(e) => assert_true(e is @local.SimulatedCrash(_), msg=e.message())
  }
  // Staging holds two new artifacts, but no target was touched.
  txn_assert_old(dir)
  let report = txn_recover_or_fail(dir)
  assert_true(
    report.outcome == @local.RecoveryOutcome::RolledBack,
    msg="partial staging is rolled back",
  )
  txn_assert_old(dir)
  txn_assert_no_leftovers(dir)
}

///|
async test "crash after the prepared journal record rolls back before commit" {
  let dir = crash_workspace(
    "moonwiki-crash-prepared-",
    @local.CrashAfterPrepared,
  )
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  assert_true(@fs.exists(txn_journal_path(dir)), msg="journal written")
  txn_assert_old(dir)
  let report = txn_recover_or_fail(dir)
  assert_true(
    report.outcome == @local.RecoveryOutcome::RolledBack,
    msg="prepared-but-not-committed is rolled back",
  )
  txn_assert_old(dir)
  txn_assert_no_leftovers(dir)
}

///|
async test "crash after committed is rolled forward to the new version" {
  let dir = crash_workspace(
    "moonwiki-crash-committed-",
    @local.CrashAfterCommitted,
  )
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  // The durability point was recorded but nothing was applied yet.
  txn_assert_old(dir)
  let report = txn_recover_or_fail(dir)
  assert_true(
    report.outcome == @local.RecoveryOutcome::Completed,
    msg="committed transaction is completed",
  )
  inspect(report.run_id, content="run-2")
  inspect(report.target_count, content="4")
  txn_assert_new(dir, "v2")
  txn_assert_no_leftovers(dir)
}

///|
async test "crash after a partial apply is rolled forward" {
  let dir = crash_workspace(
    "moonwiki-crash-partial-",
    @local.CrashAfterApply(1),
  )
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let report = txn_recover_or_fail(dir)
  assert_true(
    report.outcome == @local.RecoveryOutcome::Completed,
    msg="partially applied commit is completed",
  )
  txn_assert_new(dir, "v2")
  txn_assert_no_leftovers(dir)
}

///|
async test "manifest/report applied but state not written recovers consistently" {
  let dir = crash_workspace(
    "moonwiki-crash-state-",
    @local.CrashBeforeStateRename,
  )
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  // Before recovery: wiki/report are new, state is still the old one.
  txn_assert_content(dir + "/wiki.md", txn_wiki_content("v2"))
  txn_assert_content(dir + "/" + txn_state_relative, txn_state_content("v1"))
  let report = txn_recover_or_fail(dir)
  assert_true(
    report.outcome == @local.RecoveryOutcome::Completed,
    msg="committed transaction is completed",
  )
  // The state target is applied last, so recovery finishes it and the
  // workspace is fully self-consistent afterwards.
  txn_assert_new(dir, "v2")
  txn_assert_no_leftovers(dir)
  let again = txn_recover_or_fail(dir)
  assert_true(
    again.outcome == @local.RecoveryOutcome::Clean,
    msg="recovery is idempotent",
  )
}

///|
async test "crash before the done record is verified and completed" {
  let dir = crash_workspace("moonwiki-crash-done-", @local.CrashBeforeDone)
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  txn_assert_new(dir, "v2")
  let report = txn_recover_or_fail(dir)
  assert_true(
    report.outcome == @local.RecoveryOutcome::Completed,
    msg="verified commit is completed",
  )
  txn_assert_new(dir, "v2")
  txn_assert_no_leftovers(dir)
}

///|
async test "crash during cleanup only removes leftovers" {
  let dir = crash_workspace(
    "moonwiki-crash-cleanup-",
    @local.CrashDuringCleanup,
  )
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  txn_assert_new(dir, "v2")
  let report = txn_recover_or_fail(dir)
  assert_true(
    report.outcome == @local.RecoveryOutcome::Completed,
    msg="cleanup-only recovery",
  )
  txn_assert_new(dir, "v2")
  txn_assert_no_leftovers(dir)
}

///|
async test "an unrecoverable committed set restores the previous version" {
  let dir = crash_workspace(
    "moonwiki-crash-restore-",
    @local.CrashBeforeStateRename,
  )
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  // The staged state file is gone, so the commit cannot be completed; the
  // recovery backups still hold the previous version of every applied artifact.
  @fs.remove(txn_staging_path(dir, txn_state_relative), allow_missing=true) catch {
    err => fail("cannot remove staged state: " + err.to_string())
  }
  let report = txn_recover_or_fail(dir)
  assert_true(
    report.outcome == @local.RecoveryOutcome::Restored,
    msg="previous version restored",
  )
  txn_assert_old(dir)
  txn_assert_no_leftovers(dir)
}

///|
async test "inconsistent committed state reports FullRebuildRequired and preserves evidence" {
  let dir = crash_workspace(
    "moonwiki-crash-rebuild-",
    @local.CrashBeforeStateRename,
  )
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  @fs.remove(txn_staging_path(dir, txn_state_relative), allow_missing=true) catch {
    err => fail("cannot remove staged state: " + err.to_string())
  }
  // Also destroy the recovery backup of an already applied artifact, so neither
  // roll-forward nor rollback can establish a consistent version.
  @fs.remove(txn_backup_path(dir, "wiki.md"), allow_missing=true) catch {
    err => fail("cannot remove backup: " + err.to_string())
  }
  let report = txn_recover_or_fail(dir)
  assert_true(
    report.outcome is @local.FullRebuildRequired(_),
    msg="recovery must ask for a full rebuild",
  )
  // The scene is preserved for diagnosis instead of being silently deleted.
  assert_true(@fs.exists(txn_journal_path(dir)), msg="journal preserved")
}

///|
async test "a new transaction auto-recovers an interrupted committed transaction" {
  let dir = crash_workspace("moonwiki-crash-begin-", @local.CrashAfterCommitted)
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  // The next run must not overwrite blindly: begin recovers first, then stages.
  let tx = txn_begin_or_fail(dir, "run-3")
  let recovered = tx.recovery()
  assert_true(
    recovered.outcome == @local.RecoveryOutcome::Completed,
    msg="begin recovers the interrupted commit",
  )
  txn_assert_new(dir, "v2")
  txn_stage_generation(tx, "v1")
  let report = txn_commit_or_fail(tx, txn_state_relative)
  inspect(report.run_id, content="run-3")
  txn_assert_new(dir, "v1")
  txn_assert_no_leftovers(dir)
}

///|
async test "state never advances before the artifacts on a mid-commit rollback" {
  let dir = crash_workspace(
    "moonwiki-crash-rollback-",
    @local.CrashBeforeStateRename,
  )
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  // Force the rollback path by removing the staged state, then tamper with the
  // first applied artifact so it no longer holds the digest the transaction
  // staged. The recovery backup still contains the previous version.
  @fs.remove(txn_staging_path(dir, txn_state_relative), allow_missing=true) catch {
    err => fail("cannot remove staged state: " + err.to_string())
  }
  @fs.write_text(
    dir + "/wiki.md",
    "externally modified\n",
    create_mode=@fs.CreateOrTruncate,
  ) catch {
    err => fail("cannot modify applied artifact: " + err.to_string())
  }
  let report = txn_recover_or_fail(dir)
  assert_true(
    report.outcome == @local.RecoveryOutcome::Restored,
    msg="tampered artifacts are rolled back from the recovery backup",
  )
  // The state never advanced: the whole workspace is back at generation 1.
  txn_assert_old(dir)
  txn_assert_no_leftovers(dir)
}

// ---------------------------------------------------------------------------
// State target integrity (architecture sections 7.1 / 7.2)
// ---------------------------------------------------------------------------

///|
async test "a tampered state target after a committed crash is restored (hash mismatch)" {
  let dir = crash_workspace(
    "moonwiki-crash-state-tamper-",
    @local.CrashBeforeDone,
  )
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  // Every target (including the new state) was applied; an external actor then
  // rewrites the state file so it matches neither the committed nor the
  // previous digest. The transaction must not accept it: the previous version
  // is restored from the recovery backup.
  @fs.write_text(
    dir + "/" + txn_state_relative,
    "{\"schema_version\":1,\"tampered\":true}\n",
    create_mode=@fs.CreateOrTruncate,
  ) catch {
    err => fail("cannot tamper with the state target: " + err.to_string())
  }
  let report = txn_recover_or_fail(dir)
  assert_true(
    report.outcome == @local.RecoveryOutcome::Restored,
    msg="a tampered state target is rolled back to the previous version",
  )
  // The whole workspace is back at generation 1: state never advances past an
  // unverified artifact set.
  txn_assert_old(dir)
  txn_assert_no_leftovers(dir)
}

///|
async test "the recovered state target is the last version the transaction verified" {
  let dir = crash_workspace(
    "moonwiki-crash-state-last-",
    @local.CrashBeforeStateRename,
  )
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  // Before recovery the artifacts are already the new generation but the state
  // is still the old one, which is exactly the no-half-published-state rule.
  txn_assert_content(dir + "/wiki.md", txn_wiki_content("v2"))
  txn_assert_content(dir + "/" + txn_state_relative, txn_state_content("v1"))
  let report = txn_recover_or_fail(dir)
  assert_true(
    report.outcome == @local.RecoveryOutcome::Completed,
    msg="recovery completes the committed transaction",
  )
  txn_assert_content(dir + "/" + txn_state_relative, txn_state_content("v2"))
  txn_assert_no_leftovers(dir)
}
// ---------------------------------------------------------------------------
// Task-6: injected write-failure / rename-failure matrix
// ---------------------------------------------------------------------------
//
// Disk-full and permission failures are modelled through the deterministic
// `TxnFault::Fail*` injection points (a real full disk or an ACL change is not
// exercised on the shared host; that stays `unverified`). Rename failures use
// the same mechanism. Every row asserts the same guarantee: no half file is
// ever published, the previous generation stays complete, the workspace lock is
// released, and the next recovery pass is a clean no-op -- state never advances
// past an unverified artifact set.

///|
/// Stage one full generation and drive `commit` with an injected write/rename
/// failure; the failure must be reported as an injected fault (never a success),
/// release the workspace lock, and leave the previous generation intact.
async fn fail_commit_workspace(
  prefix : String,
  fault : @local.TxnFault,
) -> String {
  let dir = temp_dir(prefix)
  txn_seed_old(dir)
  let tx = txn_begin_or_fail(dir, "run-fail", fault~)
  txn_stage_generation(tx, "v2")
  match tx.commit(txn_state_relative) {
    Ok(_) => fail("injected failure must not commit: " + txn_fault_label(fault))
    Err(e) =>
      assert_true(
        e is @local.InjectedFault(_),
        msg=txn_fault_label(fault) + ": " + e.message(),
      )
  }
  assert_false(
    tx.is_active(),
    msg="a failed commit releases the workspace lock: " + txn_fault_label(fault),
  )
  dir
}

///|
async test "disk-full staging write leaves the previous generation and no torn file" {
  let dir = temp_dir("moonwiki-fail-stage-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  txn_seed_old(dir)
  let tx = txn_begin_or_fail(dir, "run-fail", fault=@local.FailStageWrite)
  match tx.stage("wiki.md", txn_wiki_content("v2")) {
    Ok(_) => fail("the staging write must fail")
    Err(e) =>
      assert_true(
        e is @local.InjectedFault(_),
        msg="stage fault: " + e.message(),
      )
  }
  // The staging fault leaves the live transaction to the caller: aborting it
  // must leave no staging/backup/journal and must not touch any target.
  tx.abort()
  txn_assert_old(dir)
  txn_assert_no_leftovers(dir)
  let report = txn_recover_or_fail(dir)
  assert_true(
    report.outcome == @local.RecoveryOutcome::Clean,
    msg="after a staging failure the workspace needs no recovery",
  )
}

///|
async test "write/rename failure matrix never publishes a half generation" {
  let faults : Array[@local.TxnFault] = [
    @local.FailBackupWrite,
    @local.FailJournalPrepared,
    @local.FailJournalCommitted,
    @local.FailApplyRename(0),
    @local.FailApplyRename(1),
    @local.FailApplyRename(2),
    @local.FailStateRename,
  ]
  for fault in faults {
    let dir = fail_commit_workspace("moonwiki-fail-commit-", fault)
    // No target holds new generation content and the old generation is intact:
    // no half file, no mixed old/new set.
    txn_assert_old(dir)
    txn_assert_no_leftovers(dir)
    let report = txn_recover_or_fail(dir)
    assert_true(
      report.outcome == @local.RecoveryOutcome::Clean,
      msg="failed transaction leaves nothing to recover: " +
        txn_fault_label(fault) +
        " -> " +
        txn_outcome_label(report.outcome),
    )
    @fs.remove(dir, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  }
}

///|
async test "a rename failure that applies some artifacts rolls the whole set back" {
  let dir = fail_commit_workspace(
    "moonwiki-fail-rename-",
    @local.FailApplyRename(1),
  )
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  // The first artifact was already applied when the second rename failed; the
  // rollback must restore it from the recovery backup so the state target is
  // never advanced and the workspace is one complete generation again.
  txn_assert_old(dir)
  txn_assert_no_leftovers(dir)
  // A later transaction starts cleanly on the rolled-back workspace.
  let tx = txn_begin_or_fail(dir, "run-after-failure")
  assert_true(
    tx.recovery().outcome == @local.RecoveryOutcome::Clean,
    msg="the rolled-back scene needs no recovery",
  )
  txn_stage_generation(tx, "v2")
  let report = txn_commit_or_fail(tx, txn_state_relative)
  inspect(report.run_id, content="run-after-failure")
  txn_assert_new(dir, "v2")
  txn_assert_no_leftovers(dir)
}
