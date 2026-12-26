// Workspace manifest parsing and validation (ADR-067).
//
// `.moonwiki-workspace.toml` is untrusted configuration on the same trust level
// as a repository `.moonwiki.toml`. Only the safe member-descriptor keys
// `id`, `path`, `out`, `index` inside `[[member]]` are accepted. Trust-domain
// keys (provider/model/base_url/token/credential/proxy/pricing/url/...) are
// silently ignored AND reported by key name only (values are never echoed);
// other unknown keys are ignored with a warning. Malformed TOML, missing
// required keys, duplicate ids/paths, remote URLs, absolute paths and `..`
// escapes are hard errors surfaced as exit 2 by the cli layer.

///|
/// Default workspace manifest file name at the workspace root.
pub const WORKSPACE_MANIFEST_FILE : String = ".moonwiki-workspace.toml"

///|
/// One validated workspace member. `path`, `out` and `index` are normalized
/// workspace-relative POSIX paths without leading `./` or trailing `/`.
#derive(Eq, Debug)
pub(all) struct WorkspaceMember {
  id : String
  path : String
  out : String
  index : String
}

///|
/// Parsed workspace manifest. `members` is sorted by `id` ascending so every
/// downstream aggregation is deterministic regardless of declaration order.
/// `applied_keys`, `ignored_keys`, `ignored_trust_keys` and `warnings` keep
/// file order; no secret values ever appear in them.
#derive(Eq, Debug)
pub(all) struct WorkspaceManifest {
  members : Array[WorkspaceMember]
  applied_keys : Array[String]
  ignored_keys : Array[String]
  ignored_trust_keys : Array[String]
  warnings : Array[String]
}

///|
fn ws_trim(s : String) -> String {
  s.trim().to_owned()
}

///|
fn ws_ascii_lower(s : String) -> String {
  let buf = StringBuilder()
  for c in s {
    let code = c.to_int()
    if code >= 65 && code <= 90 {
      buf.write_char((code + 32).unsafe_to_char())
    } else {
      buf.write_char(c)
    }
  }
  buf.to_string()
}

///|
fn ws_push_unique(items : Array[String], value : String) -> Unit {
  for item in items {
    if item == value {
      return
    }
  }
  items.push(value)
}

///|
/// Drop a trailing `#` comment while respecting single/double-quoted strings
/// and backslash escapes.
fn ws_strip_comment(line : String) -> String {
  let mut in_quote = 0
  let mut escaped = false
  let mut out = ""
  for c in line {
    let code = c.to_int()
    if in_quote != 0 {
      out = out + c.to_string()
      if escaped {
        escaped = false
      } else if code == 92 {
        escaped = true
      } else if code == in_quote {
        in_quote = 0
      }
    } else if code == 34 || code == 39 {
      in_quote = code
      out = out + c.to_string()
    } else if code == 35 {
      break
    } else {
      out = out + c.to_string()
    }
  }
  out
}

///|
/// First `=` outside a quoted string, or `None`.
fn ws_find_eq(line : String) -> Int32? {
  let mut in_quote = 0
  let mut escaped = false
  let mut i = 0
  for c in line {
    let code = c.to_int()
    if in_quote != 0 {
      if escaped {
        escaped = false
      } else if code == 92 && in_quote == 34 {
        escaped = true
      } else if code == in_quote {
        in_quote = 0
      }
    } else if code == 34 || code == 39 {
      in_quote = code
    } else if code == 61 {
      return Some(i)
    }
    i = i + 1
  }
  None
}

///|
/// Parse one TOML scalar value. Returns `(decoded_text, is_quoted_string)`;
/// malformed quoted strings are hard errors so bad TOML never parses silently.
fn ws_parse_value(raw : String) -> Result[(String, Bool), String] {
  let s = ws_trim(raw)
  if s.length() == 0 {
    return Err("missing value")
  }
  let first = s.at(0).to_int()
  if first == 34 {
    if s.length() < 2 || s.at(s.length() - 1).to_int() != 34 {
      return Err("unterminated string literal")
    }
    let buf = StringBuilder()
    let last = s.length() - 1
    let mut i = 1
    while i < last {
      let code = s.at(i).to_int()
      if code == 92 {
        i = i + 1
        if i >= last {
          return Err("unterminated escape sequence in string literal")
        }
        let esc = s.at(i).to_int()
        if esc == 110 {
          buf.write_char('\n')
        } else if esc == 116 {
          buf.write_char('\t')
        } else if esc == 114 {
          buf.write_char('\r')
        } else if esc == 34 {
          buf.write_char('"')
        } else if esc == 92 {
          buf.write_char('\\')
        } else {
          buf.write_char(s.at(i).to_int().unsafe_to_char())
        }
      } else if code == 34 {
        return Err("malformed string literal")
      } else {
        buf.write_char(s.at(i).to_int().unsafe_to_char())
      }
      i = i + 1
    }
    return Ok((buf.to_string(), true))
  }
  if first == 39 {
    if s.length() < 2 || s.at(s.length() - 1).to_int() != 39 {
      return Err("unterminated literal string")
    }
    let inner = s[1:s.length() - 1].to_owned()
    for c in inner {
      if c.to_int() == 39 {
        return Err("malformed literal string")
      }
    }
    return Ok((inner, true))
  }
  Ok((s, false))
}

