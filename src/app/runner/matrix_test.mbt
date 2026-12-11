// app/runner blackbox tests: the recovery and publish-transaction decision
// matrices (architecture sections 7.2 / 8.4 L4).
//
// These are pure, deterministic matrix tests over the policy vocabulary the
// platform layer shares with the assembly root:
//   * the journal-milestone x evidence-count recovery decision matrix;
//   * the publish three-phase transition matrix (state last, no exit from a
//     terminal phase);
//   * the generation-completeness truth table.
//
// The filesystem-level behaviour behind every matrix row is exercised against
// the real durable transaction in platform:local / api:session (deterministic
// crash and write-failure injection). This file pins the pure decision layer so
// a platform change cannot silently widen what the policy accepts.

// ---------------------------------------------------------------------------
// Recovery decision matrix
// ---------------------------------------------------------------------------

///|
/// Whether an action is one of the two "this row is a consistent publish"
/// outcomes; used to state the invariant that only a committed/done row may
/// claim completion.
fn matrix_claims_published(action : @runner.RecoveryAction) -> Bool {
  match action {
    @runner.CompleteCommit => true
    _ => false
  }
}

///|
/// Exhaustive milestone x evidence recovery matrix.
///
/// Every consistent row (expected targets 0..4, every legal applied /
/// completable / restorable / unknown combination) must map to exactly one
/// action and the mapping must preserve the safety invariants:
///   * before `committed` the only legal action is to discard;
///   * `done` only needs the cleanup completion;
///   * a committed row may claim completion only when nothing is unknown and
///     every target is applied or still completable from staging;
///   * a committed row may restore only when every applied target still has its
///     recovery backup and the set is not completable (never a half state);
///   * every other predicate is a full rebuild with an actionable reason.
test "recovery decision matrix: every consistent evidence row maps to one safe action" {
  let milestones : Array[@runner.JournalMilestone] = [
    @runner.NoJournal,
    @runner.Prepared,
    @runner.Committed,
    @runner.Done,
  ]
  let mut rows = 0
  let mut seen_discard = false
  let mut seen_complete = false
  let mut seen_restore = false
  let mut seen_rebuild = false
  for milestone in milestones {
    let mut expected = 0
    while expected <= 4 {
      let mut applied = 0
      while applied <= expected {
        let mut completable = 0
        while applied + completable <= expected {
          let mut restorable = 0
          while restorable <= applied {
            let mut unknown = 0
            while unknown <= expected {
              let row = evidence(
                milestone, expected, applied, completable, restorable, unknown,
              )
              if row.is_consistent() {
                rows = rows + 1
                let action = @runner.plan_recovery(row)
                let label = action_label(action)
                let row_label = milestone_label(milestone) +
                  " expected=" +
                  expected.to_string() +
                  " applied=" +
                  applied.to_string() +
                  " completable=" +
                  completable.to_string() +
                  " restorable=" +
                  restorable.to_string() +
                  " unknown=" +
                  unknown.to_string()
                match milestone {
                  @runner.NoJournal | @runner.Prepared =>
                    assert_true(
                      action == @runner.DiscardUncommitted,
                      msg="uncommitted row must discard: " +
                        row_label +
                        " -> " +
                        label,
                    )
                  @runner.Done =>
                    assert_true(
                      action == @runner.CompleteCommit,
                      msg="done row only needs cleanup: " +
                        row_label +
                        " -> " +
                        label,
                    )
                  @runner.Committed =>
                    match action {
                      @runner.CompleteCommit => {
                        assert_true(
                          unknown == 0,
                          msg="completion cannot contain unknown targets: " +
                            row_label,
                        )
                        assert_true(
                          applied + completable == expected,
                          msg="completion needs every target applied or completable: " +
                            row_label,
                        )
                      }
                      @runner.RestorePrevious => {
                        assert_true(
                          unknown == 0,
                          msg="restore cannot contain unknown targets: " +
                            row_label,
                        )
                        assert_true(
                          applied + completable < expected,
                          msg="restore is only for an incomplete applied set: " +
                            row_label,
                        )
                        assert_true(
                          restorable == applied,
                          msg="restore needs a backup for every applied target: " +
                            row_label,
                        )
                      }
                      @runner.FullRebuild(reason) =>
                        assert_true(
                          reason.length() > 0,
                          msg="full-rebuild reason must be actionable: " +
                            row_label,
                        )
                      @runner.DiscardUncommitted =>
                        fail(
                          "a committed row must never be discarded: " +
                          row_label,
                        )
                    }
                }
                // The decision table is pure: the same row always yields the
                // same action (no clock, randomness or IO in the policy).
                assert_true(
                  @runner.plan_recovery(row) == action,
                  msg="decision must be deterministic: " + row_label,
                )
                match action {
                  @runner.DiscardUncommitted => seen_discard = true
                  @runner.CompleteCommit => seen_complete = true
                  @runner.RestorePrevious => seen_restore = true
                  @runner.FullRebuild(_) => seen_rebuild = true
                }
              }
              unknown = unknown + 1
            }
            restorable = restorable + 1
          }
          completable = completable + 1
        }
        applied = applied + 1
      }
      expected = expected + 1
    }
  }
  assert_true(rows > 0, msg="matrix must contain consistent rows")
  assert_true(seen_discard, msg="matrix covers DiscardUncommitted")
  assert_true(seen_complete, msg="matrix covers CompleteCommit")
  assert_true(seen_restore, msg="matrix covers RestorePrevious")
  assert_true(seen_rebuild, msg="matrix covers FullRebuild")
  // Only a committed-row policy can ever claim a publish completion: no
  // pre-committed milestone is allowed to.
  for milestone in [@runner.NoJournal, @runner.Prepared] {
    let row = evidence(milestone, 3, 0, 3, 0, 0)
    assert_false(
      matrix_claims_published(@runner.plan_recovery(row)),
      msg="no completion claim before the durability point",
    )
  }
}

