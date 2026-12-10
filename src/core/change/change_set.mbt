///|
/// File-level difference between two snapshots, keyed by `RepoPath` and
/// compared by `content_hash`.
///
/// A path present only in the new snapshot is `added`, a path present only in
/// the old snapshot is `removed`, and a path present in both with a different
/// `content_hash` is `modified`. Identical content at a different path is a
/// removal plus an addition, never a modification.
///
/// The three arrays are disjoint and sorted by `RepoPath::compare` (code-unit
/// lexicographic, case-sensitive). Equal snapshots produce empty arrays, and
/// repeated comparison of equal input yields equal values.
#derive(Eq, Debug)
pub struct ChangeSet {
  added : Array[@model.RepoPath]
  removed : Array[@model.RepoPath]
  modified : Array[@model.RepoPath]
}

///|
/// Paths present only in the new snapshot, sorted by `RepoPath::compare`.
pub fn ChangeSet::added(self : ChangeSet) -> ArrayView[@model.RepoPath] {
  self.added.clamped_view()
}

///|
/// Paths present only in the old snapshot, sorted by `RepoPath::compare`.
pub fn ChangeSet::removed(self : ChangeSet) -> ArrayView[@model.RepoPath] {
  self.removed.clamped_view()
}

///|
/// Paths present in both snapshots with a different `content_hash`, sorted by
/// `RepoPath::compare`.
pub fn ChangeSet::modified(self : ChangeSet) -> ArrayView[@model.RepoPath] {
  self.modified.clamped_view()
}

///|
/// Whether all three categories are empty.
pub fn ChangeSet::is_empty(self : ChangeSet) -> Bool {
  self.added.length() == 0 &&
  self.removed.length() == 0 &&
  self.modified.length() == 0
}

///|
/// Number of added paths.
pub fn ChangeSet::added_count(self : ChangeSet) -> Int32 {
  self.added.length()
}

///|
/// Number of removed paths.
pub fn ChangeSet::removed_count(self : ChangeSet) -> Int32 {
  self.removed.length()
}

///|
/// Number of modified paths.
pub fn ChangeSet::modified_count(self : ChangeSet) -> Int32 {
  self.modified.length()
}

///|
/// The union of added, removed and modified paths as one array sorted by
/// `RepoPath::compare`.
pub fn ChangeSet::changed_paths(self : ChangeSet) -> Array[@model.RepoPath] {
  let out : Array[@model.RepoPath] = []
  for path in self.added {
    out.push(path)
  }
  for path in self.removed {
    out.push(path)
  }
  for path in self.modified {
    out.push(path)
  }
  out.sort_by(fn(a, b) { a.compare(b) })
  out
}

///|
/// Compare two snapshots into a `ChangeSet`.
///
/// Only `path` and `content_hash` participate: metadata such as size, language,
/// kind or eligibility does not count as a modification. All snapshot entries
/// are compared, including ineligible ones; relevance filtering belongs to the
/// caller's page mapping.
///
/// This function is pure and deterministic: no file system, git, network,
/// environment, clock or random source is consulted.
pub fn compare_snapshots(
  previous : @model.Snapshot,
  current : @model.Snapshot,
) -> ChangeSet {
  let before = previous.entries()
  let after = current.entries()
  let added : Array[@model.RepoPath] = []
  let removed : Array[@model.RepoPath] = []
  let modified : Array[@model.RepoPath] = []
  let mut i = 0
  let mut j = 0
  while i < before.length() || j < after.length() {
    if i >= before.length() {
      added.push(after[j].path())
      j = j + 1
    } else if j >= after.length() {
      removed.push(before[i].path())
      i = i + 1
    } else {
      let order = before[i].path().compare(after[j].path())
      if order < 0 {
        removed.push(before[i].path())
        i = i + 1
      } else if order > 0 {
        added.push(after[j].path())
        j = j + 1
      } else {
        if before[i].content_hash() != after[j].content_hash() {
          modified.push(before[i].path())
        }
        i = i + 1
        j = j + 1
      }
    }
  }
  added.sort_by(fn(a, b) { a.compare(b) })
  removed.sort_by(fn(a, b) { a.compare(b) })
  modified.sort_by(fn(a, b) { a.compare(b) })
  ChangeSet::{ added, removed, modified, }
}
