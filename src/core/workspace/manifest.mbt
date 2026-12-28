///|
pub const WORKSPACE_MANIFEST_FILE : String = ".moonwiki-workspace.toml"

///|
#derive(Eq, Debug)
pub(all) struct WorkspaceMember {
  id : String
  path : String
  out : String
  index : String
}

///|
#derive(Eq, Debug)
pub(all) struct WorkspaceManifest {
  members : Array[WorkspaceMember]
  applied_keys : Array[String]
  ignored_keys : Array[String]
  ignored_trust_keys : Array[String]
  warnings : Array[String]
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
  let doc = match @toml.parse_toml_document(text) {
    Ok(d) => d
    Err(e) =>
      return Err(
        "invalid workspace manifest line " +
        e.line.to_string() +
        ": " +
        e.message,
      )
  }
  for item in doc.items {
    match item {
      @toml.TomlTableItem(table) => {
        if table.array_table {
          if table.name == "member" {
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
            section = table.name
            ws_push_unique(
              warnings,
              "ignored unknown workspace table: [[" + table.name + "]]",
            )
          }
        } else {
          mode = "other"
          section = table.name
        }
        seen = []
      }
      @toml.TomlEntryItem(entry) => {
        let key = entry.key
        let line_no = entry.line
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
            let value = match entry.value.string_value() {
              Some(v) => v
              None =>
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
