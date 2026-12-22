// PageFacts builder (ADR-033 Phase 2).
//
// Pure function over the page's selected evidence items and package graph.
// Evidence items are sanitized through the single safety entry
// (`@context.sanitize_evidence_table`) before any fact is derived; every fact
// carries existing evidence ids. No fact is fabricated when evidence is
// missing; unsupported code languages only get generic file/dependency facts
// and an explicit capability-missing marker.

///|
/// Metadata value for an evidence item (`key=...`), or the empty string.
fn fact_meta(item : @context.EvidenceItem, key : String) -> String {
  let metas = item.metadata()
  let prefix = key + "="
  let mut i = 0
  while i < metas.length() {
    let entry = metas[i]
    if entry.has_prefix(prefix) {
      return entry[prefix.length():entry.length()].to_owned()
    }
    i = i + 1
  }
  ""
}

///|
/// Non-negative decimal integer parser (no sign, no whitespace).
fn fact_parse_uint(text : String) -> Int32? {
  if text.length() == 0 {
    return None
  }
  let mut value = 0
  let mut i = 0
  while i < text.length() {
    let code = text.at(i).to_int()
    if code < 48 || code > 57 {
      return None
    }
    value = value * 10 + (code - 48)
    i = i + 1
  }
  Some(value)
}

///|
/// Parse a `lines=START-END` metadata value into `(start, end)`; `(0, 0)`
/// when missing or malformed.
fn fact_line_range(item : @context.EvidenceItem) -> (Int32, Int32) {
  let raw = fact_meta(item, "lines")
  match raw.split_once("-") {
    Some((a, b)) =>
      match (fact_parse_uint(a.to_owned()), fact_parse_uint(b.to_owned())) {
        (Some(start), Some(end)) => (start, end)
        _ => (0, 0)
      }
    None => (0, 0)
  }
}

///|
/// Lowercase ASCII spelling used for language tags.
fn fact_lower(text : String) -> String {
  text.trim().to_owned().to_lower()
}

///|
/// Languages that are never expected to carry a code symbol parser.
fn fact_non_code_language(lang : String) -> Bool {
  match lang {
    ""
    | "text"
    | "unknown"
    | "plaintext"
    | "markdown"
    | "md"
    | "json"
    | "toml"
    | "yaml"
    | "yml"
    | "ini"
    | "xml"
    | "html"
    | "css"
    | "shell"
    | "bash"
    | "sh"
    | "makefile"
    | "dockerfile"
    | "csv"
    | "env" => true
    _ => false
  }
}

///|
/// Final path segment of a repository-relative path.
fn fact_base_name(path : String) -> String {
  let n = path.length()
  let mut i = n - 1
  while i >= 0 {
    if path.at(i).to_int() == 47 {
      return path[i + 1:n].to_owned()
    }
    i = i - 1
  }
  path
}

///|
/// Whether `path` is a manifest/config file by name or extension.
fn fact_is_config_like(path : String) -> Bool {
  let base = fact_lower(fact_base_name(path))
  match @graph.ManifestKind::from_file_name(fact_base_name(path)) {
    Some(_) => true
    None =>
      base.has_suffix(".toml") ||
      base.has_suffix(".yaml") ||
      base.has_suffix(".yml") ||
      base.has_suffix(".json") ||
      base.has_suffix(".ini") ||
      base.has_suffix(".cfg") ||
      base.has_suffix(".conf") ||
      base.has_suffix(".properties") ||
      base.has_suffix(".env") ||
      base.has_prefix(".env")
  }
}

///|
/// Whether `path` is a recognised manifest file name.
fn fact_is_manifest_path(path : String) -> Bool {
  match @graph.ManifestKind::from_file_name(fact_base_name(path)) {
    Some(_) => true
    None => false
  }
}

