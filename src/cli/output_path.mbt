///|
pub(all) struct OutputTarget {
  workspace_root : String
  out : String
}

///|
fn op_is_letter(code : Int32) -> Bool {
  (code >= 65 && code <= 90) || (code >= 97 && code <= 122)
}

///|
fn op_has_drive_prefix(s : String) -> Bool {
  s.length() >= 2 && s.at(1).to_int() == 58 && op_is_letter(s.at(0).to_int())
}

///|
fn op_is_reserved(segment : String) -> Bool {
  let stem = match segment.split_once(".") {
    Some(pair) => pair.0.to_owned()
    None => segment
  }
  let upper = stem.to_upper()
  if upper == "CON" || upper == "PRN" || upper == "AUX" || upper == "NUL" {
    return true
  }
  if upper.length() == 4 {
    let head = upper[:3].to_owned()
    if head == "COM" || head == "LPT" {
      let d = upper.at(3).to_int()
      return d >= 49 && d <= 57
    }
  }
  false
}

///|
fn op_validate_segment(seg : String) -> Result[Unit, String] {
  if seg.length() == 0 {
    return Err("--out must not contain an empty path segment")
  }
  if seg == "." || seg == ".." {
    return Err("--out must not contain a '.' or '..' segment")
  }
  for c in seg {
    let code = c.to_int()
    if code < 0x20 {
      return Err("--out contains a control character")
    }
    if c == ':' ||
      c == '<' ||
      c == '>' ||
      c == '"' ||
      c == '|' ||
      c == '?' ||
      c == '*' {
      return Err("--out segment contains an illegal character: " + seg)
    }
  }
  if seg.at(seg.length() - 1) == '.' || seg.at(seg.length() - 1) == ' ' {
    return Err("--out segment must not end with a dot or space: " + seg)
  }
  if op_is_reserved(seg) {
    return Err("--out segment is a reserved Windows name: " + seg)
  }
  Ok(())
}

///|
fn op_normalize_relative(s : String) -> Result[String, String] {
  let segments : Array[String] = []
  for raw in s.split("/") {
    let seg = raw.to_owned()
    if seg.length() == 0 || seg == "." {
      continue
    }
    match op_validate_segment(seg) {
      Ok(_) => segments.push(seg)
      Err(e) => return Err(e)
    }
  }
  if segments.length() == 0 {
    return Err("--out must name a directory")
  }
  let mut out = ""
  let mut first = true
  for seg in segments {
    if !first {
      out = out + "/"
    }
    first = false
    out = out + seg
  }
  Ok(out)
}

///|
fn op_split_absolute(s : String) -> Result[(String, String), String] {
  let mut last = -1
  let mut i = 0
  while i < s.length() {
    if s.at(i) == '/' {
      last = i
    }
    i = i + 1
  }
  if last < 0 {
    return Err(
      "--out drive-relative paths are not supported; use an absolute path or a plain directory name",
    )
  }
  let parent = if last == 0 { "/" } else { s[0:last].to_owned() }
  let child = s[last + 1:s.length()].to_owned()
  if child.length() == 0 {
    return Err("--out must name a directory")
  }
  match op_validate_segment(child) {
    Ok(_) => Ok((parent, child))
    Err(e) => Err(e)
  }
}

///|
fn op_forbidden_managed_segment(seg : String) -> String? {
  let upper = seg.to_upper()
  if upper == ".GIT" {
    return Some(
      "--out must not point inside a .git repository internal directory (forbidden segment '" +
      seg +
      "')",
    )
  }
  if upper == ".MOONWIKI" {
    return Some(
      "--out must not point inside the .moonwiki workspace state directory (forbidden segment '" +
      seg +
      "')",
    )
  }
  None
}

///|
pub fn resolve_output_target(raw : String) -> Result[OutputTarget, String] {
  if raw.length() == 0 {
    return Err("--out must not be empty")
  }
  if raw.contains_code_unit(0) {
    return Err("--out must not contain a NUL byte")
  }
  let unified = raw.replace_all(old="\\", new="/")
  for raw_seg in unified.split("/") {
    let seg = raw_seg.to_owned()
    if seg.length() == 0 || op_has_drive_prefix(seg) {
      continue
    }
    match op_forbidden_managed_segment(seg) {
      Some(message) => return Err(message)
      None => ()
    }
  }
  if unified.has_prefix("//") {
    return Err(
      "--out must not be a UNC path; use a local drive path or a directory name",
    )
  }
  let absolute = unified.has_prefix("/") || op_has_drive_prefix(unified)
  if !absolute {
    let out = match op_normalize_relative(unified) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    return Ok(OutputTarget::{ workspace_root: ".", out, })
  }
  let (parent, child) = match op_split_absolute(unified) {
    Ok(pair) => pair
    Err(e) => return Err(e)
  }
  Ok(OutputTarget::{ workspace_root: parent, out: child, })
}

///|
pub fn resolve_output_target_for_source_links(
  raw : String,
  source_links : String?,
) -> Result[OutputTarget, String] {
  let target = match resolve_output_target(raw) {
    Ok(t) => t
    Err(e) => return Err(e)
  }
  let wants_relative = match source_links {
    None => true
    Some(spec) => spec.length() == 0 || spec == "relative"
  }
  if wants_relative && target.workspace_root != "." {
    return Err(
      "--out '" +
      raw +
      "' is an absolute or external output directory; it cannot be combined with relative source links because the relative path prefix would resolve against the wrong root. Use a relative --out inside the repository (for example --out wiki), or pass --source-links none or --source-links remote",
    )
  }
  Ok(target)
}

///|
pub fn op_fs_path(root : String, relative : String) -> String {
  if root == "." || root.length() == 0 {
    relative
  } else if root.has_suffix("/") {
    root + relative
  } else {
    root + "/" + relative
  }
}
