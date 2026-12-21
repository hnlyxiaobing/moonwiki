// Blackbox L0 tests for build_manifest: filtering, limits, dedupe, sorting,
// identity validation and determinism.

///|
test "build_manifest produces an eligible entry and counts it" {
  let policy = simple_policy(1_000_000, 100, 100_000)
  let result = ok_result(policy, [raw("src/a.mbt", 10)])
  assert_eq(result.eligible_count(), 1)
  assert_eq(result.skipped_count(), 0)
  let snapshot = result.snapshot()
  assert_eq(snapshot.entry_count(), 1)
  let entry = find_entry(snapshot, "src/a.mbt")
  assert_true(entry.eligible(), msg="eligible")
  assert_true(entry.skip_reason() == None, msg="no skip reason")
}

///|
test "build_manifest sorts entries with RepoPath::compare" {
  let policy = simple_policy(1_000_000, 100, 100_000)
  let snapshot = ok_snapshot(policy, [
    raw("z.mbt", 1),
    raw("a/b.mbt", 1),
    raw("m.mbt", 1),
    raw("A.mbt", 1),
  ])
  let paths = entry_paths(snapshot)
  assert_eq(paths[0], "A.mbt")
  assert_eq(paths[1], "a/b.mbt")
  assert_eq(paths[2], "m.mbt")
  assert_eq(paths[3], "z.mbt")
}

///|
test "build_manifest collapses exact duplicates with identical metadata" {
  let policy = simple_policy(1_000_000, 100, 100_000)
  let result = ok_result(policy, [raw("src/a.mbt", 10), raw("src/a.mbt", 10)])
  assert_eq(result.snapshot().entry_count(), 1)
  assert_eq(result.eligible_count(), 1)
}

///|
test "build_manifest rejects duplicates with conflicting metadata" {
  let policy = simple_policy(1_000_000, 100, 100_000)
  match run(policy, [raw("src/a.mbt", 10), raw("src/a.mbt", 20)]) {
    Ok(_) => assert_true(false, msg="conflicting duplicate must be rejected")
    Err(e) =>
      assert_true(e.message().contains("conflicting metadata"), msg=e.message())
  }
}

///|
test "build_manifest rejects case-only path collisions" {
  let policy = simple_policy(1_000_000, 100, 100_000)
  match run(policy, [raw("Src/a.mbt", 1), raw("src/a.mbt", 1)]) {
    Ok(_) => assert_true(false, msg="case-only collision must be rejected")
    Err(e) =>
      assert_true(e.message().contains("differ only by case"), msg=e.message())
  }
}

///|
test "build_manifest skips binary files with a reason" {
  let policy = simple_policy(1_000_000, 100, 100_000)
  let snapshot = ok_snapshot(policy, [raw_binary("assets/blob.dat", 10)])
  assert_skip(find_entry(snapshot, "assets/blob.dat"), "binary file")
}

///|
test "build_manifest skips build output directories" {
  let policy = simple_policy(1_000_000, 100, 100_000)
  let snapshot = ok_snapshot(policy, [
    raw("dist/bundle.js", 10),
    raw("src/ok.mbt", 1),
  ])
  assert_skip(find_entry(snapshot, "dist/bundle.js"), "build artifact")
  assert_true(find_entry(snapshot, "src/ok.mbt").eligible(), msg="source stays")
}

///|
test "build_manifest skips compiled object suffixes" {
  let policy = simple_policy(1_000_000, 100, 100_000)
  let snapshot = ok_snapshot(policy, [raw("src/app.o", 10)])
  assert_skip(find_entry(snapshot, "src/app.o"), "build artifact")
}

///|
test "build_manifest skips dependency directories" {
  let policy = simple_policy(1_000_000, 100, 100_000)
  let snapshot = ok_snapshot(policy, [raw("node_modules/pkg/index.js", 10)])
  assert_skip(
    find_entry(snapshot, "node_modules/pkg/index.js"),
    "dependency directory",
  )
}

///|
test "build_manifest skips dependency lock files" {
  let policy = simple_policy(1_000_000, 100, 100_000)
  let snapshot = ok_snapshot(policy, [
    raw("Cargo.lock", 10),
    raw("package-lock.json", 10),
    raw("go.sum", 10),
  ])
  assert_skip(find_entry(snapshot, "Cargo.lock"), "lock file")
  assert_skip(find_entry(snapshot, "package-lock.json"), "lock file")
  assert_skip(find_entry(snapshot, "go.sum"), "lock file")
}

///|
test "build_manifest skips archive containers" {
  let policy = simple_policy(1_000_000, 100, 100_000)
  let snapshot = ok_snapshot(policy, [raw("release/pkg.tar.gz", 10)])
  assert_skip(find_entry(snapshot, "release/pkg.tar.gz"), "archive file")
}