///|
/// Whether `path` looks like a test file/directory.
fn fact_is_test_path(path : String) -> Bool {
  let lower = path.to_lower()
  let base = fact_lower(fact_base_name(path))
  if base.has_suffix("_test.mbt") ||
    base.has_suffix("_test.go") ||
    base.has_suffix("_test.py") ||
    base.has_suffix("_test.c") ||
    base.has_suffix("_test.cc") ||
    base.has_suffix("_test.cpp") ||
    base.has_suffix(".test.ts") ||
    base.has_suffix(".test.js") ||
    base.has_suffix(".spec.ts") ||
    base.has_suffix(".spec.js") ||
    base.has_prefix("test_") {
    return true
  }
  if lower.has_prefix("tests/") || lower.has_prefix("test/") {
    return true
  }
  lower.contains("/tests/") ||
  lower.contains("/test/") ||
  lower.contains("/__tests__/")
}

///|
/// Flatten one text into a single printable line (control/whitespace collapsed,
/// trimmed) and truncate to at most `max_chars` Unicode scalar values.
fn fact_flatten(text : String, max_chars : Int32) -> String {
  let buf = StringBuilder()
  let mut has_output = false
  let mut pending_space = false
  let mut count = 0
  for c in text {
    let code = c.to_int()
    let is_control = code < 32 ||
      (code >= 127 && code <= 159) ||
      code == 0x2028 ||
      code == 0x2029
    if is_control || c == ' ' || c == '\t' {
      if has_output {
        pending_space = true
      }
      continue
    }
    if count >= max_chars {
      break
    }
    if pending_space {
      buf.write_char(' ')
      pending_space = false
      count = count + 1
    }
    has_output = true
    buf.write_char(c)
    count = count + 1
  }
  buf.to_string().trim().to_owned()
}

///|
/// Clean one sanitized evidence text for use as a code-block excerpt: CRLF is
/// normalized to LF, forbidden control characters become spaces, leading and
/// trailing whitespace is trimmed and the text is truncated by characters.
fn fact_clean_excerpt(text : String, max_chars : Int32) -> String {
  let chars = text.to_array()
  let buf = StringBuilder()
  let mut i = 0
  while i < chars.length() {
    let c = chars[i]
    if c.to_int() == 13 {
      if i + 1 < chars.length() && chars[i + 1].to_int() == 10 {
        i = i + 1
        continue
      }
      buf.write_char('\n')
    } else {
      let code = c.to_int()
      let is_control = (code < 32 && code != 10 && code != 9) ||
        (code >= 127 && code <= 159) ||
        code == 0x2028 ||
        code == 0x2029
      if is_control {
        buf.write_char(' ')
      } else {
        buf.write_char(c)
      }
    }
    i = i + 1
  }
  let cleaned = buf.to_string().trim().to_owned()
  let out = StringBuilder()
  let mut count = 0
  for c in cleaned {
    if count >= max_chars {
      break
    }
    out.write_char(c)
    count = count + 1
  }
  out.to_string()
}

///|
/// Push `value` if not already present.
fn fact_push_unique(arr : Array[String], value : String) -> Unit {
  if value.length() == 0 {
    return
  }
  let mut i = 0
  while i < arr.length() {
    if arr[i] == value {
      return
    }
    i = i + 1
  }
  arr.push(value)
}

///|
/// Whether `path` is inside package root `root` (`""` is the repository root).
fn fact_path_in_package(path : String, root : String) -> Bool {
  if root.length() == 0 {
    return true
  }
  if path == root {
    return true
  }
  path.length() > root.length() &&
  path.has_prefix(root) &&
  path.at(root.length()).to_int() == 47
}

///|
/// Entry kind label (EntryKind has no to_string in core:graph).
fn fact_entry_kind_label(kind : @graph.EntryKind) -> String {
  match kind {
    @graph.EntryKind::Main => "main"
    @graph.EntryKind::Index => "index"
    @graph.EntryKind::Server => "server"
    @graph.EntryKind::App => "app"
    @graph.EntryKind::Cli => "cli"
  }
}

///|
/// Package kind label.
fn fact_package_kind_label(kind : @graph.PackageKind) -> String {
  match kind {
    @graph.PackageKind::Manifest => "manifest"
    @graph.PackageKind::Directory => "directory"
  }
}

