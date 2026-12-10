///|
/// Errors returned by [`normalize`] and [`is_safe_relative`].
///
/// Every rejection carries the offending segment (or a stable fixed message)
/// so callers can build actionable diagnostics. All variants are comparable
/// (`Eq`) and render through [`PathError::message`]; this package never panics
/// on malformed input.
#derive(Eq, Debug)
pub enum PathError {
  /// The input string is empty (or normalizes to an empty path).
  Empty
  /// The input contains a NUL code unit.
  NulByte
  /// The input is a UNC path (`//server/share` or `\\server\share`).
  UncPath
  /// The input is an absolute POSIX path (leading `/`).
  AbsolutePath
  /// The input starts with a Windows drive reference (`C:`, `c:/x`).
  DriveLetter
  /// A `..` segment would escape the base directory.
  DotDotSegment
  /// A segment is a Windows reserved device name (`CON`, `NUL`, `COM1`, ...).
  ReservedName(String)
  /// A segment ends with a dot or a space, which Windows silently strips.
  TrailingDotOrSpace(String)
  /// A segment contains a character that is illegal in portable file names.
  IllegalChar(String)
}

///|
/// Render a stable, human-readable diagnostic for the error.
pub fn PathError::message(self : PathError) -> String {
  match self {
    Empty => "path must not be empty"
    NulByte => "path must not contain a NUL byte"
    UncPath => "path must not be a UNC path"
    AbsolutePath => "path must be relative, not absolute"
    DriveLetter => "path must not contain a Windows drive letter"
    DotDotSegment => "path must not contain a '..' segment"
    ReservedName(seg) => "path segment is a reserved Windows name: " + seg
    TrailingDotOrSpace(seg) =>
      "path segment must not end with a dot or space: " + seg
    IllegalChar(seg) => "path segment contains an illegal character: " + seg
  }
}

///|
/// Normalize a repository/output-relative path and reject unsafe input.
///
/// Normalization is deliberately strict because the result is used to build
/// local filesystem targets on every platform:
///
/// - both `/` and `\` are treated as separators and emitted as `/`;
/// - empty segments and `.` segments are dropped (`a//b` and `./a` become
///   canonical), so equal paths compare equal as plain strings;
/// - a trailing separator is dropped;
/// - rejected: empty result, NUL, UNC (`//host/share`), absolute (`/x`),
///   drive-letter prefixes, `..` segments, Windows reserved device names,
///   segments ending in `.` or ` `, and non-portable characters
///   (`:`, `<`, `>`, `"`, `|`, `?`, `*`, control characters).
///
/// The returned string is canonical: it contains no backslash, no empty
/// segment, no `.` segment and no trailing slash, so two safe inputs compare
/// equal exactly when they denote the same path.
pub fn normalize(input : String) -> Result[String, PathError] {
  if input.length() == 0 {
    return Err(Empty)
  }
  if input.contains_code_unit(0) {
    return Err(NulByte)
  }
  let unified = input.replace_all(old="\\", new="/")
  if unified.has_prefix("//") {
    return Err(UncPath)
  }
  if unified.has_prefix("/") {
    return Err(AbsolutePath)
  }
  if has_drive_letter_prefix(unified) {
    return Err(DriveLetter)
  }
  let segments : Array[String] = []
  for raw in unified.split("/") {
    let segment : String = raw.to_owned()
    if segment.length() == 0 || segment == "." {
      continue
    }
    if segment == ".." {
      return Err(DotDotSegment)
    }
    match validate_segment(segment) {
      Ok(_) => segments.push(segment)
      Err(err) => return Err(err)
    }
  }
  if segments.length() == 0 {
    return Err(Empty)
  }
  let mut out = ""
  let mut first = true
  for segment in segments {
    if !first {
      out = out + "/"
    }
    first = false
    out = out + segment
  }
  Ok(out)
}

///|
/// Return whether `input` is a safe relative path, i.e. [`normalize`] accepts
/// it. Unsafe input yields `false`; the error detail is available by calling
/// `normalize` directly.
pub fn is_safe_relative(input : String) -> Bool {
  match normalize(input) {
    Ok(_) => true
    Err(_) => false
  }
}

///|
/// Report whether one path segment names a Windows reserved device.
///
/// Matching is case-insensitive and uses the part before the first `.`, so
/// `CON`, `con.txt` and `NUL.bak` are all reserved. `COM0`, `COM10` and
/// `LPT10` are not reserved (Windows only reserves `COM1`-`COM9` and
/// `LPT1`-`LPT9`).
pub fn is_reserved_name(segment : String) -> Bool {
  let stem : String = match segment.split_once(".") {
    Some(pair) => pair.0.to_owned()
    None => segment
  }
  let upper = stem.to_upper()
  if upper == "CON" || upper == "PRN" || upper == "AUX" || upper == "NUL" {
    return true
  }
  if upper.length() == 4 {
    let head : String = upper[:3].to_owned()
    if head == "COM" || head == "LPT" {
      let digit = upper.at(3).to_int()
      return digit >= 49 && digit <= 57
    }
  }
  false
}

///|
/// A leading `<ascii-letter>:` (`C:`, `c:/x`) is a Windows drive reference.
fn has_drive_letter_prefix(input : String) -> Bool {
  if input.length() < 2 {
    return false
  }
  // 65='A' 90='Z' 97='a' 122='z' 58=':'
  let c0 = input.at(0)
  let c1 = input.at(1)
  c1 == 58 && ((c0 >= 65 && c0 <= 90) || (c0 >= 97 && c0 <= 122))
}

///|
/// Validate one non-empty, non-`.` path segment.
fn validate_segment(segment : String) -> Result[Unit, PathError] {
  let mut last : Char = ' '
  for c in segment {
    let code = c.to_int()
    if code < 0x20 {
      return Err(IllegalChar(segment))
    }
    if c == ':' ||
      c == '<' ||
      c == '>' ||
      c == '"' ||
      c == '|' ||
      c == '?' ||
      c == '*' {
      return Err(IllegalChar(segment))
    }
    last = c
  }
  if last == '.' || last == ' ' {
    return Err(TrailingDotOrSpace(segment))
  }
  if is_reserved_name(segment) {
    return Err(ReservedName(segment))
  }
  Ok(())
}
