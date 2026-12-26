///|
#derive(Eq, Debug)
pub enum PathError {
  Empty
  NulByte
  UncPath
  AbsolutePath
  DriveLetter
  DotDotSegment
  ReservedName(String)
  TrailingDotOrSpace(String)
  IllegalChar(String)
}

///|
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
pub fn is_safe_relative(input : String) -> Bool {
  match normalize(input) {
    Ok(_) => true
    Err(_) => false
  }
}

///|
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
fn has_drive_letter_prefix(input : String) -> Bool {
  if input.length() < 2 {
    return false
  }
  let c0 = input.at(0)
  let c1 = input.at(1)
  c1 == 58 && ((c0 >= 65 && c0 <= 90) || (c0 >= 97 && c0 <= 122))
}

///|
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