///|
/// Copy of the evidence ids whose item path is inside `root`.
fn fact_ids_under_root(
  files : Array[FactFile],
  root : String,
  limit : Int32,
) -> Array[String] {
  let out : Array[String] = []
  let mut i = 0
  while i < files.length() && out.length() < limit {
    let file = files[i]
    if fact_path_in_package(file.path, root) {
      let mut j = 0
      while j < file.evidence_ids.length() && out.length() < limit {
        fact_push_unique(out, file.evidence_ids[j])
        j = j + 1
      }
    }
    i = i + 1
  }
  out
}

///|
/// Unique strings sorted deterministically.
fn fact_unique_sorted(arr : Array[String]) -> Array[String] {
  let out : Array[String] = []
  let mut i = 0
  while i < arr.length() {
    fact_push_unique(out, arr[i])
    i = i + 1
  }
  out.sort_by(fn(a, b) { a.compare(b) })
  out
}

///|
/// Find the file path whose base name equals `file_name` (prefers inside root).
fn fact_find_manifest_path(
  files : Array[FactFile],
  root : String,
  file_name : String,
) -> String? {
  let mut i = 0
  while i < files.length() {
    if fact_base_name(files[i].path) == file_name &&
      fact_path_in_package(files[i].path, root) {
      return Some(files[i].path)
    }
    i = i + 1
  }
  None
}

///|
/// Evidence ids for one entry point path, falling back to ids under its package
/// root; empty when no evidence backs it.
fn fact_entry_ids(
  files : Array[FactFile],
  entry_path : String,
  node_root : String,
) -> Array[String] {
  let ids : Array[String] = []
  let mut fi = 0
  while fi < files.length() {
    if files[fi].path == entry_path {
      let mut j = 0
      while j < files[fi].evidence_ids.length() {
        fact_push_unique(ids, files[fi].evidence_ids[j])
        j = j + 1
      }
    }
    fi = fi + 1
  }
  if ids.length() == 0 {
    let fallback = fact_ids_under_root(files, node_root, 4)
    let mut j = 0
    while j < fallback.length() {
      fact_push_unique(ids, fallback[j])
      j = j + 1
    }
  }
  ids
}