///|
test "build_manifest skips media files case-insensitively" {
  let policy = simple_policy(1_000_000, 100, 100_000)
  let snapshot = ok_snapshot(policy, [raw("assets/logo.PNG", 10)])
  assert_skip(find_entry(snapshot, "assets/logo.PNG"), "media file")
}

///|
test "exclude wins when include and exclude both match" {
  let policy = make_policy(
    1_000_000,
    100,
    100_000,
    ["src/**"],
    ["src/gen/**"],
    @inventory.SkipCategories::all(),
    [],
  )
  let snapshot = ok_snapshot(policy, [
    raw("src/gen/generated.mbt", 10),
    raw("src/main.mbt", 1),
  ])
  assert_skip(
    find_entry(snapshot, "src/gen/generated.mbt"),
    "excluded by policy",
  )
  assert_true(
    find_entry(snapshot, "src/main.mbt").eligible(),
    msg="include match",
  )
}

///|
test "include whitelist skips non-matching paths" {
  let policy = make_policy(
    1_000_000,
    100,
    100_000,
    ["src/**"],
    [],
    @inventory.SkipCategories::all(),
    [],
  )
  let snapshot = ok_snapshot(policy, [raw("docs/readme.md", 10)])
  assert_skip(find_entry(snapshot, "docs/readme.md"), "not included by policy")
}

///|
test "sensitive-path rules skip and mark entries sensitive" {
  let policy = make_policy(
    1_000_000,
    100,
    100_000,
    [],
    [],
    @inventory.SkipCategories::all(),
    ["**/.env*"],
  )
  let snapshot = ok_snapshot(policy, [
    raw(".env", 10),
    raw("app/.env.local", 10),
  ])
  let root_env = find_entry(snapshot, ".env")
  assert_skip(root_env, "sensitive path")
  assert_true(
    root_env.sensitivity() == @model.Sensitivity::Sensitive,
    msg="sensitivity class",
  )
  assert_skip(find_entry(snapshot, "app/.env.local"), "sensitive path")
}

///|
test "upstream sensitive signal skips the entry" {
  let policy = simple_policy(1_000_000, 100, 100_000)
  let snapshot = ok_snapshot(policy, [raw_sensitive("config/creds.txt", 10)])
  assert_skip(find_entry(snapshot, "config/creds.txt"), "sensitive path")
}

///|
test "skip priority reports sensitive before binary" {
  let policy = make_policy(
    1_000_000,
    100,
    100_000,
    [],
    [],
    @inventory.SkipCategories::all(),
    ["**/secret.bin"],
  )
  let file = @inventory.RawFileEntry::make(
    "secret.bin",
    10,
    "",
    @model.FileKind::Other,
    "h",
    true,
    false,
  )
  let snapshot = ok_snapshot(policy, [file])
  assert_skip(find_entry(snapshot, "secret.bin"), "sensitive path")
}

///|
test "disabling skip categories makes binary and media eligible" {
  let policy = make_policy(
    1_000_000,
    100,
    100_000,
    [],
    [],
    @inventory.SkipCategories::none(),
    [],
  )
  let snapshot = ok_snapshot(policy, [
    raw_binary("blob.bin", 10),
    raw("logo.png", 10),
  ])
  assert_true(find_entry(snapshot, "blob.bin").eligible(), msg="binary allowed")
  assert_true(find_entry(snapshot, "logo.png").eligible(), msg="media allowed")
}

///|
test "repository byte limit yields RepositoryTooLarge" {
  let policy = simple_policy(10, 100, 100)
  match run(policy, [raw("a.mbt", 6), raw("b.mbt", 6)]) {
    Ok(_) => assert_true(false, msg="repository limit must fail")
    Err(e) =>
      assert_true(e.message().contains("repository size"), msg=e.message())
  }
}

///|
test "file-count limit yields TooManyFiles" {
  let policy = simple_policy(1_000_000, 1, 100)
  match run(policy, [raw("a.mbt", 1), raw("b.mbt", 1)]) {
    Ok(_) => assert_true(false, msg="file-count limit must fail")
    Err(e) => assert_true(e.message().contains("file count"), msg=e.message())
  }
}

///|
test "per-file byte limit yields FileTooLarge" {
  let policy = simple_policy(1_000_000, 100, 5)
  match run(policy, [raw("big.mbt", 6)]) {
    Ok(_) => assert_true(false, msg="per-file limit must fail")
    Err(e) =>
      assert_true(
        e.message().contains("exceeding the per-file limit"),
        msg=e.message(),
      )
  }
}

