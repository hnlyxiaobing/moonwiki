///|
/// A Git-style repository-relative path.
///
/// Comparison is **case-sensitive** and original casing is preserved, so
/// `Foo/bar` and `foo/bar` are distinct paths. Only the first-pass structural
/// validation lives here: Windows reserved names, target-filesystem collisions
/// and Unicode normalization conflicts are intentionally left to the
/// inventory / write-out layer (second pass), per architecture §5.1 / §9.3.
///
/// Rejected on construction: empty input, absolute paths, Windows drive
/// letters and UNC paths, backslashes, NUL bytes, and `.` / `..` / empty
/// segments. Illegal input yields `Err`, never a panic.
#derive(Eq, Debug)
pub struct RepoPath {
  path : String
}

///|
/// Parse and validate a repository-relative path.
pub fn RepoPath::parse(input : String) -> Result[RepoPath, ModelError] {
  if input.length() == 0 {
    return Err(EmptyPath)
  }
  if input.contains_code_unit(0) {
    return Err(NulChar)
  }
  if input.contains_char('\\') {
    return Err(Backslash)
  }
  let segs = input.split("/").collect()
  let first_empty = segs.length() > 0 && segs[0].is_empty()
  let second_empty = segs.length() > 1 && segs[1].is_empty()
  if first_empty && second_empty {
    return Err(UNCPath)
  }
  if first_empty {
    return Err(AbsolutePath)
  }
  if is_drive_letter_prefix(input) {
    return Err(DriveLetter)
  }
  for seg in segs {
    if seg.is_empty() {
      return Err(EmptySegment)
    }
    if seg.equal_to_string(".") {
      return Err(DotSegment)
    }
    if seg.equal_to_string("..") {
      return Err(DotDotSegment)
    }
  }
  Ok(RepoPath::{ path: input, })
}

///|
/// Return the validated path string with original casing preserved.
pub fn RepoPath::to_string(self : RepoPath) -> String {
  self.path
}

///|
/// Case-sensitive three-way comparison (`-1` / `0` / `1`-style ordering),
/// used to keep snapshot entries in a stable order.
///
/// Ordering is **code-unit lexicographic**: a path that is a proper prefix of
/// another sorts first, and otherwise the first differing code unit decides
/// (so uppercase letters sort before lowercase, matching ASCII). This is the
/// conventional repository-path ordering. It is intentionally *not* delegated
/// to `String::compare`, which orders by length first on this toolchain.
pub fn RepoPath::compare(self : RepoPath, other : RepoPath) -> Int32 {
  compare_code_units(self.path, other.path)
}

///|
/// Code-unit lexicographic compare for two strings: compare up to the shared
/// prefix, then break ties by length (the shorter prefix sorts first).
fn compare_code_units(a : String, b : String) -> Int32 {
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

// A leading `<letter>:` (e.g. `C:`, `c:/foo`) is a Windows drive reference.

///|
fn is_drive_letter_prefix(input : String) -> Bool {
  if input.length() < 2 {
    return false
  }
  // 65='A' 90='Z' 97='a' 122='z' 58=':'  (ASCII code units)
  let c0 = input.at(0)
  let c1 = input.at(1)
  c1 == 58 && ((c0 >= 65 && c0 <= 90) || (c0 >= 97 && c0 <= 122))
}
