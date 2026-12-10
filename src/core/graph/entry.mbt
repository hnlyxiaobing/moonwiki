///|
/// Rank used to break ties between entry candidates; lower wins.
fn entry_rank(kind : EntryKind) -> Int32 {
  match kind {
    Main => 0
    Cli => 1
    Server => 2
    App => 3
    Index => 4
  }
}

///|
/// Recognise an entry stem (file name without extension).
///
/// Only the exact lowercase and capitalised spellings are accepted, so words
/// such as `maintenance` or `application` never become entry points.
fn entry_kind_of_stem(stem : String) -> EntryKind? {
  match stem {
    "main" => Some(Main)
    "Main" => Some(Main)
    "index" => Some(Index)
    "Index" => Some(Index)
    "server" => Some(Server)
    "Server" => Some(Server)
    "app" => Some(App)
    "App" => Some(App)
    "cli" => Some(Cli)
    "Cli" => Some(Cli)
    "CLI" => Some(Cli)
    _ => None
  }
}

///|
/// Whether an extension denotes a source/program file that can be an entry.
fn is_entry_extension(ext : String) -> Bool {
  match ext {
    "rs" => true
    "go" => true
    "py" => true
    "js" => true
    "jsx" => true
    "ts" => true
    "tsx" => true
    "mjs" => true
    "cjs" => true
    "java" => true
    "kt" => true
    "kts" => true
    "cs" => true
    "rb" => true
    "ex" => true
    "exs" => true
    "mbt" => true
    "c" => true
    "cc" => true
    "cpp" => true
    "cxx" => true
    "h" => true
    "hh" => true
    "hpp" => true
    "swift" => true
    "php" => true
    "scala" => true
    "sh" => true
    "ps1" => true
    "lua" => true
    "r" => true
    "jl" => true
    "dart" => true
    "fs" => true
    "fsx" => true
    "vb" => true
    "pl" => true
    "pm" => true
    "clj" => true
    "hs" => true
    "ml" => true
    "mli" => true
    "elm" => true
    "nim" => true
    "zig" => true
    "v" => true
    _ => false
  }
}

///|
/// Index of the last `.` in a file name, or -1.
fn last_dot_index(name : String) -> Int32 {
  let mut i = name.length() - 1
  while i >= 0 {
    if name.at(i).to_int() == '.'.to_int() {
      return i
    }
    i = i - 1
  }
  -1
}

///|
/// Recognise a file name as an entry point by name and extension.
fn entry_kind_of_file_name(name : String) -> EntryKind? {
  let dot = last_dot_index(name)
  if dot <= 0 || dot == name.length() - 1 {
    return None
  }
  let stem = name[:dot].to_owned()
  let ext = name[dot + 1:].to_owned()
  if !is_entry_extension(ext) {
    return None
  }
  entry_kind_of_stem(stem)
}

///|
/// Compare two entry candidates; lower rank wins, then code-unit path order.
fn compare_entry_candidates(
  kind_a : EntryKind,
  path_a : String,
  kind_b : EntryKind,
  path_b : String,
) -> Int32 {
  let rank_a = entry_rank(kind_a)
  let rank_b = entry_rank(kind_b)
  if rank_a < rank_b {
    -1
  } else if rank_a > rank_b {
    1
  } else {
    compare_path_strings(path_a, path_b).to_int()
  }
}

///|
/// Choose the single entry point of a package by file naming only.
///
/// Candidates are ranked `main` > `cli` > `server` > `app` > `index`; ties are
/// broken by code-unit path order, so the result is deterministic.
fn detect_entry_by_name(
  entries : ArrayView[@model.FileEntry],
  root : String,
) -> EntryPoint? {
  let mut best : EntryPoint? = None
  for entry in entries {
    let path = entry.path().to_string()
    if !is_under_root(path, root) {
      continue
    }
    let segments = split_path(path)
    if segments.length() == 0 {
      continue
    }
    let name = segments[segments.length() - 1]
    match entry_kind_of_file_name(name) {
      Some(kind) =>
        match best {
          None => best = Some(EntryPoint::{ kind, path, })
          Some(current) =>
            if compare_entry_candidates(kind, path, current.kind, current.path) <
              0 {
              best = Some(EntryPoint::{ kind, path, })
            }
        }
      None => ()
    }
  }
  best
}

///|
/// Whether the snapshot contains an entry with exactly this path.
fn has_entry_path(entries : ArrayView[@model.FileEntry], path : String) -> Bool {
  for entry in entries {
    if entry.path().to_string() == path {
      return true
    }
  }
  false
}

///|
/// Resolve a manifest-declared entry reference relative to the package root and
/// accept it only when the snapshot really contains that file.
fn declared_entry_at(
  root : String,
  reference : String,
  kind : EntryKind,
  entries : ArrayView[@model.FileEntry],
) -> EntryPoint? {
  match resolve_relative(split_path(root), reference) {
    Some(path) =>
      if path.length() > 0 && has_entry_path(entries, path) {
        Some(EntryPoint::{ kind, path, })
      } else {
        None
      }
    None => None
  }
}

///|
/// Read the first string-valued JSON field named `key` (one field per line).
fn json_string_field(text : String, key : String) -> String? {
  let prefix = "\"" + key + "\""
  for line in text.split("\n") {
    let trimmed = line.trim().to_owned()
    if trimmed.has_prefix(prefix) {
      match after_first_colon(trimmed) {
        Some(rest) =>
          match first_quoted(rest) {
            Some(value) => return Some(value)
            None => ()
          }
        None => ()
      }
    }
  }
  None
}

///|
/// Find the `path` value of `[[bin]]` sections in a Cargo manifest.
fn cargo_bin_entry(
  text : String,
  root : String,
  entries : ArrayView[@model.FileEntry],
) -> EntryPoint? {
  let mut in_bin = false
  let mut declared : String? = None
  for line in text.split("\n") {
    let trimmed = line.trim().to_owned()
    if trimmed == "[[bin]]" {
      in_bin = true
      continue
    }
    if trimmed.has_prefix("[") && trimmed.has_suffix("]") {
      in_bin = false
      continue
    }
    if in_bin && trimmed.has_prefix("path") {
      match after_first_equal(trimmed) {
        Some(rest) =>
          match first_quoted(rest) {
            Some(value) => declared = Some(value)
            None => ()
          }
        None => ()
      }
    }
  }
  match declared {
    Some(reference) => declared_entry_at(root, reference, Main, entries)
    None => None
  }
}

///|
/// Deterministically choose an entry point from manifest fields, falling back to
/// `None` when the manifest has no usable and present declaration.
///
/// Supported fields: `package.json` `main` (Main) and `bin` (Cli, string form),
/// and Cargo `[[bin]]` `path` (Main). Declarations that point at files absent
/// from the snapshot are ignored rather than fabricated.
fn declared_entry(
  kind : ManifestKind,
  text : String,
  root : String,
  entries : ArrayView[@model.FileEntry],
) -> EntryPoint? {
  match kind {
    Npm => {
      match json_string_field(text, "main") {
        Some(reference) =>
          match declared_entry_at(root, reference, Main, entries) {
            Some(point) => return Some(point)
            None => ()
          }
        None => ()
      }
      match json_string_field(text, "bin") {
        Some(reference) => declared_entry_at(root, reference, Cli, entries)
        None => None
      }
    }
    Cargo => cargo_bin_entry(text, root, entries)
    _ => None
  }
}
