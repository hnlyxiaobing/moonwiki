// Blackbox L0 tests for prepare / manifest (local snapshot plumbing).

///|
test "prepare records rev-parse then ls-tree plumbing" {
  let (_, _, calls) = prepared_fixture()
  assert_true(calls.length() == 2, msg="two plumbing calls")
  assert_true(
    calls[0].contains("git -C repo rev-parse --verify HEAD^{commit}"),
    msg=calls[0],
  )
  assert_true(
    calls[1].contains("git -C repo ls-tree -r -l -z --full-tree"),
    msg=calls[1],
  )
}

///|
test "prepare yields the standard manifest in code-unit path order" {
  let (access, handle, _) = prepared_fixture()
  let stream = match access.manifest(handle) {
    Ok(s) => s
    Err(e) => abort("manifest: " + e.message())
  }
  let paths = manifest_paths(stream)
  assert_true(paths.length() == 5, msg=paths.length().to_string())
  assert_true(paths[0] == "README.md", msg=paths[0])
  assert_true(paths[1] == "docs/b.md", msg=paths[1])
  assert_true(paths[2] == "link.txt", msg=paths[2])
  assert_true(paths[3] == "src/a.mbt", msg=paths[3])
  assert_true(paths[4] == "vendor/lib", msg=paths[4])
}

///|
test "manifest entries agree with the snapshot (path, size, content hash)" {
  let (access, handle, _) = prepared_fixture()
  let snapshot = match access.snapshot_of(handle) {
    Ok(s) => s
    Err(e) => abort("snapshot: " + e.message())
  }
  let stream = match access.manifest(handle) {
    Ok(s) => s
    Err(e) => abort("manifest: " + e.message())
  }
  let items = manifest_entries(stream)
  assert_true(items.length() == snapshot.entry_count(), msg="same entry count")
  let entries = snapshot.entries()
  let mut i = 0
  while i < items.length() {
    let meta = items[i].entry()
    let entry = entries[i]
    assert_true(meta.path() == entry.path(), msg="path at " + i.to_string())
    assert_true(meta.size() == entry.size(), msg="size at " + i.to_string())
    assert_true(
      meta.content_hash() == entry.content_hash(),
      msg="hash at " + i.to_string(),
    )
    i = i + 1
  }
  assert_true(entries[3].content_hash() == "h-a", msg="git blob id is the hash")
}

///|
test "snapshot records eligibility and non-empty skip reasons" {
  let (access, handle, _) = prepared_fixture()
  let snapshot = match access.snapshot_of(handle) {
    Ok(s) => s
    Err(e) => abort("snapshot: " + e.message())
  }
  let entries = snapshot.entries()
  assert_true(entries[0].eligible(), msg="README eligible")
  assert_true(entries[1].eligible(), msg="docs eligible")
  assert_true(entries[2].path().to_string() == "link.txt", msg="symlink entry")
  assert_true(!entries[2].eligible(), msg="symlink ineligible")
  match entries[2].skip_reason() {
    Some(reason) => assert_true(reason.contains("symlink"), msg=reason)
    None => assert_true(false, msg="symlink needs a skip reason")
  }
  assert_true(
    entries[4].path().to_string() == "vendor/lib",
    msg="submodule entry",
  )
  assert_true(!entries[4].eligible(), msg="submodule ineligible")
  match entries[4].skip_reason() {
    Some(reason) => assert_true(reason.contains("submodule"), msg=reason)
    None => assert_true(false, msg="submodule needs a skip reason")
  }
}

///|
test "subdir scope keeps only entries under the subdirectory" {
  let (access, calls) = scripted_access(prepare_steps("commit-1"))
  let handle = prepare_ok(access, local_source("repo", "src"), allow_all())
  let snapshot = match access.snapshot_of(handle) {
    Ok(s) => s
    Err(e) => abort("snapshot: " + e.message())
  }
  assert_true(snapshot.subdir() == "src", msg="snapshot subdir")
  assert_true(snapshot.entry_count() == 1, msg="only src/a.mbt")
  assert_true(
    snapshot.entries()[0].path().to_string() == "src/a.mbt",
    msg="scoped path",
  )
  assert_true(calls.length() == 2, msg="two calls")
}

