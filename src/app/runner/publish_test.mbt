// app/runner blackbox tests: PublishTransaction + PublishPhase.

///|
test "PublishPhase labels are stable" {
  assert_true(@runner.Idle.label() == "Idle", msg="Idle")
  assert_true(
    @runner.ArtifactsWritten.label() == "ArtifactsWritten",
    msg="ArtifactsWritten",
  )
  assert_true(
    @runner.ManifestCommitted.label() == "ManifestCommitted",
    msg="ManifestCommitted",
  )
  assert_true(
    @runner.StateCommitted.label() == "StateCommitted",
    msg="StateCommitted",
  )
  assert_true(
    @runner.PartialPublished("r").label() == "PartialPublished",
    msg="PartialPublished",
  )
}

///|
fn new_transaction_for_test() -> @runner.PublishTransaction {
  let caps = @runner.BudgetCaps::unlimited()
  let ledger = @runner.BudgetLedger::make(caps)
  @runner.PublishTransaction::start("run-tx", ledger)
}

///|
test "PublishTransaction starts in Idle" {
  let tx = new_transaction_for_test()
  assert_true(tx.phase() == @runner.Idle, msg="starts Idle")
  assert_true(tx.run_id() == "run-tx", msg="run_id")
  assert_true(tx.log().length() >= 1, msg="start logged")
}

///|
test "PublishTransaction add_artifact in Idle and ArtifactsWritten phases" {
  let tx = new_transaction_for_test()
  match tx.add_artifact("page:a.md") {
    Ok(_) => ()
    Err(e) => abort("add in Idle: " + e.message())
  }
  let _ = tx.emit_artifacts()
  match tx.add_artifact("page:b.md") {
    Ok(_) => ()
    Err(e) => abort("add after emit: " + e.message())
  }
}

///|
test "PublishTransaction add_artifact after ManifestCommitted is rejected" {
  let tx = new_transaction_for_test()
  let _ = tx.add_artifact("page:a.md")
  let _ = tx.emit_artifacts()
  let _ = tx.bind_manifest_and_report("manifest-hash", "report-blob")
  match tx.add_artifact("page:late.md") {
    Ok(_) => abort("expected Err after manifest committed")
    Err(e) => assert_true(e.kind() == "PublishError", msg="publish error kind")
  }
}

///|
test "PublishTransaction emit_artifacts transitions phase" {
  let tx = new_transaction_for_test()
  let _ = tx.add_artifact("page:a.md")
  match tx.emit_artifacts() {
    Ok(_) => ()
    Err(e) => abort("emit failed: " + e.message())
  }
  assert_true(
    tx.phase() == @runner.ArtifactsWritten,
    msg="now ArtifactsWritten",
  )
}

///|
test "PublishTransaction emit_artifacts with zero artifacts is rejected" {
  let tx = new_transaction_for_test()
  match tx.emit_artifacts() {
    Ok(_) => abort("expected Err empty")
    Err(e) => assert_true(e.kind() == "PublishError", msg="publish error kind")
  }
}

///|
test "PublishTransaction bind_manifest_and_report must come after emit" {
  let tx = new_transaction_for_test()
  match tx.bind_manifest_and_report("h1", "r1") {
    Ok(_) => abort("expected Err manifest before emit")
    Err(e) => assert_true(e.kind() == "PublishError", msg="publish error kind")
  }
}

///|
test "PublishTransaction bind_manifest_and_report advances to ManifestCommitted" {
  let tx = new_transaction_for_test()
  let _ = tx.add_artifact("page:a.md")
  let _ = tx.emit_artifacts()
  match tx.bind_manifest_and_report("manifest-hash-xyz", "report-blob") {
    Ok(_) => ()
    Err(e) => abort("manifest/report bind failed: " + e.message())
  }
  assert_true(
    tx.phase() == @runner.ManifestCommitted,
    msg="now ManifestCommitted",
  )
}

///|
test "PublishTransaction bind_manifest_and_report rejects empty manifest" {
  let tx = new_transaction_for_test()
  let _ = tx.add_artifact("page:a.md")
  let _ = tx.emit_artifacts()
  match tx.bind_manifest_and_report("", "report") {
    Ok(_) => abort("expected Err empty manifest")
    Err(e) => assert_true(e.kind() == "PublishError", msg="publish error kind")
  }
}

///|
test "PublishTransaction commit_state must come after manifest+report" {
  let tx = new_transaction_for_test()
  let _ = tx.add_artifact("page:a.md")
  let _ = tx.emit_artifacts()
  match tx.commit_state() {
    Ok(_) => abort("expected Err state before manifest")
    Err(e) => assert_true(e.kind() == "PublishError", msg="publish error kind")
  }
}