///|
/// Build the deterministic fact card for one page from its selected evidence
/// items and the package graph. The input items are sanitized again through
/// `@context.sanitize_evidence_table`; private-key items are dropped before any
/// fact is derived.
pub fn build_page_facts(input : PageFactsInput) -> PageFacts {
  let table = @context.EvidenceTable::make(input.page_id, input.items)
  let (clean_table, _findings) = @context.sanitize_evidence_table(table)
  let clean_items = clean_table.items().to_owned()
  let dropped = input.items.length() - clean_items.length()
  let coords : Array[FactEvidenceCoord] = []
  let excerpts : Array[FactExcerpt] = []
  let package_evidence_ids : Array[String] = []
  let raw_files : Array[FactFile] = []
  let symbols : Array[FactSymbol] = []
  let dependencies : Array[FactDependency] = []
  let config_keys : Array[FactConfigKey] = []
  let coverage : Array[FactCoverage] = []
  let supported_languages : Array[String] = []
  let unsupported_languages : Array[String] = []
  let warnings : Array[String] = []
  let mut item_index = 0
  while item_index < clean_items.length() {
    let item = clean_items[item_index]
    let evidence_id = item.evidence_id()
    let range = fact_line_range(item)
    let start_line = range.0
    let end_line = range.1
    let language_raw = fact_meta(item, "language")
    let language = if language_raw.trim().length() == 0 {
      "unknown"
    } else {
      language_raw
    }
    let path = match item.path() {
      Some(p) => p.to_string()
      None => ""
    }
    if path.length() > 0 {
      coords.push(FactEvidenceCoord::{
        evidence_id,
        path,
        start_line,
        end_line,
      })
      if fact_path_in_package(path, input.package_root) {
        fact_push_unique(package_evidence_ids, evidence_id)
      }
      let role = @graph.classify_path_role(path).label()
      let mut existing_file = -1
      let mut fi = 0
      while fi < raw_files.length() {
        if raw_files[fi].path == path {
          existing_file = fi
          break
        }
        fi = fi + 1
      }
      if existing_file < 0 {
        raw_files.push(FactFile::{
          path,
          language,
          role,
          start_line,
          end_line,
          evidence_ids: [evidence_id],
        })
      } else {
        let file = raw_files[existing_file]
        let ids = file.evidence_ids.copy()
        fact_push_unique(ids, evidence_id)
        let new_start = if file.start_line <= 0 {
          start_line
        } else if start_line > 0 && start_line < file.start_line {
          start_line
        } else {
          file.start_line
        }
        let new_end = if end_line > file.end_line {
          end_line
        } else {
          file.end_line
        }
        raw_files[existing_file] = FactFile::{
          path: file.path,
          language: file.language,
          role: file.role,
          start_line: new_start,
          end_line: new_end,
          evidence_ids: ids,
        }
      }
    }
    // Categories for excerpt material and symbol parsing.
    let role_label = if path.length() > 0 {
      @graph.classify_path_role(path).label()
    } else {
      "other"
    }
    let is_manifest = path.length() > 0 && fact_is_manifest_path(path)
    let is_doc = role_label == "doc"
    let is_config = role_label == "config" ||
      is_manifest ||
      (path.length() > 0 && fact_is_config_like(path))
    let is_test = path.length() > 0 && fact_is_test_path(path)
    let is_coverage = match item.kind() {
      @context.EvidenceKind::Coverage => true
      _ => false
    }
    let category = if is_coverage {
      "coverage"
    } else if is_manifest {
      "manifest"
    } else if is_config {
      "config"
    } else if is_doc {
      "doc"
    } else if is_test {
      "test"
    } else if path.length() > 0 {
      "code"
    } else {
      "other"
    }
    // Excerpt: always sanitized text only, control characters normalized.
    let excerpt_text = fact_clean_excerpt(item.text(), FACT_EXCERPT_MAX_CHARS)
    if excerpt_text.length() > 0 {
      excerpts.push(FactExcerpt::{
        path,
        language,
        category,
        evidence_id,
        text: excerpt_text,
      })
    }
    if is_coverage {
      coverage.push(FactCoverage::{
        label: if path.length() > 0 {
          path
        } else {
          "coverage"
        },
        text: fact_flatten(item.text(), 200),
        evidence_ids: [evidence_id],
      })
    }
    if path.length() > 0 && is_config && !is_doc {
      fact_extract_config(path, item, start_line, evidence_id, config_keys)
    }
    // Symbol/import extraction only for code-like languages (docs/config are
    // generic facts and never reported as missing a symbol parser).
    if path.length() > 0 && !is_doc && !is_config {
      let lang_lower = fact_lower(language)
      if !fact_non_code_language(lang_lower) {
        let extracted = @retrieval.extract_symbols(
          path,
          lang_lower,
          item.text(),
        )
        let entries = extracted.0
        let edges = extracted.1
        let sym_warnings = extracted.2
        let mut supported = true
        let mut wi = 0
        while wi < sym_warnings.length() {
          let warning = sym_warnings[wi]
          if warning.has_prefix("symbol-extract:unsupported:") {
            supported = false
            fact_push_unique(unsupported_languages, lang_lower)
          }
          fact_push_unique(warnings, warning)
          wi = wi + 1
        }
        if supported {
          fact_push_unique(supported_languages, lang_lower)
          fact_push_symbols(
            path, lang_lower, item, start_line, evidence_id, entries, symbols,
          )
          fact_push_dependencies(
            path,
            input.package_root,
            start_line,
            evidence_id,
            edges,
            dependencies,
          )
        }
      }
    }
    item_index = item_index + 1
  }
  raw_files.sort_by(fn(a, b) { a.path.compare(b.path) })
  let files = raw_files.copy()
  // Package fact from the package graph (only when evidence exists under root).
  let package_fact : FactPackage? = match
    @graph.PackagePath::parse(input.package_root) {
    Err(_) => None
    Ok(root_path) =>
      match input.graph.find_node(root_path) {
        None => None
        Some(node) =>
          if package_evidence_ids.length() == 0 {
            None
          } else {
            let manifest_kind = match node.manifest() {
              Some(mk) => Some(mk.file_name())
              None => None
            }
            let manifest_path = match manifest_kind {
              Some(file_name) =>
                fact_find_manifest_path(files, input.package_root, file_name)
              None => None
            }
            let entry_path = match node.entry() {
              Some(e) => Some(e.path())
              None => None
            }
            let entry_kind = match node.entry() {
              Some(e) => Some(fact_entry_kind_label(e.kind()))
              None => None
            }
            Some(FactPackage::{
              root: input.package_root,
              role: @graph.classify_package_role(input.package_root).label(),
              kind: fact_package_kind_label(node.kind()),
              manifest_path,
              manifest_kind,
              entry_path,
              entry_kind,
              evidence_ids: package_evidence_ids.copy(),
            })
          }
      }
  }
  // Entry facts for in-scope graph nodes (bound to evidence under that node).
  let entries : Array[FactEntry] = []
  let nodes = input.graph.nodes()
  let mut ni = 0
  while ni < nodes.length() {
    let node = nodes[ni]
    let node_root = node.root().to_string()
    if fact_path_in_package(node_root, input.package_root) {
      match node.entry() {
        None => ()
        Some(entry) => {
          let entry_path = entry.path()
          let ids = fact_entry_ids(files, entry_path, node_root)
          if ids.length() > 0 {
            entries.push(FactEntry::{
              package_root: node_root,
              kind: fact_entry_kind_label(entry.kind()),
              path: entry_path,
              evidence_ids: ids,
            })
          }
        }
      }
    }
    ni = ni + 1
  }
  // Package graph dependency edges in scope, bound to evidence under the
  // involved packages (never fabricated).
  let graph_edges = input.graph.edges()
  let mut edge_i = 0
  while edge_i < graph_edges.length() && dependencies.length() < 240 {
    let edge = graph_edges[edge_i]
    let from_root = edge.from().to_string()
    let to_root = edge.to().to_string()
    let in_scope = input.package_root.length() == 0 ||
      from_root == input.package_root ||
      to_root == input.package_root
    if in_scope {
      let ids = fact_ids_under_root(files, from_root, 4)
      let use_ids = if ids.length() > 0 {
        ids
      } else {
        fact_ids_under_root(files, to_root, 4)
      }
      if use_ids.length() > 0 {
        dependencies.push(FactDependency::{
          from_path: from_root,
          from_package: from_root,
          to_package: to_root,
          specifier: to_root,
          to_path: "",
          kind: "package-edge",
          line: 0,
          evidence_ids: use_ids,
        })
      }
    }
    edge_i = edge_i + 1
  }
  // Test facts: extracted test symbols, else file-level test entries.
  let tests : Array[FactTest] = []
  let mut ti = 0
  while ti < files.length() {
    let file = files[ti]
    let mut has_symbol_tests = false
    let mut si = 0
    while si < symbols.length() {
      if symbols[si].path == file.path && symbols[si].kind == "test" {
        has_symbol_tests = true
        tests.push(FactTest::{
          path: file.path,
          name: symbols[si].name,
          line: symbols[si].start_line,
          evidence_ids: symbols[si].evidence_ids,
        })
      }
      si = si + 1
    }
    if !has_symbol_tests && fact_is_test_path(file.path) {
      tests.push(FactTest::{
        path: file.path,
        name: "",
        line: file.start_line,
        evidence_ids: file.evidence_ids,
      })
    }
    ti = ti + 1
  }
  symbols.sort_by(fn(a, b) {
    let c = a.path.compare(b.path)
    if c != 0 {
      return c
    }
    if a.start_line != b.start_line {
      return if a.start_line < b.start_line { -1 } else { 1 }
    }
    let d = a.name.compare(b.name)
    if d != 0 {
      return d
    }
    a.kind.compare(b.kind)
  })
  dependencies.sort_by(fn(a, b) {
    let c = a.from_path.compare(b.from_path)
    if c != 0 {
      return c
    }
    if a.line != b.line {
      return if a.line < b.line { -1 } else { 1 }
    }
    let d = a.specifier.compare(b.specifier)
    if d != 0 {
      return d
    }
    a.kind.compare(b.kind)
  })
  entries.sort_by(fn(a, b) {
    let c = a.path.compare(b.path)
    if c != 0 {
      return c
    }
    let d = a.kind.compare(b.kind)
    if d != 0 {
      return d
    }
    a.package_root.compare(b.package_root)
  })
  config_keys.sort_by(fn(a, b) {
    let c = a.path.compare(b.path)
    if c != 0 {
      return c
    }
    if a.line != b.line {
      return if a.line < b.line { -1 } else { 1 }
    }
    a.key.compare(b.key)
  })
  tests.sort_by(fn(a, b) {
    let c = a.path.compare(b.path)
    if c != 0 {
      return c
    }
    if a.line != b.line {
      return if a.line < b.line { -1 } else { 1 }
    }
    a.name.compare(b.name)
  })
  coverage.sort_by(fn(a, b) {
    let c = a.label.compare(b.label)
    if c != 0 {
      return c
    }
    a.text.compare(b.text)
  })
  coords.sort_by(fn(a, b) {
    let c = a.path.compare(b.path)
    if c != 0 {
      return c
    }
    if a.start_line != b.start_line {
      return if a.start_line < b.start_line { -1 } else { 1 }
    }
    if a.end_line != b.end_line {
      return if a.end_line < b.end_line { -1 } else { 1 }
    }
    a.evidence_id.compare(b.evidence_id)
  })
  excerpts.sort_by(fn(a, b) {
    let c = a.path.compare(b.path)
    if c != 0 {
      return c
    }
    a.evidence_id.compare(b.evidence_id)
  })
  PageFacts::{
    page_id: input.page_id,
    package_root: input.package_root,
    doc_kind: input.doc_kind,
    language: input.language,
    package_fact,
    package_evidence_ids: fact_unique_sorted(package_evidence_ids),
    files,
    symbols,
    dependencies,
    entries,
    config_keys,
    tests,
    coverage,
    evidence_coords: coords,
    excerpts,
    supported_languages: fact_unique_sorted(supported_languages),
    unsupported_languages: fact_unique_sorted(unsupported_languages),
    warnings: fact_unique_sorted(warnings),
    dropped_sensitive_items: dropped,
  }
}

