// ADR-031: canonical snapshot commit propagation for local Git repositories.

///|
test "ADR-031 canonical snapshot keeps resolved commit for a local source" {
  let source = must_spi(@spi.Source::make_local("repo", ""), "local source")
  let policy = must_spi(
    @spi.InventoryPolicy::make([], [], 100, 100000),
    "policy",
  )
  let raw : Array[@inventory.RawFileEntry] = [
    @inventory.RawFileEntry::make(
      "README.md",
      5,
      "text",
      @model.FileKind::Documentation,
      "h-readme",
      false,
      false,
    ),
  ]
  let handle = must_spi(@spi.SnapshotHandle::make("git-1-abc"), "handle")
  let resolved = must(
    @usecases.build_canonical_snapshot_with_commit(
      handle,
      source,
      policy,
      raw,
      Some("abc123"),
    ),
    "resolved snapshot",
  )
  assert_true(
    resolved.source_kind() == @model.SourceKind::Git,
    msg="resolved local git source is SourceKind::Git",
  )
  assert_eq(resolved.commit(), Some("abc123"))
  assert_eq(resolved.commit_reason(), None)
  let unresolved = must(
    @usecases.build_canonical_snapshot_with_commit(
      handle,
      source,
      policy,
      raw,
      None,
    ),
    "unresolved snapshot",
  )
  assert_true(
    unresolved.source_kind() == @model.SourceKind::LocalDirectory,
    msg="local directory without resolved commit stays LocalDirectory",
  )
  assert_eq(unresolved.commit(), None)
  assert_eq(unresolved.commit_reason(), Some("local-directory-no-commit"))
}
