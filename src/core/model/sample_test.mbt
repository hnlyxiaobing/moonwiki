// Blackbox L0 tests for the fixed in-memory samples (contract: core:model@v1
// §2.12 / §5.11): no IO, deterministic, exercise both source kinds.

///|
test "sample_snapshot is a Git snapshot with a commit" {
  match @model.sample_snapshot() {
    Ok(s) => {
      assert_true(s.source_kind() == @model.SourceKind::Git, msg="Git source")
      assert_true(s.commit() != None, msg="has commit")
      assert_true(s.subdir() == "", msg="root subdir")
      assert_true(s.entry_count() == 5, msg="five entries")
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "sample_snapshot_local has no commit and a subdir" {
  match @model.sample_snapshot_local() {
    Ok(s) => {
      assert_true(
        s.source_kind() == @model.SourceKind::LocalDirectory,
        msg="LocalDirectory",
      )
      assert_true(s.commit() == None, msg="no commit for local")
      assert_true(s.subdir() == "pkg", msg="subdir pkg")
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "sample_evidence matches an eligible sample entry" {
  match (@model.sample_snapshot(), @model.sample_evidence()) {
    (Ok(s), Ok(ev)) => {
      assert_true(ev.path().to_string() == "src/lib.mbt", msg="evidence path")
      match s.check_evidence(ev) {
        Ok(_) => assert_true(true, msg="evidence validates")
        Err(e) => assert_true(false, msg=e.message())
      }
    }
    _ => assert_true(false, msg="samples should build")
  }
}

///|
test "samples are deterministic: equal input yields equal output" {
  let a = @model.sample_snapshot()
  let b = @model.sample_snapshot()
  match (a, b) {
    (Ok(x), Ok(y)) =>
      assert_true(
        x.snapshot_id() == y.snapshot_id() &&
        x.manifest_hash() == y.manifest_hash() &&
        x.entry_count() == y.entry_count(),
        msg="identical snapshots",
      )
    _ => assert_true(false, msg="samples should build")
  }
}

///|
test "ModelError.message is non-empty for a known error" {
  match @model.RepoPath::parse("") {
    Ok(_) => assert_true(false, msg="should error")
    Err(e) => assert_true(e.message().length() > 0, msg="non-empty message")
  }
}
