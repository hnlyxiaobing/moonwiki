// Blackbox L0 tests for compare / churn parsing and window handling.

///|
fn with_two_snapshots(
  extra : Array[ScriptStep],
) -> (
  @git.GitCliAccess,
  @spi.SnapshotHandle,
  @spi.SnapshotHandle,
  Array[String],
) {
  let steps : Array[ScriptStep] = []
  for s in prepare_steps("commit-1") {
    steps.push(s)
  }
  for s in prepare_steps("commit-2") {
    steps.push(s)
  }
  for s in extra {
    steps.push(s)
  }
  let (access, calls) = scripted_access(steps)
  let prev = prepare_ok(access, local_source("repo", ""), allow_all())
  let cur = prepare_ok(access, local_source("repo", ""), allow_all())
  (access, prev, cur, calls)
}

///|
fn with_one_snapshot(
  extra : Array[ScriptStep],
) -> (@git.GitCliAccess, @spi.SnapshotHandle, Array[String]) {
  let steps : Array[ScriptStep] = []
  for s in prepare_steps("commit-1") {
    steps.push(s)
  }
  for s in extra {
    steps.push(s)
  }
  let (access, calls) = scripted_access(steps)
  let handle = prepare_ok(access, local_source("repo", ""), allow_all())
  (access, handle, calls)
}

///|
fn changes_of(
  access : @git.GitCliAccess,
  previous : @spi.SnapshotHandle,
  current : @spi.SnapshotHandle,
) -> @spi.ChangeCandidates {
  let result = match access.compare(previous, current) {
    Ok(r) => r
    Err(e) => abort("compare: " + e.message())
  }
  match result {
    Some(changes) => changes
    None => abort("compare returned None for a local snapshot pair")
  }
}

///|
fn churn_of(
  access : @git.GitCliAccess,
  handle : @spi.SnapshotHandle,
  window : String,
) -> @spi.ChurnData {
  let result = match access.churn(handle, window) {
    Ok(r) => r
    Err(e) => abort("churn: " + e.message())
  }
  match result {
    Some(data) => data
    None => abort("churn returned None for a local snapshot")
  }
}

///|
test "compare parses added / removed / modified and sorts them" {
  let (access, prev, cur, _) = with_two_snapshots([
    step(
      "diff --name-status -z",
      "M\u{0}README.md\u{0}A\u{0}src/new.mbt\u{0}D\u{0}docs/old.md\u{0}" +
      "R100\u{0}old.txt\u{0}new.txt\u{0}U\u{0}weird.txt\u{0}",
    ),
  ])
  let changes = changes_of(access, prev, cur)
  assert_true(changes.added.length() == 2, msg="two added")
  assert_true(changes.added[0] == "new.txt", msg=changes.added[0])
  assert_true(changes.added[1] == "src/new.mbt", msg=changes.added[1])
  assert_true(changes.removed.length() == 2, msg="two removed")
  assert_true(changes.removed[0] == "docs/old.md", msg=changes.removed[0])
  assert_true(changes.removed[1] == "old.txt", msg=changes.removed[1])
  assert_true(changes.modified.length() == 2, msg="two modified")
  assert_true(changes.modified[0] == "README.md", msg=changes.modified[0])
  assert_true(changes.modified[1] == "weird.txt", msg=changes.modified[1])
}

///|
test "compare uses the resolved commits of both snapshots" {
  let (access, prev, cur, calls) = with_two_snapshots([
    step("diff --name-status -z", "M\u{0}README.md\u{0}"),
  ])
  let changes = changes_of(access, prev, cur)
  assert_true(changes.modified.length() == 1, msg="one modification")
  assert_true(
    calls[4].contains("git -C repo diff --name-status -z commit-1 commit-2"),
    msg=calls[4],
  )
}

///|
test "compare rejects snapshots from different repositories" {
  let steps : Array[ScriptStep] = []
  for s in prepare_steps("commit-1") {
    steps.push(s)
  }
  for s in prepare_steps("commit-2") {
    steps.push(s)
  }
  let (access, calls) = scripted_access(steps)
  let prev = prepare_ok(access, local_source("repo-a", ""), allow_all())
  let cur = prepare_ok(access, local_source("repo-b", ""), allow_all())
  match access.compare(prev, cur) {
    Ok(_) => assert_true(false, msg="cross-repository compare must fail")
    Err(e) =>
      assert_true(e.message().contains("same repository"), msg=e.message())
  }
  assert_true(calls.length() == 4, msg="no diff invocation")
}