///|
test "recovery decision matrix: inconsistent evidence always demands a full rebuild" {
  let rows : Array[@runner.RecoveryEvidence] = [
    // Negative counts.
    evidence(@runner.NoJournal, -1, 0, 0, 0, 0),
    evidence(@runner.Prepared, 0, -1, 0, 0, 0),
    // More applied + completable evidence than recorded targets.
    evidence(@runner.Committed, 2, 2, 1, 0, 0),
    // More restorable targets than applied targets.
    evidence(@runner.Committed, 2, 0, 0, 1, 0),
    // More unknown targets than recorded targets.
    evidence(@runner.Committed, 2, 0, 0, 0, 9),
    evidence(@runner.Done, -3, 0, 0, 0, 0),
  ]
  for row in rows {
    assert_false(row.is_consistent(), msg="row must be inconsistent")
    match @runner.plan_recovery(row) {
      @runner.FullRebuild(reason) =>
        assert_true(
          reason.contains("inconsistent"),
          msg="full rebuild must name the inconsistency: " + reason,
        )
      other =>
        fail(
          "inconsistent evidence must not be acted on: " + action_label(other),
        )
    }
  }
}

///|
/// Stable label for one journal milestone (test diagnostics only).
fn milestone_label(milestone : @runner.JournalMilestone) -> String {
  match milestone {
    @runner.NoJournal => "NoJournal"
    @runner.Prepared => "Prepared"
    @runner.Committed => "Committed"
    @runner.Done => "Done"
  }
}

// ---------------------------------------------------------------------------
// Publish three-phase transition matrix
// ---------------------------------------------------------------------------

///|
/// A fresh transaction with an idle ledger.
fn matrix_transaction() -> @runner.PublishTransaction {
  let ledger = @runner.BudgetLedger::make(@runner.BudgetCaps::unlimited())
  @runner.PublishTransaction::start("run-matrix", ledger)
}

///|
/// Build one transaction already at the given phase index:
/// 0 Idle, 1 ArtifactsWritten, 2 ManifestCommitted, 3 StateCommitted,
/// 4 PartialPublished. The Idle builder still registers one artifact (adding an
/// artifact is an Idle transition that does not advance the phase), so the
/// `emit_artifacts` row of the matrix is meaningful from Idle.
fn matrix_tx_at(phase_index : Int32) -> @runner.PublishTransaction {
  let tx = matrix_transaction()
  let _ = tx.add_artifact("page:a.md")
  if phase_index == 0 {
    return tx
  }
  if phase_index == 4 {
    let _ = tx.partial_publish("matrix")
    return tx
  }
  let _ = tx.emit_artifacts()
  if phase_index == 1 {
    return tx
  }
  let _ = tx.bind_manifest_and_report("manifest-h", "report-h")
  if phase_index == 2 {
    return tx
  }
  let _ = tx.commit_state()
  tx
}

///|
/// Run the operation selected by `op`: 0 add artifact, 1 emit artifacts,
/// 2 bind manifest/report, 3 commit state, 4 partial publish.
fn matrix_run_op(
  tx : @runner.PublishTransaction,
  op : Int32,
) -> Result[Unit, @runner.RunnerError] {
  if op == 0 {
    tx.add_artifact("page:b.md")
  } else if op == 1 {
    tx.emit_artifacts()
  } else if op == 2 {
    tx.bind_manifest_and_report("manifest-2", "report-2")
  } else if op == 3 {
    tx.commit_state()
  } else {
    tx.partial_publish("matrix-op")
  }
}