///|
test "include patterns make unmatched files ineligible" {
  let (access, _) = scripted_access(prepare_steps("commit-1"))
  let pol = policy(["**/*.mbt"], [], 10, 1000)
  let handle = prepare_ok(access, local_source("repo", ""), pol)
  let snapshot = match access.snapshot_of(handle) {
    Ok(s) => s
    Err(e) => abort("snapshot: " + e.message())
  }
  let entries = snapshot.entries()
  assert_true(!entries[0].eligible(), msg="README excluded by include list")
  match entries[0].skip_reason() {
    Some(reason) => assert_true(reason.contains("not matched"), msg=reason)
    None => assert_true(false, msg="reason required")
  }
  assert_true(entries[3].eligible(), msg="src/a.mbt matched")
}

///|
test "exclude patterns mark files ineligible with an explicit reason" {
  let (access, _) = scripted_access(prepare_steps("commit-1"))
  let pol = policy([], ["docs/**"], 10, 1000)
  let handle = prepare_ok(access, local_source("repo", ""), pol)
  let snapshot = match access.snapshot_of(handle) {
    Ok(s) => s
    Err(e) => abort("snapshot: " + e.message())
  }
  let entry = snapshot.entries()[1]
  assert_true(entry.path().to_string() == "docs/b.md", msg="entry path")
  assert_true(!entry.eligible(), msg="excluded")
  match entry.skip_reason() {
    Some(reason) => assert_true(reason.contains("excluded"), msg=reason)
    None => assert_true(false, msg="reason required")
  }
}

///|
test "max_files cap is an explicit provider error" {
  let (access, _) = scripted_access(prepare_steps("commit-1"))
  match
    access.prepare(local_source("repo", ""), policy([], [], 2, 1000), token()) {
    Ok(_) =>
      assert_true(false, msg="max_files=2 must fail with 3 eligible files")
    Err(e) => assert_true(e.message().contains("max_files=2"), msg=e.message())
  }
}

///|
test "max_bytes cap is an explicit provider error" {
  let (access, _) = scripted_access(prepare_steps("commit-1"))
  match
    access.prepare(local_source("repo", ""), policy([], [], 10, 10), token()) {
    Ok(_) =>
      assert_true(false, msg="max_bytes=10 must fail with 16 eligible bytes")
    Err(e) => assert_true(e.message().contains("max_bytes=10"), msg=e.message())
  }
}

///|
test "missing local path maps to PathNotFound (ADR-015)" {
  // ADR-015: a missing local directory is no longer reported as a git
  // provider (exit 7) failure; the git plumbing still runs first, then the
  // missing path becomes an explicit PathNotFound. Redacted/flattened git
  // diagnostics for a directory with a `.git` marker live in
  // `local_dir_wbtest.mbt` ("wlocal errors").
  let (access, calls) = scripted_access([
    fail_step(
      "rev-parse", "fatal: not a git repository: https://user:pw@example.com/r\n",
      128,
    ),
  ])
  match access.prepare(local_source("repo", ""), allow_all(), token()) {
    Ok(_) => assert_true(false, msg="missing local path must fail")
    Err(e) => {
      assert_true(e.message().contains("path not found"), msg=e.message())
      assert_true(!e.message().contains("pw@"), msg=e.message())
    }
  }
  assert_true(calls.length() == 1, msg="git rev-parse was attempted first")
}

///|
test "remote sources are rejected without executing git" {
  let built = @spi.Source::make_git(
    "https://example.com/secret-token/repo.git",
    None,
    None,
    None,
    "",
  )
  let source = match built {
    Ok(s) => s
    Err(e) => abort("source fixture: " + e.message())
  }
  let (access, calls) = scripted_access([])
  match access.prepare(source, allow_all(), token()) {
    Ok(_) => assert_true(false, msg="remote source must be rejected")
    Err(e) => {
      assert_true(e.message().contains("remote sources"), msg=e.message())
      assert_true(!e.message().contains("secret-token"), msg=e.message())
    }
  }
  assert_true(calls.length() == 0, msg="no git invocation")
}

///|
test "cancellation before prepare is observed without running git" {
  let (access, calls) = scripted_access(prepare_steps("commit-1"))
  let cancel = token()
  cancel.cancel()
  match access.prepare(local_source("repo", ""), allow_all(), cancel) {
    Ok(_) => assert_true(false, msg="cancelled prepare must fail")
    Err(e) => assert_true(e.message() == "cancelled", msg=e.message())
  }
  assert_true(calls.length() == 0, msg="no git invocation")
  assert_true(access.prepared_count() == 0, msg="no half-built snapshot")
}