///|
// ADR-025: the repository-wide caps (file count and summed bytes) still apply
// to every reported file before filtering, while `max_file_bytes` is a read cap
// enforced only on entries that classification keeps eligible. The old
// assertion in this test (skipped oversized binary -> FileTooLarge) encoded the
// pre-ADR-025 contract; it is rewritten here for both halves of the new one.
test "repository caps apply to all reported files before filtering" {
  let count_policy = simple_policy(1_000_000, 1, 5)
  match run(count_policy, [raw("a.mbt", 1), raw_binary("huge.bin", 1)]) {
    Ok(_) => assert_true(false, msg="file-count cap covers skipped files")
    Err(e) => assert_true(e.message().contains("file count"), msg=e.message())
  }
  let size_policy = simple_policy(5, 100, 100)
  match run(size_policy, [raw("a.mbt", 3), raw_binary("huge.bin", 3)]) {
    Ok(_) => assert_true(false, msg="repository byte cap covers skipped files")
    Err(e) =>
      assert_true(e.message().contains("repository size"), msg=e.message())
  }
}

///|
// ADR-025: `max_file_bytes` is a read cap. Binary, media and excluded files
// are never read, so exceeding the cap on them must not reject the repository.
test "per-file read cap skips ineligible oversized files without failing" {
  let policy = make_policy(
    1_000_000,
    100,
    5,
    [],
    [".qoder/**"],
    @inventory.SkipCategories::all(),
    [],
  )
  let snapshot = ok_snapshot(policy, [
    raw_binary("huge.bin", 6),
    raw("assets/logo.png", 7),
    raw(".qoder/repowiki/meta.json", 8),
  ])
  assert_skip(find_entry(snapshot, "huge.bin"), "binary file")
  assert_skip(find_entry(snapshot, "assets/logo.png"), "media file")
  assert_skip(
    find_entry(snapshot, ".qoder/repowiki/meta.json"),
    "excluded by policy",
  )
}

///|
// ADR-025: an eligible file over `max_file_bytes` still fails with
// FileTooLarge, and the first offending path in sorted order is deterministic
// even when skipped oversized files are present in the same input.
test "per-file read cap rejects eligible oversized files deterministically" {
  let policy = simple_policy(1_000_000, 100, 5)
  match run(policy, [raw("a/big.mbt", 6), raw_binary("a/huge.bin", 100)]) {
    Ok(_) => assert_true(false, msg="eligible file over the read cap must fail")
    Err(e) =>
      assert_true(
        e.message().contains("\"a/big.mbt\"") &&
        e.message().contains("exceeding the per-file limit"),
        msg=e.message(),
      )
  }
  match run(policy, [raw("z.mbt", 6), raw("m.mbt", 7)]) {
    Ok(_) =>
      assert_true(false, msg="eligible files over the read cap must fail")
    Err(e) =>
      assert_true(
        e.message().contains("\"m.mbt\""),
        msg="first oversized path in sorted order is reported: " + e.message(),
      )
  }
}

///|
test "negative size yields InvalidSize" {
  let policy = simple_policy(1_000_000, 100, 100_000)
  match run(policy, [raw("bad.mbt", -1)]) {
    Ok(_) => assert_true(false, msg="negative size must fail")
    Err(e) =>
      assert_true(e.message().contains("must not be negative"), msg=e.message())
  }
}

///|
test "structurally invalid path yields InvalidPath" {
  let policy = simple_policy(1_000_000, 100, 100_000)
  match run(policy, [raw("/absolute/path.mbt", 1)]) {
    Ok(_) => assert_true(false, msg="absolute path must fail")
    Err(e) =>
      assert_true(
        e.message().contains("invalid repository path"),
        msg=e.message(),
      )
  }
}

///|
test "reserved Windows name yields ReservedName" {
  let policy = simple_policy(1_000_000, 100, 100_000)
  match run(policy, [raw("docs/CON", 1)]) {
    Ok(_) => assert_true(false, msg="reserved name must fail")
    Err(e) => assert_true(e.message().contains("reserved"), msg=e.message())
  }
}

///|
test "trailing dot yields TrailingDotOrSpace" {
  let policy = simple_policy(1_000_000, 100, 100_000)
  match run(policy, [raw("docs/notes.", 1)]) {
    Ok(_) => assert_true(false, msg="trailing dot must fail")
    Err(e) => assert_true(e.message().contains("space or dot"), msg=e.message())
  }
}

///|
test "empty snapshot_id is rejected by the model guard" {
  match
    run_input("", Some("c"), @model.SourceKind::Git, "", "p", "m", [
      raw("a.mbt", 1),
    ]) {
    Ok(_) => assert_true(false, msg="empty snapshot_id must fail")
    Err(e) => assert_true(e.message().contains("snapshot_id"), msg=e.message())
  }
}

