///|
/// A repository-relative package root.
///
/// The empty string denotes the repository root. Every other value is a
/// validated `RepoPath`, so absolute paths, backslashes and `.` / `..`
/// segments can never become package identities. Ordering is code-unit
/// lexicographic (the same order as `RepoPath::compare`), with the repository
/// root sorting first.
#derive(Eq, Debug)
pub struct PackagePath {
  path : String
}

///|
/// Parse a package root. The empty string is accepted as the repository root;
/// any other input must be a valid `RepoPath`.
pub fn PackagePath::parse(input : String) -> Result[PackagePath, GraphError] {
  if input.length() == 0 {
    return Ok(PackagePath::{ path: "", })
  }
  match @model.RepoPath::parse(input) {
    Ok(_) => Ok(PackagePath::{ path: input, })
    Err(_) => Err(InvalidPackagePath(input))
  }
}

///|
/// The path string, with original casing preserved. `""` means the root.
pub fn PackagePath::to_string(self : PackagePath) -> String {
  self.path
}

///|
/// Whether this path denotes the repository root.
pub fn PackagePath::is_root(self : PackagePath) -> Bool {
  self.path.length() == 0
}

///|
/// Stable code-unit lexicographic ordering; the repository root sorts first.
///
/// A proper prefix sorts before a longer path and the first differing code
/// unit decides otherwise, matching `RepoPath::compare`.
pub fn PackagePath::compare(self : PackagePath, other : PackagePath) -> Int32 {
  compare_path_strings(self.path, other.path)
}

///|
/// Code-unit lexicographic compare for two path strings.
fn compare_path_strings(a : String, b : String) -> Int32 {
  let na = a.length()
  let nb = b.length()
  let n = if na < nb { na } else { nb }
  let mut i = 0
  while i < n {
    let ca = a.at(i)
    let cb = b.at(i)
    if ca < cb {
      return -1
    }
    if ca > cb {
      return 1
    }
    i = i + 1
  }
  if na < nb {
    -1
  } else if na > nb {
    1
  } else {
    0
  }
}

///|
/// Split a repository-relative path into segments. `""` yields an empty array.
fn split_path(path : String) -> Array[String] {
  let segs : Array[String] = []
  if path.length() == 0 {
    return segs
  }
  for seg in path.split("/") {
    segs.push(seg.to_owned())
  }
  segs
}

///|
/// Join path segments with `/`. An empty array yields the repository root `""`.
fn join_path(segments : Array[String]) -> String {
  let mut out = ""
  let mut i = 0
  while i < segments.length() {
    if i > 0 {
      out = out + "/"
    }
    out = out + segments[i]
    i = i + 1
  }
  out
}

///|
/// Whether a directory segment belongs to a directory that must be skipped
/// during package recognition (`node_modules`, `vendor`, `dist` and build
/// output directories).
fn is_skipped_segment(segment : String) -> Bool {
  segment == "node_modules" ||
  segment == "vendor" ||
  segment == "dist" ||
  segment == "build" ||
  segment == "target" ||
  segment == "out" ||
  segment == "_build" ||
  segment == "testdata" ||
  segment == "fixtures" ||
  segment == "test" ||
  segment == "tests" ||
  segment == "__tests__" ||
  segment == "examples" ||
  segment == "samples" ||
  segment == "benchmarks" ||
  segment == "docs/tasks" ||
  segment == ".github" ||
  segment == ".dsh" ||
  segment == ".trae" ||
  segment == ".qoder"
}

///|
/// Whether any of the first `dir_count` segments is a skipped directory.
fn has_skipped_directory(segments : Array[String], dir_count : Int32) -> Bool {
  let mut i = 0
  while i < dir_count && i < segments.length() {
    if is_skipped_segment(segments[i]) {
      return true
    }
    // Multi-segment archive/spec directory `docs/tasks`: both segments must be
    // directory segments (not the file name itself).
    if i + 1 < dir_count &&
      i + 1 < segments.length() &&
      segments[i] == "docs" &&
      segments[i + 1] == "tasks" {
      return true
    }
    i = i + 1
  }
  false
}

///|
/// Whether a repository-relative file path lives inside a directory that the
/// graph excludes from package recognition and page evidence (test, fixture,
/// example, benchmark, build-output, VCS/agent and archived-task directories).
/// The final segment is the file name itself and is never treated as a
/// directory segment.
///
/// L1-7 update: `test` directories are no longer excluded from evidence (tests
/// may document behavior); fixtures, generated output, archives, build/VCS
/// directories remain skipped.
pub fn is_skipped_evidence_path(path : String) -> Bool {
  if path.length() == 0 {
    return false
  }
  match classify_path_role(path) {
    Fixture | Generated | Archive => true
    _ => {
      let segments = split_path(path)
      if segments.length() == 0 {
        return false
      }
      // Preserve the legacy exclusions for example/sample/benchmark dirs,
      // archived task/spec directories and agent/VCS metadata directories.
      let mut i = 0
      while i < segments.length() - 1 {
        let seg = _lower(segments[i])
        if seg == "examples" ||
          seg == "samples" ||
          seg == "benchmarks" ||
          seg == ".dsh" ||
          seg == ".trae" ||
          seg == ".github" ||
          seg == ".qoder" ||
          (seg == "tasks" && i > 0 && _lower(segments[i - 1]) == "docs") {
          return true
        }
        i = i + 1
      }
      false
    }
  }
}

///|
/// Resolve a manifest-relative reference against a package root.
///
/// Backslashes are normalized to `/`, `.` segments are dropped and `..`
/// segments pop the stack. References that escape the repository root,
/// absolute paths, drive letters and URLs yield `None`.
fn resolve_relative(base : Array[String], reference : String) -> String? {
  let trimmed = reference.trim().to_owned()
  let text = trimmed.replace_all(old="\\", new="/")
  if text.length() == 0 {
    return None
  }
  if text.has_prefix("/") {
    return None
  }
  if text.length() >= 2 && text.at(1).to_int() == ':'.to_int() {
    return None
  }
  if text.contains("://") {
    return None
  }
  let stack : Array[String] = []
  for seg in base {
    stack.push(seg)
  }
  for seg in split_path(text) {
    if seg.length() == 0 || seg == "." {
      continue
    } else if seg == ".." {
      if stack.length() == 0 {
        return None
      }
      stack.pop() |> ignore
    } else {
      stack.push(seg)
    }
  }
  Some(join_path(stack))
}

///|
/// Whether `path` is `root` or lies below it.
fn is_under_root(path : String, root : String) -> Bool {
  if root.length() == 0 {
    true
  } else {
    path == root || path.has_prefix(root + "/")
  }
}

///|
/// Linear membership test for a string array.
fn contains_string(items : Array[String], value : String) -> Bool {
  for item in items {
    if item == value {
      return true
    }
  }
  false
}

///|
/// Build a package path from a string that was derived from snapshot paths and
/// is therefore already validated (either `""` or a `RepoPath`).
fn package_path_unchecked(path : String) -> PackagePath {
  PackagePath::{ path, }
}

///|
/// Sort strings and remove duplicates in place.
fn sort_dedup(items : Array[String]) -> Array[String] {
  items.sort_by(fn(a, b) { compare_path_strings(a, b).to_int() })
  let out : Array[String] = []
  for item in items {
    if !contains_string(out, item) {
      out.push(item)
    }
  }
  out
}