///|
test "cancellation during rev-parse stops before ls-tree" {
  let cancel = token()
  let (access, calls) = scripted_access([
    cancelling_step("rev-parse", "commit-1\n", cancel),
    step("ls-tree", standard_tree()),
  ])
  match access.prepare(local_source("repo", ""), allow_all(), cancel) {
    Ok(_) => assert_true(false, msg="cancelled prepare must fail")
    Err(e) => assert_true(e.message() == "cancelled", msg=e.message())
  }
  assert_true(calls.length() == 1, msg="ls-tree must not run")
  assert_true(access.prepared_count() == 0, msg="no half-built snapshot")
}

///|
test "cancellation during ls-tree stops before publishing a snapshot" {
  let cancel = token()
  let (access, calls) = scripted_access([
    step("rev-parse", "commit-1\n"),
    cancelling_step("ls-tree", standard_tree(), cancel),
  ])
  match access.prepare(local_source("repo", ""), allow_all(), cancel) {
    Ok(_) => assert_true(false, msg="cancelled prepare must fail")
    Err(e) => assert_true(e.message() == "cancelled", msg=e.message())
  }
  assert_true(
    calls.length() == 2,
    msg="both plumbing calls ran before the cancel",
  )
  assert_true(access.prepared_count() == 0, msg="no half-built snapshot")
}

///|
test "missing local path diagnostics stay single-line without control chars (ADR-015)" {
  // ADR-015: a missing local path is PathNotFound (no git stderr echoed).
  // Flattened/redacted git stderr for a directory carrying `.git` is asserted
  // by the whitebox test `wlocal errors` in local_dir_wbtest.mbt.
  let (access, _) = scripted_access([
    fail_step("rev-parse", "fatal\u{1b}[31mboom\nsecond\u{0}line", 128),
  ])
  match access.prepare(local_source("repo", ""), allow_all(), token()) {
    Ok(_) => assert_true(false, msg="missing local path must fail")
    Err(e) => {
      assert_true(!e.message().contains("\u{1b}"), msg="no ANSI escape")
      assert_true(!e.message().contains("\n"), msg="single line")
      assert_true(!e.message().contains("\u{0}"), msg="no NUL")
      assert_true(e.message().contains("path not found"), msg=e.message())
    }
  }
}

///|
test "over-long glob patterns are rejected as an invalid policy" {
  let mut long = ""
  let mut i = 0
  while i < 300 {
    long = long + "a"
    i = i + 1
  }
  let (access, calls) = scripted_access([])
  match
    access.prepare(
      local_source("repo", ""),
      policy([long], [], 10, 1000),
      token(),
    ) {
    Ok(_) => assert_true(false, msg="over-long pattern must fail")
    Err(e) => assert_true(e.message().contains("longer than"), msg=e.message())
  }
  assert_true(calls.length() == 0, msg="no git invocation")
}

///|
test "manifest fingerprint includes kind and is stable" {
  let path = match @model.RepoPath::parse("src/a.mbt") {
    Ok(p) => p
    Err(e) => abort("path fixture: " + e.message())
  }
  let source_built = @model.FileEntry::make(
    path,
    10,
    "moonbit",
    @model.FileKind::Source,
    "h-a",
    true,
    None,
    @model.Sensitivity::Normal,
  )
  let source = match source_built {
    Ok(e) => e
    Err(e) => abort("entry fixture: " + e.message())
  }
  let test_built = @model.FileEntry::make(
    path,
    10,
    "moonbit",
    @model.FileKind::Test,
    "h-a",
    true,
    None,
    @model.Sensitivity::Normal,
  )
  let test_entry = match test_built {
    Ok(e) => e
    Err(e) => abort("entry fixture: " + e.message())
  }
  let a = @git.manifest_fingerprint([source])
  let b = @git.manifest_fingerprint([test_entry])
  let c = @git.manifest_fingerprint([source])
  assert_true(a != b, msg="kind-only change must change the fingerprint")
  assert_true(a == c, msg="identical entries are stable")
  assert_true(a.has_prefix("mh2-"), msg=a)
}

