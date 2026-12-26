///|
#derive(Eq, Debug)
pub struct ChangeSet {
  added : Array[@model.RepoPath]
  removed : Array[@model.RepoPath]
  modified : Array[@model.RepoPath]
}

///|
pub fn ChangeSet::added(self : ChangeSet) -> ArrayView[@model.RepoPath] {
  self.added.clamped_view()
}

///|
pub fn ChangeSet::removed(self : ChangeSet) -> ArrayView[@model.RepoPath] {
  self.removed.clamped_view()
}

///|
pub fn ChangeSet::modified(self : ChangeSet) -> ArrayView[@model.RepoPath] {
  self.modified.clamped_view()
}

///|
pub fn ChangeSet::is_empty(self : ChangeSet) -> Bool {
  self.added.length() == 0 &&
  self.removed.length() == 0 &&
  self.modified.length() == 0
}

///|
pub fn ChangeSet::added_count(self : ChangeSet) -> Int32 {
  self.added.length()
}

///|
pub fn ChangeSet::removed_count(self : ChangeSet) -> Int32 {
  self.removed.length()
}

///|
pub fn ChangeSet::modified_count(self : ChangeSet) -> Int32 {
  self.modified.length()
}

///|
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
