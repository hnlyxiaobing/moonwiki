// Blackbox L1/L4-style offline tests for the durable publish transaction:
// contract, deterministic disk-full/rename failures, and workspace-lock
// contention. Crash-recovery scenarios live in `publish_txn_recovery_test.mbt`.

///|
async test "publish transaction commits every target and cleans its private tree" {
  let dir = temp_dir("moonwiki-txn-commit-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  txn_seed_old(dir)
  let tx = txn_begin_or_fail(dir, "run-2")
  txn_stage_generation(tx, "v2")
  let report = txn_commit_or_fail(tx, txn_state_relative)
  assert_true(
    report.outcome == @local.CommitOutcome::Completed,
    msg="completed publish",
  )
  inspect(report.run_id, content="run-2")
  inspect(report.target_count, content="4")
  inspect(report.state_relative, content=txn_state_relative)
  txn_assert_new(dir, "v2")
  txn_assert_no_leftovers(dir)
}

///|
async test "publish transaction creates a workspace that does not exist yet" {
  let dir = temp_dir("moonwiki-txn-fresh-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let workspace = dir + "/workspace"
  let tx = txn_begin_or_fail(workspace, "run-1")
  txn_stage_or_fail(tx, txn_state_relative, txn_state_content("v2"))
  txn_stage_or_fail(tx, "wiki.md", txn_wiki_content("v2"))
  let report = txn_commit_or_fail(tx, txn_state_relative)
  inspect(report.target_count, content="2")
  txn_assert_content(
    workspace + "/" + txn_state_relative,
    txn_state_content("v2"),
  )
  txn_assert_content(workspace + "/wiki.md", txn_wiki_content("v2"))
  txn_assert_no_leftovers(workspace)
}

///|
async test "publish transaction rejects unsafe and duplicate targets" {
  let dir = temp_dir("moonwiki-txn-targets-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let tx = txn_begin_or_fail(dir, "run-2")
  match tx.stage("../escape.md", "x\n") {
    Ok(_) => fail("traversal must be rejected")
    Err(e) => assert_true(e is @local.InvalidTarget(_), msg=e.message())
  }
  match tx.stage("CON", "x\n") {
    Ok(_) => fail("reserved name must be rejected")
    Err(e) => assert_true(e is @local.InvalidTarget(_), msg=e.message())
  }
  txn_stage_or_fail(tx, "wiki.md", txn_wiki_content("v2"))
  match tx.stage("wiki.md", "other\n") {
    Ok(_) => fail("duplicate target must be rejected")
    Err(e) => assert_true(e is @local.DuplicateTarget(_), msg=e.message())
  }
  assert_true(tx.target_count() == 1, msg="rejected targets are not staged")
  tx.abort()
}

///|
async test "publish transaction rejects CRLF and NUL artifact content" {
  let dir = temp_dir("moonwiki-txn-content-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let tx = txn_begin_or_fail(dir, "run-2")
  match tx.stage("crlf.md", "line1\r\nline2\r\n") {
    Ok(_) => fail("CRLF must be rejected: artifacts are LF-only")
    Err(e) => assert_true(e is @local.InvalidContent(_), msg=e.message())
  }
  match tx.stage("binary.md", "before\u{0}after") {
    Ok(_) => fail("NUL byte must be rejected")
    Err(e) => assert_true(e is @local.InvalidContent(_), msg=e.message())
  }
  assert_true(tx.target_count() == 0, msg="rejected content is not staged")
  tx.abort()
}

///|
async test "publish transaction requires a staged state target" {
  let dir = temp_dir("moonwiki-txn-state-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  txn_seed_old(dir)
  let tx = txn_begin_or_fail(dir, "run-2")
  txn_stage_generation(tx, "v2")
  match tx.commit(".moonwiki/missing.json") {
    Ok(_) => fail("missing state target must be rejected")
    Err(e) => assert_true(e is @local.MissingStateTarget(_), msg=e.message())
  }
  tx.abort()
  txn_assert_old(dir)
  txn_assert_no_leftovers(dir)
}

///|
async test "publish transaction rejects commit without staged artifacts" {
  let dir = temp_dir("moonwiki-txn-empty-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let tx = txn_begin_or_fail(dir, "run-2")
  match tx.commit(txn_state_relative) {
    Ok(_) => fail("empty commit must be rejected")
    Err(e) => assert_true(e is @local.InvalidContent(_), msg=e.message())
  }
  tx.abort()
}

///|
async test "publish transaction validates the run id" {
  let dir = temp_dir("moonwiki-txn-runid-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  match @local.WorkspaceTxn::begin(dir, "") {
    Ok(_) => fail("empty run id must be rejected")
    Err(e) => assert_true(e is @local.InvalidRunId(_), msg=e.message())
  }
  match @local.WorkspaceTxn::begin(dir, "bad\nrun") {
    Ok(_) => fail("control characters in run id must be rejected")
    Err(e) => assert_true(e is @local.InvalidRunId(_), msg=e.message())
  }
}

///|
async test "abort discards staged work and leaves the previous version intact" {
  let dir = temp_dir("moonwiki-txn-abort-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  txn_seed_old(dir)
  let tx = txn_begin_or_fail(dir, "run-2")
  txn_stage_generation(tx, "v2")
  assert_true(tx.target_count() == 4, msg="staged targets visible")
  tx.abort()
  assert_false(tx.is_active(), msg="abort releases the transaction")
  txn_assert_old(dir)
  txn_assert_no_leftovers(dir)
  // Abort is idempotent.
  tx.abort()
}

// ---------------------------------------------------------------------------
// Deterministic failure injection (disk full, rename failure)
// ---------------------------------------------------------------------------

///|
async fn txn_assert_stage_failure_keeps_old(
  dir : String,
  fault : @local.TxnFault,
) -> Unit {
  let tx = txn_begin_or_fail(dir, "run-2", fault~)
  match tx.stage(txn_state_relative, txn_state_content("v2")) {
    Ok(_) => fail("injected stage failure must fail")
    Err(e) => assert_true(e is @local.InjectedFault(_), msg=e.message())
  }
  tx.abort()
  txn_assert_old(dir)
  txn_assert_no_leftovers(dir)
}

///|
async test "simulated disk-full during staging leaves no half file" {
  let dir = temp_dir("moonwiki-txn-fail-stage-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  txn_seed_old(dir)
  txn_assert_stage_failure_keeps_old(dir, @local.FailStageWrite)
}

///|
async fn txn_assert_commit_failure_keeps_old(
  dir : String,
  fault : @local.TxnFault,
) -> @local.TxnError {
  let tx = txn_begin_or_fail(dir, "run-2", fault~)
  txn_stage_generation(tx, "v2")
  let error = txn_commit_error(tx, txn_state_relative)
  txn_assert_old(dir)
  txn_assert_no_leftovers(dir)
  error
}

///|
async test "simulated disk-full while writing recovery backups keeps the old version" {
  let dir = temp_dir("moonwiki-txn-fail-backup-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  txn_seed_old(dir)
  let error = txn_assert_commit_failure_keeps_old(dir, @local.FailBackupWrite)
  assert_true(error is @local.InjectedFault(_), msg=error.message())
}

///|
async test "journal prepared failure keeps the old version intact" {
  let dir = temp_dir("moonwiki-txn-fail-journal-prepared-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  txn_seed_old(dir)
  let error = txn_assert_commit_failure_keeps_old(
    dir,
    @local.FailJournalPrepared,
  )
  assert_true(error is @local.InjectedFault(_), msg=error.message())
}

///|
async test "journal committed failure keeps the old version intact" {
  let dir = temp_dir("moonwiki-txn-fail-journal-committed-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  txn_seed_old(dir)
  let error = txn_assert_commit_failure_keeps_old(
    dir,
    @local.FailJournalCommitted,
  )
  assert_true(error is @local.InjectedFault(_), msg=error.message())
}

///|
async test "rename failure after a partial apply rolls every target back" {
  let dir = temp_dir("moonwiki-txn-fail-rename-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  txn_seed_old(dir)
  // Apply order is wiki.md, report.json, wiki/page.md, then state last. Fail the
  // second artifact rename after the first one was already applied.
  let error = txn_assert_commit_failure_keeps_old(
    dir,
    @local.FailApplyRename(1),
  )
  assert_true(error is @local.InjectedFault(_), msg=error.message())
  // The next recovery pass finds a clean workspace and reconstructs nothing.
  let report = txn_recover_or_fail(dir)
  assert_true(
    report.outcome == @local.RecoveryOutcome::Clean,
    msg="clean after rollback",
  )
  txn_assert_old(dir)
}

///|
async test "state rename failure keeps the previous state and artifacts" {
  let dir = temp_dir("moonwiki-txn-fail-state-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  txn_seed_old(dir)
  let error = txn_assert_commit_failure_keeps_old(dir, @local.FailStateRename)
  assert_true(error is @local.InjectedFault(_), msg=error.message())
}

///|
async test "tampered staging is detected and the previous version restored" {
  let dir = temp_dir("moonwiki-txn-tampered-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  txn_seed_old(dir)
  let tx = txn_begin_or_fail(dir, "run-2")
  txn_stage_generation(tx, "v2")
  // Corrupt one staged file behind the transaction's back.
  @fs.write_text(
    txn_staging_path(dir, "wiki.md"),
    "tampered\n",
    create_mode=@fs.CreateOrTruncate,
  ) catch {
    err => fail("cannot tamper staging: " + err.to_string())
  }
  let error = txn_commit_error(tx, txn_state_relative)
  assert_true(error is @local.HashMismatch(_), msg=error.message())
  txn_assert_old(dir)
  txn_assert_no_leftovers(dir)
}

///|
async test "an existing directory target is rejected without touching it" {
  let dir = temp_dir("moonwiki-txn-dir-target-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  txn_seed_old(dir)
  @fs.remove(dir + "/wiki.md", allow_missing=true) catch {
    err => fail("cannot remove seeded file: " + err.to_string())
  }
  @fs.mkdir(dir + "/wiki.md", recursive=true, allow_existing=true) catch {
    err => fail("cannot create conflicting directory: " + err.to_string())
  }
  let tx = txn_begin_or_fail(dir, "run-2")
  txn_stage_generation(tx, "v2")
  let error = txn_commit_error(tx, txn_state_relative)
  assert_true(error is @local.UnsafeTarget(_), msg=error.message())
  assert_true(
    @fs.exists(dir + "/wiki.md"),
    msg="conflicting directory untouched",
  )
  txn_assert_no_leftovers(dir)
}

///|
async test "a symlink/reparse point on the target path is not followed" {
  let dir = temp_dir("moonwiki-txn-symlink-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  txn_seed_old(dir)
  let outside = dir + "/outside"
  @fs.mkdir(outside, recursive=true, allow_existing=true) catch {
    err => fail("cannot create outside dir: " + err.to_string())
  }
  // On Windows this creates an NTFS junction (no admin privilege needed); if
  // the platform refuses, the fixture cannot run here and is skipped.
  @fs.symlink(target=outside, dir + "/wiki-link") catch {
    _ => return
  }
  let tx = txn_begin_or_fail(dir, "run-2")
  txn_stage_or_fail(tx, "wiki-link/page.md", "# Page\n\nescape attempt\n")
  txn_stage_or_fail(tx, txn_state_relative, txn_state_content("v2"))
  let error = txn_commit_error(tx, txn_state_relative)
  assert_true(error is @local.UnsafeTarget(_), msg=error.message())
  assert_false(
    @fs.exists(outside + "/page.md"),
    msg="link target must not be written",
  )
}

// ---------------------------------------------------------------------------
// Workspace lock contention
// ---------------------------------------------------------------------------

///|
async test "a second writer is refused while the first holds the workspace lock" {
  let dir = temp_dir("moonwiki-txn-lock-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  txn_seed_old(dir)
  let first = txn_begin_or_fail(dir, "run-first")
  txn_stage_generation(first, "v2")
  match @local.WorkspaceTxn::begin(dir, "run-second") {
    Ok(_) => fail("second writer must be refused")
    Err(e) => assert_true(e is @local.Locked(_), msg=e.message())
  }
  match @local.recover_root(dir) {
    Ok(_) => fail("recovery must not run while a writer holds the lock")
    Err(e) => assert_true(e is @local.Locked(_), msg=e.message())
  }
  // The blocked writer did not interleave any content into the workspace.
  txn_assert_old(dir)
  let report = txn_commit_or_fail(first, txn_state_relative)
  inspect(report.run_id, content="run-first")
  txn_assert_new(dir, "v2")
  // Once released, a new writer can publish the next generation.
  let second = txn_begin_or_fail(dir, "run-second")
  txn_stage_generation(second, "v1")
  let report_two = txn_commit_or_fail(second, txn_state_relative)
  inspect(report_two.run_id, content="run-second")
  txn_assert_new(dir, "v1")
  txn_assert_no_leftovers(dir)
}

// ---------------------------------------------------------------------------
// Recovery input validation
// ---------------------------------------------------------------------------

///|
async test "recovery discards a stale staging tree without a journal" {
  let dir = temp_dir("moonwiki-txn-stale-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  txn_seed_old(dir)
  @fs.mkdir(txn_txn_dir(dir) + "/staging", recursive=true, allow_existing=true) catch {
    err => fail("cannot create stale staging dir: " + err.to_string())
  }
  txn_write_new(txn_staging_path(dir, "wiki.md"), txn_wiki_content("v2"))
  let report = txn_recover_or_fail(dir)
  assert_true(
    report.outcome == @local.RecoveryOutcome::RolledBack,
    msg="stale staging is rolled back",
  )
  txn_assert_old(dir)
  txn_assert_no_leftovers(dir)
  let second = txn_recover_or_fail(dir)
  assert_true(
    second.outcome == @local.RecoveryOutcome::Clean,
    msg="second recovery is clean",
  )
}

///|
async test "recovery reports a corrupt journal and preserves the scene" {
  let dir = temp_dir("moonwiki-txn-corrupt-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  txn_seed_old(dir)
  @fs.mkdir(txn_txn_dir(dir), recursive=true, allow_existing=true) catch {
    err => fail("cannot create txn dir: " + err.to_string())
  }
  txn_write_new(txn_journal_path(dir), "not a valid journal line\n")
  match @local.recover_root(dir) {
    Ok(_) => fail("corrupt journal must be reported")
    Err(e) => {
      assert_true(e is @local.CorruptJournal(_), msg=e.message())
      assert_true(@fs.exists(txn_journal_path(dir)), msg="scene preserved")
    }
  }
}