///|
test "publish phase matrix: state commits last and every illegal transition is rejected" {
  // Rows: Idle / ArtifactsWritten / ManifestCommitted / StateCommitted /
  // PartialPublished. Columns: add / emit / bind / commit / partial.
  let legal : Array[Array[Bool]] = [
    [true, true, false, false, true],
    [true, false, true, false, true],
    [false, false, false, true, true],
    [false, false, false, false, false],
    [false, false, false, false, false],
  ]
  // Resulting phase index for every legal entry (ignored for illegal ones).
  let resulting : Array[Array[Int32]] = [
    [0, 1, 0, 0, 4],
    [1, 0, 2, 0, 4],
    [0, 0, 0, 3, 4],
    [0, 0, 0, 0, 0],
    [0, 0, 0, 0, 0],
  ]
  let phase_names : Array[String] = [
    "Idle", "ArtifactsWritten", "ManifestCommitted", "StateCommitted", "PartialPublished",
  ]
  let mut start = 0
  while start < 5 {
    let mut op = 0
    while op < 5 {
      let tx = matrix_tx_at(start)
      let label = phase_names[start] + " -> op" + op.to_string()
      let result = matrix_run_op(tx, op)
      if legal[start][op] {
        match result {
          Ok(_) => ()
          Err(e) => fail(label + " must succeed: " + e.message())
        }
        assert_true(
          tx.phase().label() == phase_names[resulting[start][op]],
          msg=label + " ended in " + tx.phase().label(),
        )
      } else {
        match result {
          Ok(_) => fail(label + " must be rejected")
          Err(e) =>
            assert_true(
              e.kind() == "PublishError",
              msg=label + " error kind " + e.kind(),
            )
        }
        // A rejected transition never moves the phase: the state cannot be
        // partially advanced.
        assert_true(
          tx.phase().label() == phase_names[start],
          msg=label + " phase must not move on rejection",
        )
      }
      op = op + 1
    }
    start = start + 1
  }
}

///|
test "publish phase matrix: the happy path transitions are strictly ordered, state last" {
  let tx = matrix_transaction()
  let _ = tx.add_artifact("page:a.md")
  let _ = tx.emit_artifacts()
  let _ = tx.bind_manifest_and_report("manifest-h", "report-h")
  let _ = tx.commit_state()
  let log = tx.log()
  assert_true(log.length() >= 4, msg="one event per phase transition")
  inspect(log[0], content="start run=run-matrix")
  inspect(log[1], content="artifacts_written count=1")
  inspect(log[2], content="manifest_committed")
  inspect(log[3], content="state_committed")
  // The state event is the final transition in the log.
  assert_true(
    log[log.length() - 1] == "state_committed",
    msg="state commit is the last recorded transition",
  )
}

// ---------------------------------------------------------------------------
// Generation completeness truth table
// ---------------------------------------------------------------------------

///|
test "generation completeness matrix: partial/shrunk/uncommitted/empty runs are never complete" {
  let mut planned = 0
  while planned <= 3 {
    let mut accepted = 0
    while accepted <= 3 {
      for partial in [false, true] {
        for plan_full in [false, true] {
          for state_committed in [false, true] {
            let got = @runner.generation_is_complete(
              planned, accepted, partial, plan_full, state_committed,
            )
            let expected = state_committed &&
              !partial &&
              plan_full &&
              planned > 0 &&
              accepted == planned
            let label = "planned=" +
              planned.to_string() +
              " accepted=" +
              accepted.to_string() +
              " partial=" +
              partial.to_string() +
              " plan_full=" +
              plan_full.to_string() +
              " state_committed=" +
              state_committed.to_string()
            assert_true(got == expected, msg="completeness matrix: " + label)
            // Characterization invariant: a complete workspace never carries a
            // failed page, a shrunk plan or an uncommitted publish.
            if got {
              assert_false(partial, msg="complete cannot be partial: " + label)
              assert_true(plan_full, msg="complete needs a full plan: " + label)
              assert_true(
                state_committed,
                msg="complete needs a committed state: " + label,
              )
              assert_true(
                planned > 0,
                msg="empty plan is never complete: " + label,
              )
              assert_true(
                accepted == planned,
                msg="complete needs every page accepted: " + label,
              )
            }
          }
        }
      }
      accepted = accepted + 1
    }
    planned = planned + 1
  }
}
