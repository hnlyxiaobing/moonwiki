///|
pub fn check_path_safety(path : String) -> Result[Unit, InventoryError] {
  for segment_view in path.split("/") {
    let segment : String = segment_view.to_owned()
    if is_windows_reserved_name(segment) {
      return Err(ReservedName(path))
    }
    let n = segment.length()
    if n > 0 {
      let last = segment.at(n - 1)
      if last == 32 || last == 46 {
        return Err(TrailingDotOrSpace(path))
      }
    }
  }
  Ok(())
}

///|
pub fn is_windows_reserved_name(segment : String) -> Bool {
  let base = match segment.find(".") {
    Some(i) => segment[0:i].to_owned()
    None => segment
  }
  let upper = base.to_upper()
  match upper {
    "CON" | "PRN" | "AUX" | "NUL" => true
    "CONIN$" | "CONOUT$" => true
    "COM1"
    | "COM2"
    | "COM3"
    | "COM4"
    | "COM5"
    | "COM6"
    | "COM7"
    | "COM8"
    | "COM9" => true
    "COM\u{00B9}" | "COM\u{00B2}" | "COM\u{00B3}" => true
    "LPT1"
    | "LPT2"
    | "LPT3"
    | "LPT4"
    | "LPT5"
    | "LPT6"
    | "LPT7"
    | "LPT8"
    | "LPT9" => true
    "LPT\u{00B9}" | "LPT\u{00B2}" | "LPT\u{00B3}" => true
    _ => false
  }
}

///|
pub fn check_case_insensitive_collisions(
  paths : Array[String],
) -> Result[Unit, InventoryError] {
  let pairs : Array[(String, String)] = []
  for p in paths {
    pairs.push((p.to_lower(), p))
  }
  let sorted = pairs.copy()
  sorted.sort_by(fn(a, b) {
    let by_lower = compare_code_units(a.0, b.0)
    if by_lower != 0 {
      by_lower
    } else {
      compare_code_units(a.1, b.1)
    }
  })
  let n = sorted.length()
  let mut i = 1
  while i < n {
    if sorted[i].0 == sorted[i - 1].0 && sorted[i].1 != sorted[i - 1].1 {
      return Err(CaseInsensitiveCollision(sorted[i - 1].1, sorted[i].1))
    }
    i = i + 1
  }
  Ok(())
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
pub fn check_structural_path_safety(
  path : String,
) -> Result[Unit, InventoryError] {
  if path.length() == 0 {
    return Err(InvalidPath(path, "path must not be empty"))
  }
  let n = path.length()
  let mut i = 0
  while i < n {
    let code = path.at(i).to_int()
    if code == 0 {
      return Err(InvalidPath(path, "path must not contain a NUL byte"))
    }
    if code < 32 || code == 127 {
      return Err(InvalidPath(path, "path must not contain a control character"))
    }
    if code == 60 ||
      code == 62 ||
      code == 34 ||
      code == 124 ||
      code == 63 ||
      code == 42 {
      return Err(InvalidPath(path, "path contains a non-portable character"))
    }
    i = i + 1
  }
  if path.has_prefix("/") {
    return Err(InvalidPath(path, "path must be relative, not absolute"))
  }
  if n >= 2 && path.at(1).to_int() == 58 {
    let c0 = path.at(0).to_int()
    if (c0 >= 65 && c0 <= 90) || (c0 >= 97 && c0 <= 122) {
      return Err(
        InvalidPath(path, "path must not carry a Windows drive letter"),
      )
    }
  }
  if path.contains_char('\\') {
    return Err(InvalidPath(path, "path must use forward slashes only"))
  }
  for seg in path.split("/") {
    if seg.length() == 0 {
      return Err(InvalidPath(path, "path must not contain an empty segment"))
    }
    if seg.equal_to_string(".") {
      return Err(InvalidPath(path, "path must not contain a '.' segment"))
    }
    if seg.equal_to_string("..") {
      return Err(InvalidPath(path, "path must not contain a '..' segment"))
    }
  }
  Ok(())
}

///|
pub fn check_write_path_plan(
  paths : Array[String],
) -> Result[Unit, InventoryError] {
  for path in paths {
    match check_structural_path_safety(path) {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
    match check_path_safety(path) {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
  }
  check_case_insensitive_collisions(paths)
}