///|
test "empty manifest_hash is rejected by the model guard" {
  match
    run_input("s", Some("c"), @model.SourceKind::Git, "", "p", "", [
      raw("a.mbt", 1),
    ]) {
    Ok(_) => assert_true(false, msg="empty manifest_hash must fail")
    Err(e) =>
      assert_true(e.message().contains("manifest_hash"), msg=e.message())
  }
}

///|
test "empty policy hash is rejected by the model guard" {
  match
    run_input("s", Some("c"), @model.SourceKind::Git, "", "", "m", [
      raw("a.mbt", 1),
    ]) {
    Ok(_) => assert_true(false, msg="empty policy hash must fail")
    Err(e) =>
      assert_true(
        e.message().contains("inventory_policy_hash"),
        msg=e.message(),
      )
  }
}

///|
test "LocalDirectory with a commit is rejected" {
  match
    run_input("s", Some("c"), @model.SourceKind::LocalDirectory, "", "p", "m", [
      raw("a.mbt", 1),
    ]) {
    Ok(_) => assert_true(false, msg="LocalDirectory commit must fail")
    Err(e) =>
      assert_true(
        e.message().contains("must not carry a commit"),
        msg=e.message(),
      )
  }
}

///|
test "invalid subdir is rejected" {
  match
    run_input("s", Some("c"), @model.SourceKind::Git, "../out", "p", "m", []) {
    Ok(_) => assert_true(false, msg="invalid subdir must fail")
    Err(e) => assert_true(e.message().contains("subdir"), msg=e.message())
  }
}

///|
test "every entry obeys the eligible/skip-reason invariant" {
  let policy = simple_policy(1_000_000, 100, 100_000)
  let result = ok_result(policy, [
    raw("src/a.mbt", 1),
    raw_binary("blob.dat", 1),
    raw("assets/x.png", 1),
  ])
  for entry in result.snapshot().entries() {
    if entry.eligible() {
      assert_true(entry.skip_reason() == None, msg="eligible has no reason")
    } else {
      match entry.skip_reason() {
        Some(reason) => assert_true(reason.length() > 0, msg="non-empty reason")
        None => assert_true(false, msg="skipped entry needs a reason")
      }
    }
  }
  assert_eq(result.eligible_count(), 1)
  assert_eq(result.skipped_count(), 2)
}

///|
test "an empty file list yields an empty snapshot" {
  let policy = simple_policy(1_000_000, 100, 100_000)
  let result = ok_result(policy, [])
  assert_eq(result.snapshot().entry_count(), 0)
  assert_eq(result.eligible_count(), 0)
  assert_eq(result.skipped_count(), 0)
}

///|
test "build_manifest is deterministic for identical input" {
  let policy = simple_policy(1_000_000, 100, 100_000)
  let files = [raw("b.mbt", 2), raw_binary("a.bin", 3), raw("a/c.mbt", 4)]
  let first = ok_snapshot(policy, files)
  let second = ok_snapshot(policy, files)
  assert_true(first == second, msg="snapshots must be identical")
}

///|
test "build_manifest preserves language, kind, commit and subdir" {
  let file = @inventory.RawFileEntry::make(
    "docs/guide.md",
    10,
    "markdown",
    @model.FileKind::Documentation,
    "hash:guide",
    false,
    false,
  )
  let result = match
    run_input(
      "snap-9",
      Some("commit-9"),
      @model.SourceKind::Git,
      "src/core",
      "policy-9",
      "manifest-9",
      [file],
    ) {
    Ok(r) => r
    Err(e) => abort("fixture build failed: " + e.message())
  }
  let snapshot = result.snapshot()
  assert_true(snapshot.commit() == Some("commit-9"), msg="commit")
  assert_eq(snapshot.subdir(), "src/core")
  assert_eq(snapshot.snapshot_id(), "snap-9")
  let entry = find_entry(snapshot, "docs/guide.md")
  assert_eq(entry.language(), "markdown")
  assert_true(entry.kind() == @model.FileKind::Documentation, msg="kind")
  assert_eq(entry.content_hash(), "hash:guide")
  assert_eq(entry.size(), 10)
}

///|
test "build_manifest records skipped entries in sorted path order" {
  let policy = simple_policy(1_000_000, 100, 100_000)
  let snapshot = ok_snapshot(policy, [
    raw("z/logo.png", 1),
    raw("b.mbt", 1),
    raw("a/blob.bin", 1),
  ])
  let paths = entry_paths(snapshot)
  assert_eq(paths[0], "a/blob.bin")
  assert_eq(paths[1], "b.mbt")
  assert_eq(paths[2], "z/logo.png")
}
