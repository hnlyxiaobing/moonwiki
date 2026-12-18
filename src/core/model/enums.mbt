///|
/// The explicit missing-commit reason recorded for a `LocalDirectory` snapshot
/// (ADR-015): `commit: "local-directory-no-commit"` in page frontmatter, state,
/// report and index manifest instead of a fabricated commit.
pub const LOCAL_DIRECTORY_NO_COMMIT : String = "local-directory-no-commit"

///|
/// The kind of source a snapshot was taken from.
///
/// `v1` only recognizes Git repositories and local directories. A
/// `LocalDirectory` snapshot never carries a commit; callers must not forge
/// one (enforced by `Snapshot::make`).
#derive(Eq, Debug)
pub(all) enum SourceKind {
  /// A Git repository (commit may be present or absent).
  Git
  /// A non-Git local directory; commit is always absent.
  LocalDirectory
}

///|
/// Whether a file is eligible for indexing, and why not.
///
/// These categories only express the architecture's existing classification;
/// they carry no trust escalation or redaction behavior.
#derive(Eq, Debug)
pub(all) enum FileKind {
  /// Source code.
  Source
  /// Documentation (e.g. Markdown, docs).
  Documentation
  /// Configuration files.
  Config
  /// Manifest / inventory files.
  Manifest
  /// Test files.
  Test
  /// Anything not covered above.
  Other
}

///|
/// Sensitivity classification of a file.
///
/// `Unknown` means no classification was performed; this package performs no
/// scanning and never upgrades sensitivity on its own.
#derive(Eq, Debug)
pub(all) enum Sensitivity {
  /// Not classified.
  Unknown
  /// Normal, non-sensitive content.
  Normal
  /// Sensitive content (handled by the inventory layer, not here).
  Sensitive
}
