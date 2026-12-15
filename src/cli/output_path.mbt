// `--out` resolution (product-spec §6.2, architecture §9.1).
//
// The publish transaction deliberately treats artifact targets as *relative*
// to a workspace root: `@local.normalize` rejects absolute paths, drive
// letters, `..` and UNC so a repository (or a model) can never escape the
// workspace. `--out` is different: it is a user-supplied local output
// directory, and on Windows the natural spelling is an absolute path such as
// `C:\Users\me\Downloads\wiki`.
//
// Rather than weakening the portable path rules (which also guard the journal
// and recovery), an absolute `--out` is split into:
//   * `workspace_root` -- the absolute parent directory, which becomes the
//     publish-transaction root (clean_root accepts an absolute root), and
//   * `out` -- the final path segment, still a strictly relative artifact
//     prefix that goes through `@local.normalize` unchanged.
// A relative `--out` keeps the historical workspace root ".".
//
// Credentials and untrusted repository config never influence this split: the
// value comes from an explicit CLI flag (or the whitelisted `project.output`
// repo-config key, which can only narrow a relative output name).

///|
pub(all) struct OutputTarget {
  /// Root the publish transaction and `.moonwiki/state.json` resolve against.
  workspace_root : String
  /// Relative artifact directory prefix (validated by `@local.normalize`).
  out : String
}

///|
fn op_is_letter(code : Int32) -> Bool {
  (code >= 65 && code <= 90) || (code >= 97 && code <= 122)
}

///|
/// A leading `<ascii-letter>:` is a Windows drive reference.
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
/// Validate one portable path segment (mirrors `@local.normalize`'s segment
/// rules without importing platform from cli).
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
/// Canonicalise a *relative* output path: drop empty / `.` segments and
/// validate the rest. Absolute roots are handled by [`resolve_output_target`].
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
/// Split an absolute path into (parent directory, final segment).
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
/// Resolve `--out` into a publish workspace root plus a relative output name.
/// Both `/` and `\` are accepted as separators; UNC and drive-relative paths
/// are refused with an actionable message.
pub fn resolve_output_target(raw : String) -> Result[OutputTarget, String] {
  if raw.length() == 0 {
    return Err("--out must not be empty")
  }
  if raw.contains_code_unit(0) {
    return Err("--out must not contain a NUL byte")
  }
  let unified = raw.replace_all(old="\\", new="/")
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
/// Resolve `--out` and reject combinations that would render relative source
/// citations against the wrong repository root.
///
/// Relative source links (`--source-links relative`, the default) are
/// repository-relative paths such as `../../src/a.mbt`; they only denote the
/// analysed repository when the output directory lives inside it, i.e. when
/// the resolved workspace root is the current directory (`"."`). An absolute or
/// otherwise external `--out` has a different parent root, so silently emitting
/// those links would point at unrelated files; refuse it with exit 2 and name
/// the two valid alternatives (relative `--out` or `--source-links none|remote`).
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
/// Join a workspace root with a relative fs path for the entry-layer reads
/// (published page index). The artifact targets stay root-relative.
pub fn op_fs_path(root : String, relative : String) -> String {
  if root == "." || root.length() == 0 {
    relative
  } else if root.has_suffix("/") {
    root + relative
  } else {
    root + "/" + relative
  }
}