///|
test "unknown snapshot handles are rejected by manifest and snapshot_of" {
  let (access, _, _) = prepared_fixture()
  let missing = match @spi.SnapshotHandle::make("no-such-snapshot") {
    Ok(h) => h
    Err(e) => abort("handle fixture: " + e.message())
  }
  match access.manifest(missing) {
    Ok(_) => assert_true(false, msg="unknown manifest handle must fail")
    Err(e) =>
      assert_true(e.message().contains("snapshot not found"), msg=e.message())
  }
  match access.snapshot_of(missing) {
    Ok(_) => assert_true(false, msg="unknown snapshot must fail")
    Err(e) =>
      assert_true(e.message().contains("snapshot not found"), msg=e.message())
  }
}

///|
test "include globs are case-sensitive and support ? and *" {
  let (access, _) = scripted_access(prepare_steps("commit-1"))
  // Lower-case pattern must not match the upper-case README.
  let pol = policy(["**/readme.md", "src/?.mbt"], [], 10, 1000)
  let handle = prepare_ok(access, local_source("repo", ""), pol)
  let snapshot = match access.snapshot_of(handle) {
    Ok(s) => s
    Err(e) => abort("snapshot: " + e.message())
  }
  assert_true(!snapshot.entries()[0].eligible(), msg="case-sensitive miss")
  assert_true(snapshot.entries()[3].eligible(), msg="single-character wildcard")
}

///|
test "manifest next_batch(0) is empty and does not advance the cursor" {
  let (access, handle, _) = prepared_fixture()
  let stream = match access.manifest(handle) {
    Ok(s) => s
    Err(e) => abort("manifest: " + e.message())
  }
  match stream.next_batch(0) {
    Ok(batch) => assert_true(batch.length() == 0, msg="zero batch is empty")
    Err(e) => assert_true(false, msg=e.message())
  }
  match stream.next_batch(2) {
    Ok(batch) => {
      assert_true(batch.length() == 2, msg="two entries")
      assert_true(
        batch[0].entry().path().to_string() == "README.md",
        msg="cursor not advanced",
      )
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "resolved commit and snapshot id are exposed for diagnostics" {
  let (access, handle, _) = prepared_fixture()
  match access.resolved_commit(handle) {
    Ok(commit) => assert_true(commit == "commit-1", msg=commit)
    Err(e) => assert_true(false, msg=e.message())
  }
  let missing = match @spi.SnapshotHandle::make("no-such-snapshot") {
    Ok(h) => h
    Err(e) => abort("handle fixture: " + e.message())
  }
  match access.resolved_commit(missing) {
    Ok(_) => assert_true(false, msg="unknown handle must fail")
    Err(e) =>
      assert_true(e.message().contains("snapshot not found"), msg=e.message())
  }
}

///|
test "prepared_count tracks prepared snapshots" {
  let (access, handle, _) = prepared_fixture()
  assert_true(access.prepared_count() == 1, msg="one prepared snapshot")
  assert_true(handle.snapshot_id().length() > 0, msg="non-empty snapshot id")
}

///|
/// ADR-019 G-HANDOFF: a repeated local git prepare with the same
/// (repo_dir, resolved commit, subdir, policy_hash) reuses the cached snapshot
/// and does not run `ls-tree` again; a different policy prepares a new entry.
test "prepare reuses cached local git snapshot and skips ls-tree" {
  let steps = prepare_steps("commit-1") +
    [step("rev-parse --verify HEAD^{commit}", "commit-1\n")] +
    [step("rev-parse --verify HEAD^{commit}", "commit-1\n")] +
    [step("ls-tree -r -l -z --full-tree", standard_tree())]
  let (access, calls) = scripted_access(steps)
  let first = prepare_ok(access, local_source("repo", ""), allow_all())
  let second = prepare_ok(access, local_source("repo", ""), allow_all())
  assert_eq(second.snapshot_id(), first.snapshot_id())
  assert_eq(access.prepared_count(), 1)
  assert_eq(calls.length(), 3)
  assert_true(
    calls[2].contains("rev-parse --verify HEAD^{commit}"),
    msg="cache hit still resolves the commit but skips ls-tree: " + calls[2],
  )
  // A different policy hash is a cache miss and prepares a fresh snapshot.
  let third = prepare_ok(
    access,
    local_source("repo", ""),
    policy([], [], 10, 1000),
  )
  assert_true(
    third.snapshot_id() != first.snapshot_id(),
    msg="different policy must produce a new snapshot id",
  )
  assert_eq(access.prepared_count(), 2)
  assert_eq(calls.length(), 5)
}