///|
test "compare rejects an unknown snapshot handle" {
  let (access, prev, _, _) = with_two_snapshots([])
  let missing = match @spi.SnapshotHandle::make("missing") {
    Ok(h) => h
    Err(e) => abort("handle fixture: " + e.message())
  }
  match access.compare(prev, missing) {
    Ok(_) => assert_true(false, msg="unknown handle must fail")
    Err(e) =>
      assert_true(e.message().contains("snapshot not found"), msg=e.message())
  }
}

///|
test "compare maps a failed diff to a provider error" {
  let (access, prev, cur, _) = with_two_snapshots([
    fail_step("diff --name-status", "fatal: bad revision", 128),
  ])
  match access.compare(prev, cur) {
    Ok(_) => assert_true(false, msg="diff failure must fail")
    Err(e) => assert_true(e.message().contains("diff failed"), msg=e.message())
  }
}

///|
test "churn counts occurrences and de-duplicates sorted paths" {
  let (access, handle, _) = with_one_snapshot([
    step("log --since=1w", "src/a.mbt\u{0}README.md\u{0}src/a.mbt\u{0}\u{0}"),
  ])
  let churn = churn_of(access, handle, "1w")
  assert_true(churn.change_count == 3, msg="three occurrences")
  assert_true(churn.changed_paths.length() == 2, msg="two unique paths")
  assert_true(churn.changed_paths[0] == "README.md", msg=churn.changed_paths[0])
  assert_true(churn.changed_paths[1] == "src/a.mbt", msg=churn.changed_paths[1])
  assert_true(churn.window == "1w", msg="window echoed")
}

///|
test "churn is stable across repeated calls with the same window" {
  let payload = "src/a.mbt\u{0}README.md\u{0}src/a.mbt\u{0}\u{0}"
  let (access, handle, _) = with_one_snapshot([
    step("log --since=1w", payload),
    step("log --since=1w", payload),
  ])
  let first = churn_of(access, handle, "1w")
  let second = churn_of(access, handle, "1w")
  assert_true(first.change_count == second.change_count, msg="stable count")
  assert_true(first.window == second.window, msg="stable window")
  assert_true(
    first.changed_paths.length() == second.changed_paths.length(),
    msg="stable set size",
  )
  let mut i = 0
  while i < first.changed_paths.length() {
    assert_true(
      first.changed_paths[i] == second.changed_paths[i],
      msg="stable order",
    )
    i = i + 1
  }
}

///|
test "churn rejects an empty or whitespace window without running git" {
  let (access, handle, calls) = with_one_snapshot([])
  match access.churn(handle, "") {
    Ok(_) => assert_true(false, msg="empty window must fail")
    Err(e) =>
      assert_true(e.message().contains("window is empty"), msg=e.message())
  }
  match access.churn(handle, "1 w") {
    Ok(_) => assert_true(false, msg="whitespace window must fail")
    Err(e) => assert_true(e.message().contains("whitespace"), msg=e.message())
  }
  assert_true(calls.length() == 2, msg="no log invocation")
}

///|
test "churn maps a failed log to a provider error" {
  let (access, handle, _) = with_one_snapshot([
    fail_step("log --since=1w", "fatal: bad revision", 128),
  ])
  match access.churn(handle, "1w") {
    Ok(_) => assert_true(false, msg="log failure must fail")
    Err(e) => assert_true(e.message().contains("log failed"), msg=e.message())
  }
}

///|
test "churn rejects an unknown snapshot handle" {
  let (access, _, _) = with_one_snapshot([])
  let missing = match @spi.SnapshotHandle::make("missing") {
    Ok(h) => h
    Err(e) => abort("handle fixture: " + e.message())
  }
  match access.churn(missing, "1w") {
    Ok(_) => assert_true(false, msg="unknown handle must fail")
    Err(e) =>
      assert_true(e.message().contains("snapshot not found"), msg=e.message())
  }
}

///|
test "compare rejects a diff record whose path token is empty" {
  let (access, prev, cur, _) = with_two_snapshots([
    step("diff --name-status -z", "M\u{0}"),
  ])
  match access.compare(prev, cur) {
    Ok(_) => assert_true(false, msg="empty path must fail")
    Err(e) => assert_true(e.message().contains("malformed"), msg=e.message())
  }
}

///|
test "compare rejects a rename record with an empty new path" {
  let (access, prev, cur, _) = with_two_snapshots([
    step("diff --name-status -z", "R100\u{0}old.txt\u{0}"),
  ])
  match access.compare(prev, cur) {
    Ok(_) => assert_true(false, msg="empty rename target must fail")
    Err(e) => assert_true(e.message().contains("malformed"), msg=e.message())
  }
}