///|
/// Parse a bare or quoted TOML key.
fn ws_parse_key(raw : String) -> Result[String, String] {
  let s = ws_trim(raw)
  if s.length() == 0 {
    return Err("missing key")
  }
  let first = s.at(0).to_int()
  if first == 34 || first == 39 {
    match ws_parse_value(s) {
      Ok((text, quoted)) =>
        if quoted && text.length() > 0 {
          Ok(text)
        } else {
          Err("invalid quoted key")
        }
      Err(e) => Err(e)
    }
  } else {
    for c in s {
      let code = c.to_int()
      let ok = (code >= 65 && code <= 90) ||
        (code >= 97 && code <= 122) ||
        (code >= 48 && code <= 57) ||
        code == 95 ||
        code == 45 ||
        code == 46
      if !ok {
        return Err("invalid key syntax")
      }
    }
    Ok(s)
  }
}

///|
/// Last dotted segment of a key.
fn ws_leaf_key(key : String) -> String {
  let lower = ws_ascii_lower(key)
  let mut start = 0
  let mut i = 0
  while i < lower.length() {
    if lower.at(i).to_int() == 46 {
      start = i + 1
    }
    i = i + 1
  }
  lower[start:lower.length()].to_owned()
}

///|
/// Trust-domain classifier for workspace manifest keys (ADR-067): provider,
/// model, base_url, token, credential, proxy, CA, pricing, url/remote/endpoint
/// and auth-related keys are never accepted from untrusted workspace config.
fn ws_key_forbidden(key : String) -> Bool {
  let lower = ws_ascii_lower(key)
  let patterns : Array[String] = [
    "provider", "model", "base_url", "base-url", "token", "api_key", "apikey", "secret",
    "password", "passwd", "credential", "proxy", "ca_bundle", "ca-bundle", "cert",
    "pricing", "price", "cost", "url", "remote", "endpoint", "auth", "key_env", "bearer",
    "oauth",
  ]
  for pat in patterns {
    if lower.contains(pat) {
      return true
    }
  }
  let leaf = ws_leaf_key(key)
  leaf == "key" || leaf == "env" || leaf == "user" || leaf == "username"
}

///|
fn ws_valid_member_id(id : String) -> Bool {
  if id.length() == 0 || id.length() > 64 {
    return false
  }
  for c in id {
    let code = c.to_int()
    let ok = (code >= 97 && code <= 122) ||
      (code >= 48 && code <= 57) ||
      code == 95 ||
      code == 45
    if !ok {
      return false
    }
  }
  true
}

///|
/// Normalize and validate a member `path` relative to the workspace root.
/// Rejects remote URLs, absolute/drive-qualified paths, `..`/`.` escapes,
/// empty segments and `.moonwiki`/`.git` components.
fn ws_normalize_member_path(raw : String) -> Result[String, String] {
  if raw.length() == 0 {
    return Err("path must not be empty")
  }
  for c in raw {
    let code = c.to_int()
    if code < 32 || code == 127 {
      return Err("path contains control characters")
    }
  }
  let lower_raw = ws_ascii_lower(raw)
  if lower_raw.contains("://") || lower_raw.has_prefix("git@") {
    return Err("remote member URLs are not supported")
  }
  let replaced = raw.replace_all(old="\\", new="/")
  if replaced == "." {
    return Ok(".")
  }
  let mut s = replaced
  while s.has_prefix("./") {
    s = s[2:].to_owned()
  }
  while s.length() > 0 && s.at(s.length() - 1).to_int() == 47 {
    s = s[:s.length() - 1].to_owned()
  }
  if s.length() == 0 {
    return Err("path must not be empty")
  }
  if s.has_prefix("/") {
    return Err("absolute paths are not allowed")
  }
  if s.contains_char(':') {
    return Err("drive-qualified paths are not allowed")
  }
  for raw_seg in s.split("/") {
    let seg = raw_seg.to_owned()
    if seg.length() == 0 {
      return Err("path must not contain empty segments")
    }
    if seg == "." || seg == ".." {
      return Err("path must not contain '.' or '..' segments")
    }
    if seg == ".moonwiki" || seg == ".git" {
      return Err("path must not reference .moonwiki or .git")
    }
  }
  Ok(s)
}

