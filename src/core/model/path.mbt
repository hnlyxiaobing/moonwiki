///|
#derive(Eq, Debug)
pub struct RepoPath {
  path : String
}

///|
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
pub fn RepoPath::to_string(self : RepoPath) -> String {
  self.path
}

///|
pub fn RepoPath::compare(self : RepoPath, other : RepoPath) -> Int32 {
  compare_code_units(self.path, other.path)
}

///|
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

///|
fn is_drive_letter_prefix(input : String) -> Bool {
  if input.length() < 2 {
    return false
  }
  let c0 = input.at(0)
  let c1 = input.at(1)
  c1 == 58 && ((c0 >= 65 && c0 <= 90) || (c0 >= 97 && c0 <= 122))
}
