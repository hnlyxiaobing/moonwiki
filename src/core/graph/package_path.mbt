///|
#derive(Eq, Debug)
pub struct PackagePath {
  path : String
}

///|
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
pub fn PackagePath::to_string(self : PackagePath) -> String {
  self.path
}

///|
pub fn PackagePath::is_root(self : PackagePath) -> Bool {
  self.path.length() == 0
}

///|
pub fn PackagePath::compare(self : PackagePath, other : PackagePath) -> Int32 {
  compare_path_strings(self.path, other.path)
}

///|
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
fn has_skipped_directory(segments : Array[String], dir_count : Int32) -> Bool {
  let mut i = 0
  while i < dir_count && i < segments.length() {
    if is_skipped_segment(segments[i]) {
      return true
    }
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
fn is_under_root(path : String, root : String) -> Bool {
  if root.length() == 0 {
    true
  } else {
    path == root || path.has_prefix(root + "/")
  }
}

///|
fn contains_string(items : Array[String], value : String) -> Bool {
  for item in items {
    if item == value {
      return true
    }
  }
  false
}

///|
fn package_path_unchecked(path : String) -> PackagePath {
  PackagePath::{ path, }
}

///|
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