///|
/// First segment of a normalized relative path.
fn ws_first_segment(path : String) -> String {
  let mut out = ""
  for c in path {
    if c.to_int() == 47 {
      break
    }
    out = out + c.to_string()
  }
  out
}

///|
/// Normalize and validate a member-relative `out` / `index` directory.
fn ws_normalize_related_dir(
  raw : String,
  key : String,
  allow_moonwiki : Bool,
) -> Result[String, String] {
  if raw.length() == 0 {
    return Err(key + " must not be empty")
  }
  for c in raw {
    let code = c.to_int()
    if code < 32 || code == 127 {
      return Err(key + " contains control characters")
    }
  }
  let mut s = raw.replace_all(old="\\", new="/")
  while s.has_prefix("./") {
    s = s[2:].to_owned()
  }
  while s.length() > 0 && s.at(s.length() - 1).to_int() == 47 {
    s = s[:s.length() - 1].to_owned()
  }
  if s.length() == 0 {
    return Err(key + " must not be empty")
  }
  if s.has_prefix("/") {
    return Err(key + ": absolute paths are not allowed")
  }
  if s.contains_char(':') {
    return Err(key + ": drive-qualified paths are not allowed")
  }
  for raw_seg in s.split("/") {
    let seg = raw_seg.to_owned()
    if seg.length() == 0 {
      return Err(key + " must not contain empty segments")
    }
    if seg == "." || seg == ".." {
      return Err(key + " must not contain '.' or '..' segments")
    }
  }
  let first = ws_first_segment(s)
  if first == ".git" {
    return Err(key + ": .git directories are not allowed")
  }
  if first == ".moonwiki" && !allow_moonwiki {
    return Err(key + ": .moonwiki directories are not allowed")
  }
  Ok(s)
}

///|
priv struct WsMemberBuilder {
  mut id : String?
  mut path : String?
  mut out : String?
  mut index : String?
}

