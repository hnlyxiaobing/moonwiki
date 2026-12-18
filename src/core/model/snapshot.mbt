///|
/// A single file recorded in a snapshot.
///
/// `size` is non-negative and `content_hash` is non-empty. When `eligible` is
/// `false` a non-empty `skip_reason` is required (no silent exclusion); when
/// `eligible` is `true` no skip reason may be present.
#derive(Eq, Debug)
pub struct FileEntry {
  path : RepoPath
  size : Int32
  language : String
  kind : FileKind
  content_hash : String
  eligible : Bool
  skip_reason : String?
  sensitivity : Sensitivity
}

///|
/// Construct a validated `FileEntry`. Invalid input yields `Err`.
pub fn FileEntry::make(
  path : RepoPath,
  size : Int32,
  language : String,
  kind : FileKind,
  content_hash : String,
  eligible : Bool,
  skip_reason : String?,
  sensitivity : Sensitivity,
) -> Result[FileEntry, ModelError] {
  if content_hash.length() == 0 {
    return Err(EmptyIdentity("content_hash"))
  }
  if size < 0 {
    return Err(NegativeSize)
  }
  if !eligible {
    let valid_reason = match skip_reason {
      Some(r) => r.length() > 0
      None => false
    }
    if !valid_reason {
      return Err(MissingSkipReason)
    }
  } else {
    match skip_reason {
      Some(_) => return Err(UnexpectedSkipReason)
      None => ()
    }
  }
  Ok(FileEntry::{
    path,
    size,
    language,
    kind,
    content_hash,
    eligible,
    skip_reason,
    sensitivity,
  })
}

///|
/// The repository-relative path of the entry.
pub fn FileEntry::path(self : FileEntry) -> RepoPath {
  self.path
}

///|
/// Size in bytes (non-negative).
pub fn FileEntry::size(self : FileEntry) -> Int32 {
  self.size
}

///|
/// Detected language identifier (may be empty when unknown).
pub fn FileEntry::language(self : FileEntry) -> String {
  self.language
}

///|
/// Classified kind of the entry.
pub fn FileEntry::kind(self : FileEntry) -> FileKind {
  self.kind
}

///|
/// Content hash of the file (non-empty).
pub fn FileEntry::content_hash(self : FileEntry) -> String {
  self.content_hash
}

///|
/// Whether the entry is eligible for indexing.
pub fn FileEntry::eligible(self : FileEntry) -> Bool {
  self.eligible
}

///|
/// Why the entry was excluded; present iff `eligible` is `false`.
pub fn FileEntry::skip_reason(self : FileEntry) -> String? {
  self.skip_reason
}

///|
/// Sensitivity classification of the entry.
pub fn FileEntry::sensitivity(self : FileEntry) -> Sensitivity {
  self.sensitivity
}

///|
/// An immutable snapshot of a source at a point in inventory.
///
/// Invariants enforced by `make`:
/// - `snapshot_id`, `inventory_policy_hash` and `manifest_hash` are non-empty.
/// - A `LocalDirectory` snapshot never carries a `commit`.
/// - `subdir` is either the root (`""`) or a valid `RepoPath`.
/// - Entries are sorted by case-sensitive path and contain no duplicate path.
///
/// This package stores and validates identity fields supplied by upstream; it
/// does not compute hashes or snapshot IDs itself.
#derive(Eq, Debug)
pub struct Snapshot {
  snapshot_id : String
  commit : String?
  source_kind : SourceKind
  subdir : String
  inventory_policy_hash : String
  manifest_hash : String
  entries : Array[FileEntry]
}

