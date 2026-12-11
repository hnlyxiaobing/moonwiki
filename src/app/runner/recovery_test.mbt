// app/runner blackbox tests: pure crash-recovery policy for the durable publish
// journal (decision table + wire-token contract with the platform layer).

///|
fn action_label(action : @runner.RecoveryAction) -> String {
  match action {
    @runner.DiscardUncommitted => "DiscardUncommitted"
    @runner.CompleteCommit => "CompleteCommit"
    @runner.RestorePrevious => "RestorePrevious"
    @runner.FullRebuild(reason) => "FullRebuild(" + reason + ")"
  }
}

///|
fn evidence(
  milestone : @runner.JournalMilestone,
  expected : Int32,
  applied : Int32,
  completable : Int32,
  restorable : Int32,
  unknown : Int32,
) -> @runner.RecoveryEvidence {
  @runner.RecoveryEvidence::{
    milestone,
    expected_targets: expected,
    applied_targets: applied,
    completable_targets: completable,
    restorable_applied_targets: restorable,
    unknown_targets: unknown,
  }
}

///|
test "journal milestone tokens match the platform wire format" {
  inspect(@runner.journal_token_prepared, content="prepared")
  inspect(@runner.journal_token_committed, content="committed")
  inspect(@runner.journal_token_done, content="done")
  match @runner.milestone_of_record_kind("prepared") {
    Ok(Some(milestone)) =>
      assert_true(milestone == @runner.Prepared, msg="prepared milestone")
    Ok(None) => fail("prepared must be a milestone")
    Err(e) => fail("unexpected parse error: " + e)
  }
  match @runner.milestone_of_record_kind("committed") {
    Ok(Some(milestone)) =>
      assert_true(milestone == @runner.Committed, msg="committed milestone")
    Ok(None) => fail("committed must be a milestone")
    Err(e) => fail("unexpected parse error: " + e)
  }
  match @runner.milestone_of_record_kind("done") {
    Ok(Some(milestone)) =>
      assert_true(milestone == @runner.Done, msg="done milestone")
    Ok(None) => fail("done must be a milestone")
    Err(e) => fail("unexpected parse error: " + e)
  }
}

///|
test "non-milestone journal records parse to None" {
  for kind in ["begin", "target"] {
    match @runner.milestone_of_record_kind(kind) {
      Ok(None) => ()
      Ok(Some(_)) => fail(kind + " must not be a milestone")
      Err(e) => fail("unexpected parse error: " + e)
    }
  }
}

///|
test "unknown journal record kinds are rejected instead of guessed" {
  for kind in ["", "commited", "prepared ", "PREPARED", "checkpoint"] {
    match @runner.milestone_of_record_kind(kind) {
      Ok(_) => fail("unknown kind must be rejected: " + kind)
      Err(message) => assert_true(message.contains("unknown"), msg=message)
    }
  }
}

///|
test "uncommitted journal milestones always discard the staged work" {
  // Even with partially applied/verifiable targets, nothing before `committed`
  // may be rolled forward: the previous version is still the only complete one.
  let cases : Array[@runner.RecoveryEvidence] = [
    evidence(@runner.NoJournal, 4, 0, 0, 0, 0),
    evidence(@runner.NoJournal, 0, 0, 0, 0, 0),
    evidence(@runner.Prepared, 4, 0, 4, 0, 0),
    evidence(@runner.Prepared, 4, 2, 2, 2, 0),
  ]
  for case in cases {
    match @runner.plan_recovery(case) {
      @runner.DiscardUncommitted => ()
      other => fail("expected DiscardUncommitted, got: " + action_label(other))
    }
  }
}

///|
test "done journal milestone only needs cleanup" {
  let cases : Array[@runner.RecoveryEvidence] = [
    evidence(@runner.Done, 4, 4, 0, 0, 0),
    evidence(@runner.Done, 0, 0, 0, 0, 0),
  ]
  for case in cases {
    match @runner.plan_recovery(case) {
      @runner.CompleteCommit => ()
      other => fail("expected CompleteCommit, got: " + action_label(other))
    }
  }
}

///|
test "committed journal milestone completes when every target can be applied" {
  let cases : Array[@runner.RecoveryEvidence] = [
    // Nothing applied yet, all staged content still verifies.
    evidence(@runner.Committed, 4, 0, 4, 0, 0),
    // Partially applied; the remainder is completable from staging.
    evidence(@runner.Committed, 4, 2, 2, 2, 0),
    // Everything already applied (crash right before the done record).
    evidence(@runner.Committed, 4, 4, 0, 4, 0),
  ]
  for case in cases {
    match @runner.plan_recovery(case) {
      @runner.CompleteCommit => ()
      other => fail("expected CompleteCommit, got: " + action_label(other))
    }
  }
}

