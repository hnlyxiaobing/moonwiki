// ADR-019 C0 / G-HANDOFF whitebox regression against a *real* local git repo.
//
// The git manifest path used to map unknown extensions to an empty language,
// which made `ChunkInput::make` reject eligible `.txt` files with
// `EmptyLanguage` and silently drop them from the index. This fixture writes
// 24 unknown-extension files plus known ones, commits them and checks the
// manifest language labels and the prepare cache against the real system git.

///|
test "C0 real git manifest maps unknown extensions to text and caches prepare" {
  let root = wfresh_root("c0-git-text")
  defer fs_remove_tree(root)
  let work = root + "/work"
  wgit_ok(["init", "--quiet", "-b", "main", work])
  let mut i = 0
  while i < 24 {
    wwrite(
      work + "/notes/note_" + i.to_string() + ".txt",
      "note body " + i.to_string() + "\n",
    )
    i = i + 1
  }
  wwrite(work + "/README.md", "# readme\n")
  wwrite(work + "/src/a.mbt", "fn a() {}\n")
  wgit_ok(["-C", work, "add", "-A"])
  wgit_ok([
    "-C", work, "-c", "user.name=mw", "-c", "user.email=mw@example.com", "commit",
    "--quiet", "-m", "init",
  ])
  let access = GitCliAccess::system()
  let handle = wlocal_prepare_ok(access, work, "", wlocal_allow_all())
  let snapshot = wlocal_snapshot(access, handle)
  let mut text_entries = 0
  for entry in snapshot.entries() {
    let path = entry.path().to_string()
    if path.has_prefix("notes/") && path.has_suffix(".txt") {
      text_entries = text_entries + 1
      assert_true(entry.eligible(), msg="txt eligible: " + path)
      assert_true(
        entry.language() == "text",
        msg=path + " language=" + entry.language(),
      )
      assert_true(entry.kind() == @model.FileKind::Other, msg=path + " kind")
    } else if path == "README.md" {
      assert_true(entry.language() == "markdown", msg=entry.language())
    } else if path == "src/a.mbt" {
      assert_true(entry.language() == "moonbit", msg=entry.language())
    }
  }
  assert_eq(text_entries, 24)
  assert_eq(snapshot.entry_count(), 26)
  assert_eq(access.prepared_count(), 1)
  // Same (repo_dir, commit, subdir, policy_hash) reuses the prepared snapshot.
  let again = wlocal_prepare_ok(access, work, "", wlocal_allow_all())
  assert_eq(again.snapshot_id(), handle.snapshot_id())
  assert_eq(access.prepared_count(), 1)
  // A different policy hash is a cache miss and prepares a new snapshot.
  let other = wlocal_prepare_ok(
    access,
    work,
    "",
    wlocal_policy([], [], 500, 10_000_000),
  )
  assert_true(
    other.snapshot_id() != handle.snapshot_id(),
    msg="policy hash is part of the cache key",
  )
  assert_eq(access.prepared_count(), 2)
  let read = match access.read(handle, "notes/note_0.txt", 1024) {
    Ok(v) => v
    Err(e) => abort("read txt: " + e.message())
  }
  assert_true(!read.truncated(), msg="small txt not truncated")
}