///|
/// Construct a validated `Snapshot`. Entries are copied, sorted and
/// de-duplicated by case-sensitive path; the caller's array is not mutated.
pub fn Snapshot::make(
  snapshot_id : String,
  commit : String?,
  source_kind : SourceKind,
  subdir : String,
  inventory_policy_hash : String,
  manifest_hash : String,
  entries : Array[FileEntry],
) -> Result[Snapshot, ModelError] {
  if snapshot_id.length() == 0 {
    return Err(EmptyIdentity("snapshot_id"))
  }
  if inventory_policy_hash.length() == 0 {
    return Err(EmptyIdentity("inventory_policy_hash"))
  }
  if manifest_hash.length() == 0 {
    return Err(EmptyIdentity("manifest_hash"))
  }
  if subdir.length() > 0 {
    match RepoPath::parse(subdir) {
      Ok(_) => ()
      Err(_) => return Err(InvalidSubdir)
    }
  }
  match source_kind {
    LocalDirectory =>
      match commit {
        Some(_) => return Err(LocalDirectoryCommit)
        None => ()
      }
    Git => ()
  }
  let sorted = entries.copy()
  sorted.sort_by(fn(a, b) { a.path.compare(b.path) })
  let n = sorted.length()
  let mut i = 1
  while i < n {
    if sorted[i].path == sorted[i - 1].path {
      return Err(DuplicatePath(sorted[i].path.to_string()))
    }
    i = i + 1
  }
  Ok(Snapshot::{
    snapshot_id,
    commit,
    source_kind,
    subdir,
    inventory_policy_hash,
    manifest_hash,
    entries: sorted,
  })
}

///|
/// The snapshot identity (non-empty).
pub fn Snapshot::snapshot_id(self : Snapshot) -> String {
  self.snapshot_id
}

///|
/// The source commit, if any (always `None` for `LocalDirectory`).
pub fn Snapshot::commit(self : Snapshot) -> String? {
  self.commit
}

///|
/// The kind of source the snapshot was taken from.
pub fn Snapshot::source_kind(self : Snapshot) -> SourceKind {
  self.source_kind
}

///|
/// The explicit reason a snapshot has no commit, or `None` when a commit is
/// present (ADR-015). A local directory is commit-less by construction and is
/// recorded as `local-directory-no-commit`; a git snapshot whose commit was not
/// observed is `git-commit-missing`. Never fabricates a commit.
pub fn Snapshot::commit_reason(self : Snapshot) -> String? {
  match self.commit {
    Some(_) => None
    None =>
      match self.source_kind {
        LocalDirectory => Some(LOCAL_DIRECTORY_NO_COMMIT)
        Git => Some("git-commit-missing")
      }
  }
}

///|
/// The subdirectory scope; `""` denotes the repository root.
pub fn Snapshot::subdir(self : Snapshot) -> String {
  self.subdir
}

///|
/// Hash of the inventory policy that produced this snapshot (non-empty).
pub fn Snapshot::inventory_policy_hash(self : Snapshot) -> String {
  self.inventory_policy_hash
}

///|
/// Hash of the snapshot manifest (non-empty).
pub fn Snapshot::manifest_hash(self : Snapshot) -> String {
  self.manifest_hash
}

///|
/// Number of entries in the snapshot.
pub fn Snapshot::entry_count(self : Snapshot) -> Int32 {
  self.entries.length()
}

///|
/// A read-only view over the snapshot entries (sorted by case-sensitive path).
/// Mutating the returned view is impossible; the underlying snapshot array is
/// never exposed as a mutable array.
pub fn Snapshot::entries(self : Snapshot) -> ArrayView[FileEntry] {
  self.entries.clamped_view()
}

///|
/// Look up an entry by exact (case-sensitive) path.
pub fn Snapshot::find_entry(self : Snapshot, path : RepoPath) -> FileEntry? {
  match self.entries.search_by(fn(e) { e.path == path }) {
    Some(i) => Some(self.entries[i])
    None => None
  }
}

///|
/// Validate that `evidence` belongs to this snapshot: its path must exist, the
/// referenced entry must be eligible, and the evidence `content_hash` must
/// match the entry. Does not assert cross-page `evidence_id` uniqueness.
pub fn Snapshot::check_evidence(
  self : Snapshot,
  evidence : Evidence,
) -> Result[Unit, ModelError] {
  let entry = match self.find_entry(evidence.path()) {
    Some(e) => e
    None => return Err(EvidencePathNotFound(evidence.path().to_string()))
  }
  if !entry.eligible {
    return Err(EvidenceFileNotEligible(entry.path.to_string()))
  }
  if entry.content_hash != evidence.content_hash() {
    return Err(EvidenceContentHashMismatch(entry.path.to_string()))
  }
  Ok(())
}
