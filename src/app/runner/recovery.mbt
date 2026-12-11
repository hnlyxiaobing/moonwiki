// app/runner: pure crash-recovery policy for the durable publish transaction
// (architecture sections 7.2 and 8.2).
//
// The platform adapter owns the journal/staging/backup/rename *mechanism*; it
// cannot be imported by app/runner (dependency direction), and app/runner owns
// no filesystem. This module therefore owns the *policy* vocabulary shared with
// the assembly root:
//
//   * the exact journal milestone tokens written by the durable transaction
//     (`prepared`, `committed`, `done`) and their parse contract;
//   * the decision table from observed evidence to a recovery action
//     (discard / finish / restore / full rebuild).
//
// The assembly root reads the journal through the platform layer, describes what
// it observed as [`RecoveryEvidence`], and asks [`plan_recovery`] what to do.
// Every decision is pure and deterministic: no clock, no randomness, no IO, so
// the same evidence always yields the same action. Only outcomes that keep the
// workspace self-consistent are ever selected: an uncommitted transaction is
// discarded, a committed one is completed, and anything the transaction cannot
// account for demands a full rebuild instead of being silently accepted.

///|
/// The milestone recorded last in a durable publish journal.
///
/// The journal is append-only with the milestone names on the wire; the non
/// milestone records (`begin`, one `target` record per file) are not milestones
/// and parse to `None`.
#derive(Eq, Debug)
pub(all) enum JournalMilestone {
  /// No journal exists (nothing was ever staged for a transaction).
  NoJournal
  /// The `prepared` record was written but `committed` was not: the previous
  /// version is still complete because no target was touched.
  Prepared
  /// The `committed` durability point was reached: the transaction may be
  /// completed or rolled back, never silently ignored.
  Committed
  /// The `done` record was written after a verified publish; only cleanup may
  /// be missing.
  Done
}

///|
/// The exact journal milestone tokens written by the platform transaction.
///
/// Kept here as literal strings so app/runner and platform:local can be checked
/// independently against the same cross-package contract (the same technique as
/// provider error classification).
pub let journal_token_prepared : String = "prepared"

///|
pub let journal_token_committed : String = "committed"

///|
pub let journal_token_done : String = "done"

///|
/// Parse one journal record kind into a milestone.
///
/// Returns `Ok(None)` for the known non-milestone records (`begin` and
/// `target`), `Ok(Some(milestone))` for a milestone, and `Err` for an unknown
/// kind. Unknown records are never silently ignored: a journal that the
/// recovery logic does not understand must stop the run instead of guessing.
pub fn milestone_of_record_kind(
  kind : String,
) -> Result[JournalMilestone?, String] {
  if kind == journal_token_prepared {
    Ok(Some(Prepared))
  } else if kind == journal_token_committed {
    Ok(Some(Committed))
  } else if kind == journal_token_done {
    Ok(Some(Done))
  } else if kind == "begin" || kind == "target" {
    Ok(None)
  } else {
    Err("unknown publish journal record kind: " + kind)
  }
}

///|
/// What the recovery inspection observed on disk.
///
/// `applied_targets` are already at the expected digest; `completable_targets`
/// are not (yet) but their staged content verifies; `restorable_applied_targets`
/// are applied targets whose previous content is still available in the recovery
/// backup; `unknown_targets` match neither the expected nor the previous digest.
/// The counts are validated by [`RecoveryEvidence::is_consistent`].
#derive(Eq, Debug)
pub(all) struct RecoveryEvidence {
  /// Last milestone recorded by the journal.
  milestone : JournalMilestone
  /// Number of targets recorded in the journal's `prepared` record.
  expected_targets : Int32
  /// Applied targets (already at the expected digest).
  applied_targets : Int32
  /// Not-yet-applied targets whose staged content still verifies.
  completable_targets : Int32
  /// Applied targets whose previous version is available in the backup.
  restorable_applied_targets : Int32
  /// Targets matching neither the expected nor the previous digest.
  unknown_targets : Int32
}

///|
/// The recovery action the resumed run must take.
#derive(Eq, Debug)
pub(all) enum RecoveryAction {
  /// Discard an uncommitted transaction; the previous version is complete.
  DiscardUncommitted
  /// Complete a committed transaction (apply/verify remaining targets, state
  /// last) and then clean the transaction tree.
  CompleteCommit
  /// Roll a committed transaction back to the previous version using the
  /// recovery backups, then clean the transaction tree.
  RestorePrevious
  /// No consistent version can be established; preserve the scene and require a
  /// full rebuild.
  FullRebuild(String)
}

///|
/// Whether the evidence counts are internally consistent.
///
/// Negative counts, more evidence than `expected_targets`, or more restorable
/// targets than applied targets indicate a corrupt journal or a bug in the
/// caller's inspection, never a valid recovery input.
pub fn RecoveryEvidence::is_consistent(self : RecoveryEvidence) -> Bool {
  let expected = self.expected_targets
  if expected < 0 ||
    self.applied_targets < 0 ||
    self.completable_targets < 0 ||
    self.restorable_applied_targets < 0 ||
    self.unknown_targets < 0 {
    return false
  }
  if self.applied_targets + self.completable_targets > expected {
    return false
  }
  if self.restorable_applied_targets > self.applied_targets {
    return false
  }
  if self.unknown_targets > expected {
    return false
  }
  true
}

///|
/// Decide the recovery action from the journal milestone and the verification
/// evidence.
///
/// The decision never assumes an atomic multi-file replace and never admits a
/// half-published hybrid:
///
/// - before `committed` the only safe action is to discard the staged work;
/// - after `done` the publish was verified, so only cleanup remains;
/// - after `committed`, complete the transaction when every remaining target can
///   still be applied, otherwise restore the previous version when every applied
///   target still has its recovery backup, otherwise demand a full rebuild.
pub fn plan_recovery(evidence : RecoveryEvidence) -> RecoveryAction {
  if !evidence.is_consistent() {
    return FullRebuild("inconsistent recovery evidence")
  }
  match evidence.milestone {
    NoJournal => DiscardUncommitted
    Prepared => DiscardUncommitted
    Done => CompleteCommit
    Committed => {
      let expected = evidence.expected_targets
      if evidence.unknown_targets > 0 {
        return FullRebuild(
          "targets match neither the committed nor the previous digest",
        )
      }
      if evidence.applied_targets + evidence.completable_targets == expected {
        CompleteCommit
      } else if evidence.restorable_applied_targets == evidence.applied_targets {
        RestorePrevious
      } else {
        FullRebuild("committed transaction cannot be completed or restored")
      }
    }
  }
}

// ---------------------------------------------------------------------------
// Full-rebuild guidance (architecture sections 7.1 / 7.2)
// ---------------------------------------------------------------------------

///|
/// The explicit, user-facing advice for a recovery pass that cannot establish a
/// consistent version.
///
/// When recovery reports [`RecoveryAction::FullRebuild`] the preserved journal
/// scene cannot be completed or restored, so the persisted
/// `.moonwiki/state.json` must not be trusted as an incremental baseline
/// either. The api entry surfaces this advice on the same warning/error path as
/// the recovery outcome, and the cli re-uses it verbatim -- the wording (and the
/// rebuild step it names) is policy, so it lives here rather than being
/// re-invented by each caller.
pub fn full_rebuild_state_advice(reason : String) -> String {
  "full rebuild required (" +
  reason +
  "); " +
  state_rebuild_guidance(
    "recovery could not establish a consistent workspace version",
  )
}
