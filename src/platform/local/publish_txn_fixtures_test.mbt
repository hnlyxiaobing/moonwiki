// Shared fixtures for the durable publish-transaction tests.
//
// Every fixture lives under its own system temporary directory; nothing touches
// the network and no test depends on the developer machine layout.

///|
/// The `state.json` target used by the transaction fixtures (always applied last).
let txn_state_relative : String = ".moonwiki/state.json"

///|
/// One committed generation of files: state + wiki page + report + manifest.
fn txn_state_content(version : String) -> String {
  "{\"schema_version\":1,\"generation\":\"" +
  version +
  "\",\"complete\":true}\n"
}

///|
fn txn_wiki_content(version : String) -> String {
  "# Wiki\n\ngeneration " + version + "\n"
}

///|
fn txn_report_content(version : String) -> String {
  "{\"schema_version\":1,\"generation\":\"" + version + "\"}\n"
}

///|
fn txn_page_content(version : String) -> String {
  "# Page\n\ngeneration " + version + "\n"
}

///|
/// All relative targets of one generation, in the order the fixture stages them.
fn txn_targets() -> Array[String] {
  [txn_state_relative, "wiki.md", "report.json", "wiki/page.md"]
}

///|
fn txn_content_for(relative : String, version : String) -> String {
  if relative == txn_state_relative {
    txn_state_content(version)
  } else if relative == "wiki.md" {
    txn_wiki_content(version)
  } else if relative == "report.json" {
    txn_report_content(version)
  } else {
    txn_page_content(version)
  }
}

///|
async fn txn_write_new(path : String, content : String) -> Unit {
  @fs.write_text(path, content, create_mode=@fs.CreateNew) catch {
    err => fail("cannot write " + path + ": " + err.to_string())
  }
}

///|
/// Seed a complete "previous version" (generation 1) in `dir`.
async fn txn_seed_old(dir : String) -> Unit {
  @fs.mkdir(dir + "/.moonwiki", recursive=true, allow_existing=true) catch {
    err => fail("cannot create workspace: " + err.to_string())
  }
  @fs.mkdir(dir + "/wiki", recursive=true, allow_existing=true) catch {
    err => fail("cannot create workspace: " + err.to_string())
  }
  for relative in txn_targets() {
    txn_write_new(dir + "/" + relative, txn_content_for(relative, "v1"))
  }
}

///|
async fn txn_begin_or_fail(
  dir : String,
  run_id : String,
  fault~ : @local.TxnFault = @local.NoFault,
) -> @local.WorkspaceTxn {
  match @local.WorkspaceTxn::begin(dir, run_id, fault~) {
    Ok(tx) => tx
    Err(e) => fail("begin failed: " + e.message())
  }
}

///|
async fn txn_stage_or_fail(
  tx : @local.WorkspaceTxn,
  relative : String,
  content : String,
) -> Unit {
  match tx.stage(relative, content) {
    Ok(_) => ()
    Err(e) => fail("stage of " + relative + " failed: " + e.message())
  }
}

///|
/// Stage every target of a generation.
async fn txn_stage_generation(
  tx : @local.WorkspaceTxn,
  version : String,
) -> Unit {
  for relative in txn_targets() {
    txn_stage_or_fail(tx, relative, txn_content_for(relative, version))
  }
}

///|
async fn txn_commit_or_fail(
  tx : @local.WorkspaceTxn,
  state_relative : String,
) -> @local.CommitReport {
  match tx.commit(state_relative) {
    Ok(report) => report
    Err(e) => fail("commit failed: " + e.message())
  }
}

///|
async fn txn_commit_error(
  tx : @local.WorkspaceTxn,
  state_relative : String,
) -> @local.TxnError {
  match tx.commit(state_relative) {
    Ok(_) => fail("commit must fail")
    Err(e) => e
  }
}

///|
async fn txn_recover_or_fail(dir : String) -> @local.RecoveryReport {
  match @local.recover_root(dir) {
    Ok(report) => report
    Err(e) => fail("recovery failed: " + e.message())
  }
}

///|
async fn txn_read_opt(path : String) -> String? {
  let raw = @fs.read_binary(path) catch { _ => return None }
  Some(@utf8.decode_lossy(raw))
}

///|
fn txn_txn_dir(dir : String) -> String {
  dir + "/.moonwiki/txn"
}

///|
async fn txn_assert_content(path : String, expected : String) -> Unit {
  match txn_read_opt(path) {
    Some(text) =>
      assert_true(
        text == expected,
        msg="content mismatch at " + path + ": " + text,
      )
    None => fail("missing file: " + path)
  }
}

///|
fn txn_staging_path(dir : String, relative : String) -> String {
  txn_txn_dir(dir) + "/staging/" + relative
}

///|
fn txn_backup_path(dir : String, relative : String) -> String {
  txn_txn_dir(dir) + "/backup/" + relative
}

///|
fn txn_journal_path(dir : String) -> String {
  txn_txn_dir(dir) + "/journal.log"
}

///|
/// Assert that every target still holds generation 1.
async fn txn_assert_old(dir : String) -> Unit {
  for relative in txn_targets() {
    match txn_read_opt(dir + "/" + relative) {
      Some(text) =>
        assert_true(
          text == txn_content_for(relative, "v1"),
          msg="target not restored to v1: " + relative + " -> " + text,
        )
      None => fail("missing v1 target: " + relative)
    }
  }
}

///|
/// Assert that every target holds the given generation.
async fn txn_assert_new(dir : String, version : String) -> Unit {
  for relative in txn_targets() {
    match txn_read_opt(dir + "/" + relative) {
      Some(text) =>
        assert_true(
          text == txn_content_for(relative, version),
          msg="target not at " + version + ": " + relative + " -> " + text,
        )
      None => fail("missing " + version + " target: " + relative)
    }
  }
}

///|
/// Assert that no staging/backup/journal leftovers remain and no torn temp file
/// is visible anywhere under the published targets.
async fn txn_assert_no_leftovers(dir : String) -> Unit {
  assert_false(
    @fs.exists(txn_txn_dir(dir) + "/staging"),
    msg="staging left over",
  )
  assert_false(@fs.exists(txn_txn_dir(dir) + "/backup"), msg="backup left over")
  assert_false(@fs.exists(txn_journal_path(dir)), msg="journal left over")
  assert_false(
    @fs.exists(txn_journal_path(dir) + ".tmp"),
    msg="journal temp left over",
  )
  for relative in txn_targets() {
    assert_false(
      @fs.exists(dir + "/" + relative + ".moonwiki-tmp"),
      msg="torn temp file next to " + relative,
    )
  }
}

///|
/// Stable label for one recovery outcome (test diagnostics only).
fn txn_outcome_label(outcome : @local.RecoveryOutcome) -> String {
  match outcome {
    @local.Clean => "Clean"
    @local.RolledBack => "RolledBack"
    @local.Completed => "Completed"
    @local.Restored => "Restored"
    @local.FullRebuildRequired(reason) => "FullRebuildRequired(" + reason + ")"
  }
}

///|
/// Stable label for one injected transaction fault (test diagnostics only).
///
/// Shared by the crash-recovery and the write/rename failure matrices so a
/// failed row always names the exact deterministic fault.
fn txn_fault_label(fault : @local.TxnFault) -> String {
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