///|
/// Append symbol facts extracted from one sanitized evidence item.
fn fact_push_symbols(
  path : String,
  language : String,
  item : @context.EvidenceItem,
  offset : Int32,
  evidence_id : String,
  entries : Array[@retrieval.SymbolEntry],
  out : Array[FactSymbol],
) -> Unit {
  let lines = item.text().split("\n").collect()
  let line_offset = if offset > 0 { offset - 1 } else { 0 }
  let mut i = 0
  while i < entries.length() {
    let entry = entries[i]
    let rel = entry.start_line()
    let mut signature = ""
    if rel >= 1 && rel <= lines.length() {
      signature = fact_flatten(
        lines[rel - 1].to_owned(),
        FACT_SIGNATURE_MAX_CHARS,
      )
    }
    if signature.length() == 0 {
      signature = fact_flatten(entry.name(), FACT_SIGNATURE_MAX_CHARS)
    }
    out.push(FactSymbol::{
      path,
      name: entry.name(),
      kind: entry.kind().to_string(),
      container: entry.container(),
      start_line: line_offset + entry.start_line(),
      end_line: line_offset + entry.end_line(),
      signature,
      language,
      evidence_ids: [evidence_id],
    })
    i = i + 1
  }
}

///|
/// Append import/require dependency facts extracted from one sanitized item.
fn fact_push_dependencies(
  path : String,
  package_root : String,
  offset : Int32,
  evidence_id : String,
  edges : Array[@retrieval.ReferenceEdge],
  out : Array[FactDependency],
) -> Unit {
  let line_offset = if offset > 0 { offset - 1 } else { 0 }
  let mut i = 0
  while i < edges.length() {
    let edge = edges[i]
    let to_path = match edge.to_path() {
      Some(p) => p
      None => ""
    }
    out.push(FactDependency::{
      from_path: path,
      from_package: package_root,
      to_package: "",
      specifier: fact_flatten(edge.specifier(), 200),
      to_path,
      kind: edge.kind().to_string(),
      line: line_offset + edge.line(),
      evidence_ids: [evidence_id],
    })
    i = i + 1
  }
}