///|
/// Parse and validate workspace manifest text (ADR-067). Hard errors (bad
/// TOML, missing required keys, invalid ids/paths, duplicate ids/paths, empty
/// member list) return `Err(message)`; safe unknown keys and trust-domain keys
/// are ignored and reported in `warnings` by key name only.
pub fn parse_workspace_manifest(
  text : String,
) -> Result[WorkspaceManifest, String] {
  let builders : Array[WsMemberBuilder] = []
  let applied_keys : Array[String] = []
  let ignored_keys : Array[String] = []
  let ignored_trust_keys : Array[String] = []
  let warnings : Array[String] = []
  let mut mode = "root"
  let mut section = ""
  let mut seen : Array[String] = []
  let mut line_no = 0
  for raw in text.split("\n") {
    line_no = line_no + 1
    let line = ws_trim(ws_strip_comment(raw.to_owned()))
    if line.length() == 0 {
      continue
    }
    if line.at(0).to_int() == 91 {
      // Table header: [[member]] or [section].
      if line.length() >= 4 && line.at(1).to_int() == 91 {
        if !line.has_suffix("]]") {
          return Err(
            "invalid workspace manifest line " +
            line_no.to_string() +
            ": malformed table header",
          )
        }
        let inner = ws_trim(line[2:line.length() - 2].to_owned())
        if inner.length() == 0 ||
          inner.contains_char('[') ||
          inner.contains_char(']') {
          return Err(
            "invalid workspace manifest line " +
            line_no.to_string() +
            ": malformed table header",
          )
        }
        if inner == "member" {
          builders.push(WsMemberBuilder::{
            id: None,
            path: None,
            out: None,
            index: None,
          })
          mode = "member"
          section = ""
        } else {
          mode = "other"
          section = inner
          ws_push_unique(
            warnings,
            "ignored unknown workspace table: [[" + inner + "]]",
          )
        }
        seen = []
      } else {
        if !line.has_suffix("]") {
          return Err(
            "invalid workspace manifest line " +
            line_no.to_string() +
            ": malformed table header",
          )
        }
        let inner = ws_trim(line[1:line.length() - 1].to_owned())
        if inner.length() == 0 ||
          inner.contains_char('[') ||
          inner.contains_char(']') {
          return Err(
            "invalid workspace manifest line " +
            line_no.to_string() +
            ": malformed table header",
          )
        }
        mode = "other"
        section = inner
        seen = []
      }
      continue
    }
    let eq_pos = match ws_find_eq(line) {
      Some(p) => p
      None =>
        return Err(
          "invalid workspace manifest line " +
          line_no.to_string() +
          ": expected key = value",
        )
    }
    let key = match ws_parse_key(line[0:eq_pos].to_owned()) {
      Ok(k) => k
      Err(e) =>
        return Err(
          "invalid workspace manifest line " + line_no.to_string() + ": " + e,
        )
    }
    let raw_value = line[eq_pos + 1:].to_owned()
    let value_parsed = match ws_parse_value(raw_value) {
      Ok(v) => v
      Err(e) =>
        return Err(
          "invalid workspace manifest line " + line_no.to_string() + ": " + e,
        )
    }
    for prior in seen {
      if prior == key {
        return Err(
          "invalid workspace manifest line " +
          line_no.to_string() +
          ": duplicate key '" +
          key +
          "'",
        )
      }
    }
    seen.push(key)
    if mode == "member" {
      let builder = builders[builders.length() - 1]
      if key == "id" || key == "path" || key == "out" || key == "index" {
        let value = match value_parsed {
          (v, true) => v
          (_, false) =>
            return Err(
              "invalid workspace manifest line " +
              line_no.to_string() +
              ": member." +
              key +
              " must be a quoted string",
            )
        }
        if key == "id" {
          builder.id = Some(value)
        } else if key == "path" {
          builder.path = Some(value)
        } else if key == "out" {
          builder.out = Some(value)
        } else {
          builder.index = Some(value)
        }
        ws_push_unique(applied_keys, "member." + key)
      } else {
        let full = "member." + key
        if ws_key_forbidden(key) {
          ws_push_unique(ignored_trust_keys, full)
          ws_push_unique(
            warnings,
            "ignored forbidden workspace config key: " +
            full +
            " (provider/model/credentials/network/pricing are not allowed in workspace manifests)",
          )
        } else {
          ws_push_unique(ignored_keys, full)
          ws_push_unique(
            warnings,
            "ignored unknown workspace config key: " + full,
          )
        }
      }
    } else {
      let full = if mode == "root" || section.length() == 0 {
        key
      } else {
        section + "." + key
      }
      if ws_key_forbidden(key) {
        ws_push_unique(ignored_trust_keys, full)
        ws_push_unique(
          warnings,
          "ignored forbidden workspace config key: " +
          full +
          " (provider/model/credentials/network/pricing are not allowed in workspace manifests)",
        )
      } else {
        ws_push_unique(ignored_keys, full)
        ws_push_unique(
          warnings,
          "ignored unknown workspace config key: " + full,
        )
      }
    }
  }
  let members : Array[WorkspaceMember] = []
  let seen_ids : Array[String] = []
  let seen_paths : Array[String] = []
  let mut member_index = 0
  for builder in builders {
    member_index = member_index + 1
    let id = match builder.id {
      Some(v) => v
      None =>
        return Err(
          "workspace member #" +
          member_index.to_string() +
          " is missing required key 'id'",
        )
    }
    if !ws_valid_member_id(id) {
      return Err(
        "workspace member #" +
        member_index.to_string() +
        " has invalid id (expected [a-z0-9_-]+, max 64 chars)",
      )
    }
    for prior in seen_ids {
      if prior == id {
        return Err("duplicate workspace member id: " + id)
      }
    }
    seen_ids.push(id)
    let raw_path = match builder.path {
      Some(v) => v
      None =>
        return Err(
          "workspace member '" + id + "' is missing required key 'path'",
        )
    }
    let path = match ws_normalize_member_path(raw_path) {
      Ok(p) => p
      Err(e) => return Err("workspace member '" + id + "': path: " + e)
    }
    for prior in seen_paths {
      if prior == path {
        return Err(
          "duplicate workspace member path '" +
          path +
          "' (members '" +
          id +
          "' and a prior member)",
        )
      }
    }
    seen_paths.push(path)
    let out = match builder.out {
      Some(v) =>
        match ws_normalize_related_dir(v, "out", false) {
          Ok(d) => d
          Err(e) => return Err("workspace member '" + id + "': " + e)
        }
      None => "wiki"
    }
    let index = match builder.index {
      Some(v) =>
        match ws_normalize_related_dir(v, "index", true) {
          Ok(d) => d
          Err(e) => return Err("workspace member '" + id + "': " + e)
        }
      None => ".moonwiki/index"
    }
    members.push(WorkspaceMember::{ id, path, out, index, })
  }
  if members.length() == 0 {
    return Err(
      "workspace manifest must define at least one [[member]] with id and path",
    )
  }
  members.sort_by(fn(a, b) { a.id.lexical_compare(b.id) })
  Ok(WorkspaceManifest::{
    members,
    applied_keys,
    ignored_keys,
    ignored_trust_keys,
    warnings,
  })
}