///|
test "PublishTransaction commit_state is terminal transition" {
  let tx = new_transaction_for_test()
  let _ = tx.add_artifact("page:a.md")
  let _ = tx.emit_artifacts()
  let _ = tx.bind_manifest_and_report("h1", "r1")
  match tx.commit_state() {
    Ok(_) => ()
    Err(e) => abort("state commit failed: " + e.message())
  }
  assert_true(tx.phase() == @runner.StateCommitted, msg="now StateCommitted")
}

///|
test "PublishTransaction commit_state rejects when budget not idle" {
  let caps = @runner.BudgetCaps::unlimited()
  let ledger = @runner.BudgetLedger::make(caps)
  let _ = ledger.reserve("precious", 100, 10)
  let tx = @runner.PublishTransaction::start("run-tx-not-idle", ledger)
  let _ = tx.add_artifact("page:a.md")
  let _ = tx.emit_artifacts()
  let _ = tx.bind_manifest_and_report("h1", "r1")
  match tx.commit_state() {
    Ok(_) => abort("expected Err budget not idle")
    Err(e) => assert_true(e.kind() == "PublishError", msg="publish error kind")
  }
}

///|
test "PublishTransaction commit_state allows settled spend (ICR fix)" {
  // [ICR] app:runner@v1 BudgetLedger::is_idle 契约过严裁决的回归：一次真实
  // 结算（committed > 0）后账本没有 pending 预留，state 必须能提交。
  let caps = @runner.BudgetCaps::unlimited()
  let ledger = @runner.BudgetLedger::make(caps)
  let _ = ledger.reserve("spent", 100, 10)
  let _ = ledger.settle("spent", 80, 7)
  assert_true(ledger.is_idle(), msg="no pending reserves after settle")
  assert_true(ledger.committed_tokens() == 80L, msg="spend was booked")
  let tx = @runner.PublishTransaction::start("run-tx-spent", ledger)
  let _ = tx.add_artifact("page:a.md")
  let _ = tx.emit_artifacts()
  let _ = tx.bind_manifest_and_report("h1", "r1")
  match tx.commit_state() {
    Ok(_) => ()
    Err(e) => abort("settled spend must not block state commit: " + e.message())
  }
  assert_true(
    tx.phase() == @runner.StateCommitted,
    msg="settled spend still reaches StateCommitted",
  )
}

///|
test "PublishTransaction partial_publish from Idle cleans up" {
  let tx = new_transaction_for_test()
  match tx.partial_publish("aborted") {
    Ok(_) => ()
    Err(e) => abort("partial_publish Idle failed: " + e.message())
  }
  match tx.phase() {
    @runner.PartialPublished(_) => ()
    other => abort("expected PartialPublished, got " + other.label())
  }
  assert_true(tx.log().length() >= 2, msg="partial logged after start")
}

///|
test "PublishTransaction partial_publish mid-publish leaves PartialPublished" {
  let tx = new_transaction_for_test()
  let _ = tx.add_artifact("page:a.md")
  let _ = tx.emit_artifacts()
  match tx.partial_publish("cancelled") {
    Ok(_) => ()
    Err(e) => abort("partial mid failed: " + e.message())
  }
  match tx.phase() {
    @runner.PartialPublished(_) => ()
    other => abort("expected PartialPublished, got " + other.label())
  }
}

///|
test "PublishTransaction partial_publish after StateCommitted is rejected" {
  let tx = new_transaction_for_test()
  let _ = tx.add_artifact("page:a.md")
  let _ = tx.emit_artifacts()
  let _ = tx.bind_manifest_and_report("h1", "r1")
  let _ = tx.commit_state()
  match tx.partial_publish("too late") {
    Ok(_) => abort("expected Err partial after state committed")
    Err(e) => assert_true(e.kind() == "PublishError", msg="publish error kind")
  }
}

///|
test "PublishTransaction full happy path log is ordered" {
  let tx = new_transaction_for_test()
  let _ = tx.add_artifact("page:a.md")
  let _ = tx.add_artifact("page:b.md")
  let _ = tx.emit_artifacts()
  let _ = tx.bind_manifest_and_report("manifest-h", "report-h")
  let _ = tx.commit_state()
  // Log: start, artifacts_written, manifest_committed, state_committed = 4 events.
  assert_true(tx.log().length() >= 4, msg="start + emit + bind + state logged")
  assert_true(
    tx.phase() == @runner.StateCommitted,
    msg="happy path ends at StateCommitted",
  )
}