///|
/// Whether a config key is syntactically plausible (keeps output tables safe).
fn fact_config_key_ok(key : String) -> Bool {
  if key.length() == 0 || key.length() > 80 {
    return false
  }
  for c in key {
    let code = c.to_int()
    let ok = (code >= 65 && code <= 90) ||
      (code >= 97 && code <= 122) ||
      (code >= 48 && code <= 57) ||
      code == 95 ||
      code == 45 ||
      code == 46 ||
      code == 35
    if !ok {
      return false
    }
  }
  true
}

///|
/// Strip matching quotes and trailing JSON commas from a config value.
fn fact_clean_config_value(raw : String) -> String {
  let mut value = raw.trim().to_owned()
  while value.length() > 0 && value.at(value.length() - 1).to_int() == 44 {
    value = value[0:value.length() - 1].trim().to_owned()
  }
  if value.length() >= 2 {
    let first = value.at(0).to_int()
    let last = value.at(value.length() - 1).to_int()
    if (first == 34 && last == 34) || (first == 39 && last == 39) {
      value = value[1:value.length() - 1].trim().to_owned()
    }
  }
  fact_flatten(value, 120)
}

///|
/// Extract config key/value facts from one config/manifest evidence item.
fn fact_extract_config(
  path : String,
  item : @context.EvidenceItem,
  offset : Int32,
  evidence_id : String,
  out : Array[FactConfigKey],
) -> Unit {
  let line_offset = if offset > 0 { offset - 1 } else { 0 }
  let lines = item.text().split("\n").collect()
  let mut i = 0
  while i < lines.length() && out.length() < 240 {
    let raw = lines[i]
    let line = raw.trim().to_owned()
    let mut skip = line.length() == 0 ||
      line.has_prefix("#") ||
      line.has_prefix("//") ||
      line.has_prefix(";") ||
      line.has_prefix("<!--") ||
      line.has_prefix("[") ||
      line.has_prefix("]")
    if !skip {
      let mut sep = -1
      let mut j = 0
      while j < line.length() {
        let code = line.at(j).to_int()
        if (code == 61 || code == 58) && sep < 0 {
          sep = j
          break
        }
        j = j + 1
      }
      if sep <= 0 {
        skip = true
      } else {
        let mut key = line[0:sep].trim().to_owned()
        let value_raw = line[sep + 1:line.length()].trim().to_owned()
        if key.length() >= 2 {
          let first = key.at(0).to_int()
          let last = key.at(key.length() - 1).to_int()
          if (first == 34 && last == 34) || (first == 39 && last == 39) {
            key = key[1:key.length() - 1].trim().to_owned()
          }
        }
        if !fact_config_key_ok(key) {
          skip = true
        } else {
          let value = fact_clean_config_value(value_raw)
          if value.length() == 0 ||
            value == "{" ||
            value == "[" ||
            value == "}" ||
            value == "]" {
            skip = true
          } else {
            let lower_line = line.to_lower()
            let lower_key = key.to_lower()
            let is_default = lower_key.contains("default") ||
              lower_line.contains("default") ||
              value.contains("默认")
            out.push(FactConfigKey::{
              path,
              key,
              value,
              line: line_offset + i + 1,
              is_default,
              evidence_ids: [evidence_id],
            })
          }
        }
      }
    }
    let _ = skip
    i = i + 1
  }
}
