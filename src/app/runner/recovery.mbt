///|
#derive(Eq, Debug)
pub(all) enum JournalMilestone {
  NoJournal
  Prepared
  Committed
  Done
}

///|
pub let journal_token_prepared : String = "prepared"

///|
pub let journal_token_committed : String = "committed"

///|
pub let journal_token_done : String = "done"

///|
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
#derive(Eq, Debug)
pub(all) struct RecoveryEvidence {
  milestone : JournalMilestone
  expected_targets : Int32
  applied_targets : Int32
  completable_targets : Int32
  restorable_applied_targets : Int32
  unknown_targets : Int32
}

///|
#derive(Eq, Debug)
pub(all) enum RecoveryAction {
  DiscardUncommitted
  CompleteCommit
  RestorePrevious
  FullRebuild(String)
}

///|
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

///|
pub fn full_rebuild_state_advice(reason : String) -> String {
  "full rebuild required (" +
  reason +
  "); " +
  state_rebuild_guidance(
    "recovery could not establish a consistent workspace version",
  )
}