///|
test "committed journal milestone restores when completion is impossible" {
  let case = evidence(@runner.Committed, 4, 2, 0, 2, 0)
  match @runner.plan_recovery(case) {
    @runner.RestorePrevious => ()
    other => fail("expected RestorePrevious, got: " + action_label(other))
  }
}

///|
test "unknown target content forces a full rebuild" {
  let cases : Array[@runner.RecoveryEvidence] = [
    evidence(@runner.Committed, 4, 2, 2, 2, 1),
    evidence(@runner.Committed, 4, 4, 0, 4, 1),
  ]
  for case in cases {
    match @runner.plan_recovery(case) {
      @runner.FullRebuild(reason) =>
        assert_true(
          reason.length() > 0,
          msg="rebuild reason must be actionable",
        )
      other => fail("expected FullRebuild, got: " + action_label(other))
    }
  }
}

///|
test "committed transaction without backups or staging forces a full rebuild" {
  // Two targets were applied but no recovery backup exists; the other two are
  // neither applied nor staged, so neither roll-forward nor rollback works.
  let case = evidence(@runner.Committed, 4, 2, 0, 0, 0)
  match @runner.plan_recovery(case) {
    @runner.FullRebuild(_) => ()
    other => fail("expected FullRebuild, got: " + action_label(other))
  }
}

///|
test "inconsistent recovery evidence demands a full rebuild" {
  let cases : Array[@runner.RecoveryEvidence] = [
    // Negative counts.
    evidence(@runner.Committed, -1, 0, 0, 0, 0),
    evidence(@runner.Committed, 4, -1, 0, 0, 0),
    // More evidence than targets.
    evidence(@runner.Committed, 4, 3, 3, 0, 0),
    // More restorable targets than applied targets.
    evidence(@runner.Committed, 4, 1, 3, 2, 0),
    // More unknown targets than targets.
    evidence(@runner.Committed, 4, 0, 0, 0, 9),
  ]
  for case in cases {
    match @runner.plan_recovery(case) {
      @runner.FullRebuild(_) => ()
      other => fail("expected FullRebuild, got: " + action_label(other))
    }
  }
  assert_true(
    evidence(@runner.Committed, 4, 2, 2, 1, 0).is_consistent(),
    msg="applied+completable=4 is consistent",
  )
  assert_false(
    evidence(@runner.Committed, 4, 3, 3, 0, 0).is_consistent(),
    msg="more evidence than targets is inconsistent",
  )
}

///|
test "recovery decision table is deterministic" {
  let case = evidence(@runner.Committed, 4, 1, 3, 1, 0)
  let first = @runner.plan_recovery(case)
  let second = @runner.plan_recovery(case)
  assert_true(first == second, msg="same evidence must yield the same action")
}

// ---------------------------------------------------------------------------
// Full-rebuild guidance (architecture sections 7.1 / 7.2)
// ---------------------------------------------------------------------------

///|
test "full-rebuild advice carries the reason and the explicit rebuild path" {
  let advice = @runner.full_rebuild_state_advice("targets match neither digest")
  assert_true(
    advice.contains("full rebuild required"),
    msg="advice names the recovery condition: " + advice,
  )
  assert_true(advice.contains("targets match neither digest"), msg=advice)
  assert_true(advice.contains(".moonwiki/state.json"), msg=advice)
  assert_true(
    advice.contains("left untouched"),
    msg="the preserved scene is not silently deleted: " + advice,
  )
}

///|
test "full-rebuild advice is only produced for the full-rebuild action" {
  // The advice complements the pure decision table: recovery only demands a
  // full rebuild when the evidence is inconsistent or cannot be completed or
  // restored, so that branch is the only one that needs the state guidance.
  let rebuild = @runner.plan_recovery(
    evidence(@runner.Committed, 4, 2, 0, 0, 0),
  )
  match rebuild {
    @runner.FullRebuild(reason) => {
      let advice = @runner.full_rebuild_state_advice(reason)
      assert_true(advice.contains("full rebuild required"), msg=advice)
    }
    other => fail("expected FullRebuild, got: " + action_label(other))
  }
  let discard = @runner.plan_recovery(evidence(@runner.Prepared, 4, 0, 4, 0, 0))
  match discard {
    @runner.DiscardUncommitted => ()
    other => fail("expected DiscardUncommitted, got: " + action_label(other))
  }
}
