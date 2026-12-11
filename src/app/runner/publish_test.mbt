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

// ---------------------------------------------------------------------------
// Workspace state policy (architecture section 7.1)
// ---------------------------------------------------------------------------

///|
test "workspace state constants and page-status tokens are stable" {
  inspect(@runner.state_file_relative, content=".moonwiki/state.json")
  inspect(@runner.StatePageStatus::Generated.token(), content="generated")
  inspect(@runner.StatePageStatus::Failed.token(), content="failed")
  inspect(@runner.StatePageStatus::Pending.token(), content="pending")
}

///|
test "page-status tokens round-trip and unknown tokens are rejected" {
  for
    status in [
      @runner.StatePageStatus::Generated,
      @runner.StatePageStatus::Failed,
      @runner.StatePageStatus::Pending,
    ] {
    match @runner.StatePageStatus::from_token(status.token()) {
      Ok(parsed) =>
        assert_true(parsed == status, msg="round-trip " + status.token())
      Err(e) => fail("token must parse: " + e)
    }
  }
  for token in ["", "Generated", "unknown", "preserved"] {
    match @runner.StatePageStatus::from_token(token) {
      Ok(_) => fail("unknown page-status token must be rejected: " + token)
      Err(message) => assert_true(message.contains("status"), msg=message)
    }
  }
}

///|
test "only a generated page is considered complete" {
  assert_false(
    @runner.StatePageStatus::Generated.needs_regeneration(),
    msg="a generated page does not need regeneration",
  )
  assert_true(
    @runner.StatePageStatus::Failed.needs_regeneration(),
    msg="a failed page needs regeneration",
  )
  assert_true(
    @runner.StatePageStatus::Pending.needs_regeneration(),
    msg="a pending page needs regeneration",
  )
}

///|
test "generation_is_complete requires every included page and a state commit" {
  assert_true(
    @runner.generation_is_complete(3, 3, false, true, true),
    msg="all pages generated, full plan, not partial, state committed",
  )
  // Any failed page (partial) keeps the state incomplete.
  assert_false(
    @runner.generation_is_complete(3, 2, true, true, true),
    msg="a partial run is never complete",
  )
  // A budget-shrunk plan is never a complete workspace.
  assert_false(
    @runner.generation_is_complete(2, 2, false, false, true),
    msg="a shrunk plan is never complete",
  )
  // A run that never reached the state commit is never complete.
  assert_false(
    @runner.generation_is_complete(3, 3, false, true, false),
    msg="an uncommitted publish is never complete",
  )
  // Nothing planned is never "complete".
  assert_false(
    @runner.generation_is_complete(0, 0, false, true, true),
    msg="an empty plan is never complete",
  )
  // Accepted pages beyond the plan are a caller bug: still not complete.
  assert_false(
    @runner.generation_is_complete(2, 3, false, true, true),
    msg="counting mismatch is not complete",
  )
}

///|
fn gate_label(gate : @runner.StateGate) -> String {
  match gate {
    @runner.Proceed => "Proceed"
    @runner.RebuildRequired(reason) => "RebuildRequired(" + reason + ")"
  }
}

///|
test "a missing or usable workspace state proceeds" {
  for health in [@runner.StateHealth::Missing, @runner.StateHealth::Usable] {
    match @runner.plan_state_gate(health) {
      @runner.Proceed => ()
      other => fail("expected Proceed, got: " + gate_label(other))
    }
  }
}

///|
test "every corrupted workspace state stops the run with a rebuild path" {
  let cases : Array[@runner.StateHealth] = [
    @runner.StateHealth::CorruptJson("unexpected end of input"),
    @runner.StateHealth::InvalidState("complete=true with a pending page"),
    @runner.StateHealth::MissingSchemaVersion,
    @runner.StateHealth::FutureSchemaVersion(2),
    @runner.StateHealth::HashMismatch("expected 0123, found 4567"),
  ]
  for health in cases {
    match @runner.plan_state_gate(health) {
      @runner.RebuildRequired(reason) =>
        assert_true(reason.length() > 0, msg="rebuild reason is actionable")
      other => fail("expected RebuildRequired, got: " + gate_label(other))
    }
  }
}

///|
test "state rebuild guidance names the file and the explicit rebuild step" {
  let advice = @runner.state_rebuild_guidance("not valid JSON")
  assert_true(advice.contains(".moonwiki/state.json"), msg=advice)
  assert_true(advice.contains("rebuild"), msg=advice)
  assert_true(advice.contains("remove"), msg=advice)
  assert_true(
    advice.contains("left untouched"),
    msg="the corrupt file is preserved for diagnosis: " + advice,
  )
  // The policy is deterministic: the same observation yields the same wording.
  assert_true(
    @runner.state_rebuild_guidance("not valid JSON") == advice,
    msg="guidance is deterministic",
  )
}

///|
test "future schema versions are named in the rebuild reason" {
  match @runner.plan_state_gate(@runner.StateHealth::FutureSchemaVersion(7)) {
    @runner.RebuildRequired(reason) => {
      assert_true(reason.contains("7"), msg=reason)
      assert_true(reason.contains("newer"), msg=reason)
    }
    other => fail("expected RebuildRequired, got: " + gate_label(other))
  }
}
