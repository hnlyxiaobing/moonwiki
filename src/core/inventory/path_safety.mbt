///|
/// Write-out path safety rules for inventory paths (architecture §5.1 / §9.3).
///
/// `RepoPath::parse` already rejects structural hazards (absolute paths, drive
/// letters, backslashes, NUL bytes, `.` / `..` / empty segments). This second
/// pass rejects the target-filesystem hazards that would make a write-out
/// collide or silently change name:
/// - Windows reserved device names (CON, PRN, AUX, NUL, COM1-9, LPT1-9),
///   including forms carrying an extension such as `con.txt`;
/// - segments ending in a space or a dot (Windows strips them);
/// - case-insensitive collisions between two distinct paths.
///
/// Unicode normalization (NFC/NFD) collisions are **not** detected: the
/// standard library surface available to this package exposes no Unicode
/// normalization, so that class of conflict is recorded as `unverified` and
/// left to the platform write-out layer (architecture §9.3).
///
/// All checks are pure and deterministic and never touch the filesystem.
/// `path` is expected to be a structurally valid `RepoPath` string.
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
/// Whether a single path segment is a Windows reserved device name.
///
/// The comparison is case-insensitive and uses the part before the first dot,
/// so `CON`, `con`, `Con.txt` and `NUL.tar.gz` are reserved while `console` is
/// not. Only the classic short names COM1-9 / LPT1-9 are covered.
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
/// Reject two distinct paths that differ only by case (ASCII or Unicode
/// lowercase), because they would collide on a case-insensitive filesystem.
///
/// Exact duplicate paths are not collisions: deduplication is handled by
/// `build_manifest`. The function is order-independent; the first colliding
/// pair is reported after a deterministic sort by normalized path, then by
/// original path.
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
/// Code-unit lexicographic compare used only for deterministic ordering of the
/// collision scan; it mirrors the ordering contract of `RepoPath::compare`.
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

// ---------------------------------------------------------------------------
// Plan-level output-path gate (architecture §9.3: 计划与写出双重拒绝)
// ---------------------------------------------------------------------------

///|
/// Defense-in-depth structural check for a raw candidate output path.
///
/// `RepoPath::parse` is the primary structural gate for repository paths, but
/// output paths are callers' strings and must not rely on that upstream step.
/// This function rejects, with a deterministic diagnostic:
/// - empty paths, NUL bytes and control characters;
/// - absolute POSIX paths and Windows drive-letter prefixes (UNC paths fail the
///   backslash / leading-slash checks too);
/// - backslashes (only `/` is a portable separator here);
/// - empty segments and `.` / `..` traversal segments.
///
/// It is pure: no filesystem, clock or locale is consulted.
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
    // Portable-write parity with platform:local's normalizer: characters that
    // are illegal on at least one supported filesystem are rejected at plan
    // time as well (the write-out layer re-checks them).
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
/// The single plan-level gate for a list of planned output paths: structural
/// safety, target-filesystem hazards and case-insensitive collisions, all
/// rejected before any file is written.
///
/// This is the pure "计划" half of architecture §9.3's double rejection; the
/// write-out half is `platform:local`'s portable path normalizer enforced by
/// the publish transaction.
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
