// Deterministic symbol/reference extraction and reference graph (ADR-014).
//
// Pure functions only: no filesystem, network, clock, environment or random
// source is consulted. Extraction works on a small, line-oriented syntax
// subset for MoonBit and JavaScript/TypeScript; unsupported languages degrade
// with a fixed warning category instead of inventing symbols or edges. No
// warning or edge echoes source text.

///|
/// Kind of a top-level or contained symbol declaration.
#derive(Eq, Debug)
pub(all) enum SymbolKind {
  /// Function or method declaration.
  Function
  /// Struct, enum, type alias, class, interface or TS type declaration.
  Type
  /// Top-level or class-level `let` / `const` / `var` binding.
  Value
  /// `impl` container declaration (also acts as the container of its `fn`s).
  Impl
  /// MoonBit `test "..."` block.
  Test
}

///|
/// Stable lowercase token of the symbol kind.
pub fn SymbolKind::to_string(self : SymbolKind) -> String {
  match self {
    Function => "function"
    Type => "type"
    Value => "value"
    Impl => "impl"
    Test => "test"
  }
}

///|
/// Kind of an import reference edge.
#derive(Eq, Debug)
pub(all) enum ReferenceEdgeKind {
  /// Static `import` (JS/TS `import ... from` or MoonBit `import { ... }`).
  Import
  /// CommonJS `require("...")` call.
  Require
}

///|
/// Stable lowercase token of the reference edge kind.
pub fn ReferenceEdgeKind::to_string(self : ReferenceEdgeKind) -> String {
  match self {
    Import => "import"
    Require => "require"
  }
}

///|
/// One extracted symbol declaration with 1-based closed line range.
///
/// `container` is `None` for top-level declarations and `Some(name)` for
/// declarations inside an `impl` or class body. `end_line` is the line before
/// the next declaration at the same or an outer scope, or the last line of the
/// file when no such declaration exists.
#derive(Eq, Debug)
pub struct SymbolEntry {
  name : String
  kind : SymbolKind
  path : String
  start_line : Int32
  end_line : Int32
  container : String?
}

///|
/// The declaration name.
pub fn SymbolEntry::name(self : SymbolEntry) -> String {
  self.name
}

///|
/// The declaration kind.
pub fn SymbolEntry::kind(self : SymbolEntry) -> SymbolKind {
  self.kind
}

///|
/// Repository-relative path of the declaring file.
pub fn SymbolEntry::path(self : SymbolEntry) -> String {
  self.path
}

///|
/// 1-based first line of the declaration.
pub fn SymbolEntry::start_line(self : SymbolEntry) -> Int32 {
  self.start_line
}

///|
/// 1-based last line of the declaration.
pub fn SymbolEntry::end_line(self : SymbolEntry) -> Int32 {
  self.end_line
}

///|
/// Enclosing class/`impl` name, or `None` for a top-level declaration.
pub fn SymbolEntry::container(self : SymbolEntry) -> String? {
  self.container
}

///|
/// One extracted import reference directive.
///
/// `to_path` is the resolved repository path (the target file for JS/TS or the
/// matched repository directory for MoonBit). It is `None` when the specifier
/// could not be resolved unambiguously against the known repository paths; an
/// unresolved directive never carries a fabricated target.
#derive(Eq, Debug)
pub struct ReferenceEdge {
  from_path : String
  specifier : String
  to_path : String?
  kind : ReferenceEdgeKind
  line : Int32
}

///|
/// Path of the importing file.
pub fn ReferenceEdge::from_path(self : ReferenceEdge) -> String {
  self.from_path
}

///|
/// Raw import/require specifier as written in source.
pub fn ReferenceEdge::specifier(self : ReferenceEdge) -> String {
  self.specifier
}

///|
/// Resolved repository target path, or `None` when unresolved.
pub fn ReferenceEdge::to_path(self : ReferenceEdge) -> String? {
  self.to_path
}

///|
/// Import or require origin.
pub fn ReferenceEdge::kind(self : ReferenceEdge) -> ReferenceEdgeKind {
  self.kind
}

///|
/// 1-based line of the import/require directive.
pub fn ReferenceEdge::line(self : ReferenceEdge) -> Int32 {
  self.line
}

///|
/// One file handed to `build_symbol_graph`.
#derive(Eq, Debug)
pub struct SymbolFile {
  path : String
  language : String
  text : String
}

///|
/// Construct one symbol-graph input file. Empty text is valid and produces no
/// symbols; the path and language are kept verbatim for deterministic output.
pub fn SymbolFile::make(
  path : String,
  language : String,
  text : String,
) -> SymbolFile {
  SymbolFile::{ path, language, text, }
}

///|
/// Repository-relative path of the file.
pub fn SymbolFile::path(self : SymbolFile) -> String {
  self.path
}

///|
/// Language tag supplied by the caller.
pub fn SymbolFile::language(self : SymbolFile) -> String {
  self.language
}

///|
/// File text.
pub fn SymbolFile::text(self : SymbolFile) -> String {
  self.text
}

///|
/// Deterministic symbol/reference graph over a set of files.
///
/// `files_total` counts every input file; `files_parsed` counts the files whose
/// language is supported (MoonBit or JS/TS). Unsupported languages are
/// degraded with a `symbol-extract:unsupported:<language>` warning. Resolved
/// reference edges are kept separate from unresolved imports, which only count
/// toward `unresolved_import_count` and the aggregate
/// `symbol-extract:unresolved-imports:<n>` warning; no fabricated target is
/// ever stored.
#derive(Eq, Debug)
pub struct SymbolGraph {
  files_total : Int32
  files_parsed : Int32
  /// Paths of files whose language was supported and parsed (sorted unique).
  parsed_paths : Array[String]
  symbols : Array[SymbolEntry]
  reference_edges : Array[ReferenceEdge]
  unresolved_imports : Array[ReferenceEdge]
  warnings : Array[String]
}

///|
/// Total number of input files.
pub fn SymbolGraph::files_total(self : SymbolGraph) -> Int32 {
  self.files_total
}

///|
/// Number of files with a supported language that were parsed.
pub fn SymbolGraph::files_parsed(self : SymbolGraph) -> Int32 {
  self.files_parsed
}

///|
/// Paths of files whose language was supported and parsed, sorted and
/// de-duplicated. Used for the independent graph-analysis coverage metric
/// (`graph_analyzed / eligible`).
pub fn SymbolGraph::parsed_paths(self : SymbolGraph) -> Array[String] {
  self.parsed_paths.copy()
}

///|
/// Extracted symbols sorted by (path, start line, end line, name, kind).
pub fn SymbolGraph::symbols(self : SymbolGraph) -> Array[SymbolEntry] {
  self.symbols.copy()
}

///|
/// Number of extracted symbols.
pub fn SymbolGraph::symbol_count(self : SymbolGraph) -> Int32 {
  self.symbols.length()
}

///|
/// Resolved reference edges sorted by (from path, line, specifier, kind).
pub fn SymbolGraph::reference_edges(self : SymbolGraph) -> Array[ReferenceEdge] {
  self.reference_edges.copy()
}

///|
/// Number of resolved reference edges.
pub fn SymbolGraph::reference_edge_count(self : SymbolGraph) -> Int32 {
  self.reference_edges.length()
}

///|
/// Unresolved import directives sorted by (from path, line, specifier, kind).
pub fn SymbolGraph::unresolved_imports(
  self : SymbolGraph,
) -> Array[ReferenceEdge] {
  self.unresolved_imports.copy()
}

///|
/// Number of unresolved import directives.
pub fn SymbolGraph::unresolved_import_count(self : SymbolGraph) -> Int32 {
  self.unresolved_imports.length()
}

///|
/// Deterministic, de-duplicated, sorted warning tags
/// (`symbol-extract:unsupported:<language>` and
/// `symbol-extract:unresolved-imports:<n>`). Tags never contain source text.
pub fn SymbolGraph::warnings(self : SymbolGraph) -> Array[String] {
  self.warnings.copy()
}

///|
/// Extract symbols and import/require directives from one file.
///
/// Supported languages are MoonBit (`moonbit`) and JavaScript/TypeScript
/// (`javascript`, `js`, `typescript`, `ts`, case-insensitive). An unsupported
/// language returns empty arrays plus
/// `symbol-extract:unsupported:<normalized-language>`.
///
/// `known_paths`, when provided, is the repository file list used to resolve
/// MoonBit module directory imports and relative JS/TS imports. Without it,
/// imports are reported with `to_path = None` and counted in the
/// `symbol-extract:unresolved-imports:<n>` warning. Extraction never panics
/// and never echoes source text in warnings.
pub fn extract_symbols(
  path : String,
  language : String,
  text : String,
  known_paths? : Array[String],
) -> (Array[SymbolEntry], Array[ReferenceEdge], Array[String]) {
  let paths = match known_paths {
    Some(values) => values
    None => []
  }
  let path_index = sg_path_index(paths)
  let lang = sg_normalize_language(language)
  let family = sg_language_family(lang)
  let warnings : Array[String] = []
  let entries : Array[SymbolEntry] = []
  let edges : Array[ReferenceEdge] = []
  match family {
    None => {
      let label = if lang.length() == 0 { "unknown" } else { lang }
      warnings.push("symbol-extract:unsupported:" + label)
      (entries, edges, warnings)
    }
    Some(kind) => {
      let lines = split_lines(text)
      let (raw_symbols, raw_refs) = if kind == "moonbit" {
        sg_extract_moonbit(lines)
      } else {
        sg_extract_js(lines)
      }
      let finalized = sg_finalize_symbols(path, raw_symbols, lines.length())
      for entry in finalized {
        entries.push(entry)
      }
      let (all_edges, unresolved) = sg_resolve_refs(
        path, kind, raw_refs, path_index,
      )
      let mut unresolved_count = 0
      for edge in all_edges {
        edges.push(edge)
        match edge.to_path {
          None => unresolved_count = unresolved_count + 1
          Some(_) => ()
        }
      }
      let _ = unresolved
      if unresolved_count > 0 {
        warnings.push(
          "symbol-extract:unresolved-imports:" + unresolved_count.to_string(),
        )
      }
      (entries, edges, warnings)
    }
  }
}

///|
/// Build a deterministic symbol/reference graph over multiple files.
///
/// Files are sorted by path; symbols and edges are sorted by stable keys; a
/// duplicate path does not depend on input order. Unsupported languages and
/// unresolved imports produce fixed warning tags. Unresolved imports never
/// become reference edges with a fabricated target.
pub fn build_symbol_graph(files : Array[SymbolFile]) -> SymbolGraph {
  let sorted = files.copy()
  sorted.sort_by(fn(a, b) {
    let by_path = a.path.lexical_compare(b.path)
    if by_path != 0 {
      by_path
    } else {
      let by_lang = a.language.lexical_compare(b.language)
      if by_lang != 0 {
        by_lang
      } else {
        a.text.lexical_compare(b.text)
      }
    }
  })
  let known_paths : Array[String] = []
  let known_set : @hashmap.HashMap[String, Unit] = @hashmap.HashMap([])
  for file in sorted {
    if file.path.length() > 0 && !known_set.contains(file.path) {
      known_set.set(file.path, ())
      known_paths.push(file.path)
    }
  }
  let parsed_paths = sg_path_index(known_paths)
  let symbols : Array[SymbolEntry] = []
  let resolved_edges : Array[ReferenceEdge] = []
  let unresolved_edges : Array[ReferenceEdge] = []
  let warnings : Array[String] = []
  let parsed_file_paths : Array[String] = []
  let mut files_parsed = 0
  for file in sorted {
    let lang = sg_normalize_language(file.language)
    match sg_language_family(lang) {
      None => {
        let label = if lang.length() == 0 { "unknown" } else { lang }
        warnings.push("symbol-extract:unsupported:" + label)
      }
      Some(kind) => {
        files_parsed = files_parsed + 1
        let last_parsed = parsed_file_paths.length() - 1
        if last_parsed < 0 || parsed_file_paths[last_parsed] != file.path {
          parsed_file_paths.push(file.path)
        }
        let lines = split_lines(file.text)
        let (raw_symbols, raw_refs) = if kind == "moonbit" {
          sg_extract_moonbit(lines)
        } else {
          sg_extract_js(lines)
        }
        for entry in sg_finalize_symbols(file.path, raw_symbols, lines.length()) {
          symbols.push(entry)
        }
        let (all_edges, _) = sg_resolve_refs(
          file.path,
          kind,
          raw_refs,
          parsed_paths,
        )
        // (the index is prebuilt once; resolution is O(depth), not
        // O(known_paths) per file)
        for edge in all_edges {
          match edge.to_path {
            Some(_) => resolved_edges.push(edge)
            None => unresolved_edges.push(edge)
          }
        }
      }
    }
  }
  symbols.sort_by(fn(a, b) {
    let by_path = a.path.lexical_compare(b.path)
    if by_path != 0 {
      by_path
    } else if a.start_line != b.start_line {
      if a.start_line < b.start_line {
        -1
      } else {
        1
      }
    } else if a.end_line != b.end_line {
      if a.end_line < b.end_line {
        -1
      } else {
        1
      }
    } else {
      let by_name = a.name.lexical_compare(b.name)
      if by_name != 0 {
        by_name
      } else {
        a.kind.to_string().lexical_compare(b.kind.to_string())
      }
    }
  })
  let resolved_sorted = sg_sort_edges(resolved_edges)
  let unresolved_sorted = sg_sort_edges(unresolved_edges)
  if unresolved_sorted.length() > 0 {
    warnings.push(
      "symbol-extract:unresolved-imports:" +
      unresolved_sorted.length().to_string(),
    )
  }
  let sorted_warnings = sg_sort_dedupe_strings(warnings)
  SymbolGraph::{
    files_total: sorted.length(),
    files_parsed,
    parsed_paths: parsed_file_paths,
    symbols,
    reference_edges: resolved_sorted,
    unresolved_imports: unresolved_sorted,
    warnings: sorted_warnings,
  }
}

///|
/// Build a symbol graph by reconstructing file text from chunks, grouping by
/// path in deterministic (path, start line) order. Callers with chunks already
/// available (generate/update) reuse this instead of re-reading files.
pub fn build_symbol_graph_from_chunks(chunks : Array[Chunk]) -> SymbolGraph {
  let sorted = chunks.copy()
  sorted.sort_by(fn(a, b) {
    let by_path = a.path.lexical_compare(b.path)
    if by_path != 0 {
      by_path
    } else if a.start_line != b.start_line {
      if a.start_line < b.start_line {
        -1
      } else {
        1
      }
    } else {
      0
    }
  })
  let files : Array[SymbolFile] = []
  let mut i = 0
  while i < sorted.length() {
    let path = sorted[i].path()
    let language = sorted[i].language()
    let buf = StringBuilder()
    let mut first = true
    while i < sorted.length() && sorted[i].path() == path {
      if !first {
        buf.write_string("\n")
      }
      first = false
      buf.write_string(sorted[i].text())
      i = i + 1
    }
    files.push(SymbolFile::make(path, language, buf.to_string()))
  }
  build_symbol_graph(files)
}

// ---------------------------------------------------------------------------
// Internal raw extraction records
// ---------------------------------------------------------------------------

///|
priv struct SgRawSymbol {
  name : String
  kind : SymbolKind
  start_line : Int32
  scope_depth : Int32
  container : String?
}

///|
priv struct SgRawRef {
  specifier : String
  kind : ReferenceEdgeKind
  line : Int32
}

///|
fn sg_sort_edges(edges : Array[ReferenceEdge]) -> Array[ReferenceEdge] {
  edges.sort_by(fn(a, b) {
    let by_path = a.from_path.lexical_compare(b.from_path)
    if by_path != 0 {
      by_path
    } else if a.line != b.line {
      if a.line < b.line {
        -1
      } else {
        1
      }
    } else {
      let by_spec = a.specifier.lexical_compare(b.specifier)
      if by_spec != 0 {
        by_spec
      } else {
        a.kind.to_string().lexical_compare(b.kind.to_string())
      }
    }
  })
  edges
}

///|
fn sg_normalize_language(language : String) -> String {
  retrieval_lower(language.trim().to_owned()).trim().to_owned()
}

///|
fn sg_language_family(lang : String) -> String? {
  if lang == "moonbit" {
    Some("moonbit")
  } else if lang == "javascript" ||
    lang == "js" ||
    lang == "typescript" ||
    lang == "ts" {
    Some("js")
  } else {
    None
  }
}

///|
fn sg_sort_dedupe_strings(items : Array[String]) -> Array[String] {
  let sorted = items.copy()
  sorted.sort_by(fn(a, b) { a.lexical_compare(b) })
  let unique : Array[String] = []
  for item in sorted {
    let last = unique.length() - 1
    if last < 0 || unique[last] != item {
      unique.push(item)
    }
  }
  unique
}

///|
fn sg_is_ident_char(c : Char) -> Bool {
  let code = c.to_int()
  (code >= 48 && code <= 57) ||
  (code >= 65 && code <= 90) ||
  (code >= 97 && code <= 122) ||
  c == '_' ||
  c == '$'
}

///|
fn sg_take_identifier(rest : String) -> String {
  let buf = StringBuilder()
  for c in rest {
    if sg_is_ident_char(c) {
      buf.write_char(c)
    } else {
      break
    }
  }
  buf.to_string()
}

///|
/// `rest` after `keyword` when `line` starts with `keyword` followed by
/// whitespace or end of line; `None` otherwise.
fn sg_prefix_rest(line : String, keyword : String) -> String? {
  if !line.has_prefix(keyword) {
    return None
  }
  if line.length() == keyword.length() {
    return Some("")
  }
  let rest = sg_slice_from(line, keyword.length())
  let chars = rest.to_array()
  if chars.length() == 0 {
    Some("")
  } else if chars[0].is_whitespace() {
    Some(rest.trim().to_owned())
  } else {
    None
  }
}

///|
fn sg_slice_from(text : String, start : Int32) -> String {
  text[start:].to_owned()
}

///|
fn sg_keyword_rest(
  line : String,
  keywords : Array[String],
) -> (String, String)? {
  for keyword in keywords {
    match sg_prefix_rest(line, keyword) {
      Some(rest) => return Some((keyword, rest))
      None => ()
    }
  }
  None
}

///|
fn sg_keyword_line(line : String, word : String) -> Bool {
  if !line.has_prefix(word) {
    return false
  }
  if line.length() == word.length() {
    return true
  }
  let next = sg_slice_from(line, word.length()).to_array()[0]
  next.is_whitespace() ||
  next == '"' ||
  next == '\'' ||
  next == '{' ||
  next == '*'
}

///|
fn sg_matches_at(chars : Array[Char], start : Int32, word : String) -> Bool {
  let w = word.to_array()
  if start + w.length() > chars.length() {
    return false
  }
  let mut k = 0
  while k < w.length() {
    if chars[start + k] != w[k] {
      return false
    }
    k = k + 1
  }
  true
}

///|
/// Strip `//` line comments and `/* ... */` block comments while preserving
/// string literal contents (so import specifiers and test names survive).
fn sg_strip_comments(lines : Array[String]) -> Array[String] {
  let out : Array[String] = []
  let mut in_block = false
  for raw in lines {
    let chars = raw.to_array()
    let buf = StringBuilder()
    let mut i = 0
    let mut quote : Char? = None
    let mut line_ended = false
    while i < chars.length() && !line_ended {
      let c = chars[i]
      if in_block {
        if c == '*' && i + 1 < chars.length() && chars[i + 1] == '/' {
          in_block = false
          i = i + 2
        } else {
          i = i + 1
        }
      } else {
        match quote {
          Some(q) =>
            if c == '\\' && i + 1 < chars.length() {
              buf.write_char(c)
              buf.write_char(chars[i + 1])
              i = i + 2
            } else {
              buf.write_char(c)
              i = i + 1
              if c == q {
                quote = None
              }
            }
          None =>
            if c == '/' && i + 1 < chars.length() && chars[i + 1] == '/' {
              line_ended = true
            } else if c == '/' && i + 1 < chars.length() && chars[i + 1] == '*' {
              in_block = true
              i = i + 2
            } else {
              if c == '"' || c == '\'' || c == '`' {
                quote = Some(c)
              }
              buf.write_char(c)
              i = i + 1
            }
        }
      }
    }
    out.push(buf.to_string())
  }
  out
}

///|
/// Net `{` minus `}` count outside string literals.
fn sg_brace_delta(line : String) -> Int32 {
  let chars = line.to_array()
  let mut delta = 0
  let mut i = 0
  while i < chars.length() {
    let c = chars[i]
    if c == '"' || c == '\'' || c == '`' {
      let q = c
      i = i + 1
      while i < chars.length() {
        if chars[i] == '\\' && i + 1 < chars.length() {
          i = i + 2
        } else if chars[i] == q {
          i = i + 1
          break
        } else {
          i = i + 1
        }
      }
    } else if c == '{' {
      delta = delta + 1
      i = i + 1
    } else if c == '}' {
      delta = delta - 1
      i = i + 1
    } else {
      i = i + 1
    }
  }
  delta
}

///|
/// Quoted string literals (single or double quote) on one line, unescaped
/// minimally; backticks are not treated as specifiers.
fn sg_quoted_strings(line : String) -> Array[String] {
  let chars = line.to_array()
  let out : Array[String] = []
  let mut i = 0
  while i < chars.length() {
    let c = chars[i]
    if c == '"' || c == '\'' {
      let quote = c
      let buf = StringBuilder()
      i = i + 1
      while i < chars.length() {
        let ch = chars[i]
        if ch == '\\' && i + 1 < chars.length() {
          buf.write_char(chars[i + 1])
          i = i + 2
        } else if ch == quote {
          i = i + 1
          break
        } else {
          buf.write_char(ch)
          i = i + 1
        }
      }
      out.push(buf.to_string())
    } else {
      i = i + 1
    }
  }
  out
}

///|
/// Extract `require("spec")` specifiers found outside string literals.
fn sg_require_specs(line : String) -> Array[String] {
  let chars = line.to_array()
  let n = chars.length()
  let out : Array[String] = []
  let mut i = 0
  while i < n {
    let c = chars[i]
    if c == '"' || c == '\'' || c == '`' {
      let q = c
      i = i + 1
      while i < n {
        if chars[i] == '\\' && i + 1 < n {
          i = i + 2
        } else if chars[i] == q {
          i = i + 1
          break
        } else {
          i = i + 1
        }
      }
    } else if c == 'r' &&
      i + 7 <= n &&
      sg_matches_at(chars, i, "require") &&
      (i == 0 || (!sg_is_ident_char(chars[i - 1]) && chars[i - 1] != '.')) &&
      (i + 7 >= n || !sg_is_ident_char(chars[i + 7])) {
      let mut j = i + 7
      while j < n && chars[j].is_whitespace() {
        j = j + 1
      }
      if j < n && chars[j] == '(' {
        j = j + 1
        while j < n && chars[j].is_whitespace() {
          j = j + 1
        }
        if j < n && (chars[j] == '"' || chars[j] == '\'') {
          let q = chars[j]
          let buf = StringBuilder()
          j = j + 1
          let mut closed = false
          while j < n {
            if chars[j] == '\\' && j + 1 < n {
              buf.write_char(chars[j + 1])
              j = j + 2
            } else if chars[j] == q {
              j = j + 1
              closed = true
              break
            } else {
              buf.write_char(chars[j])
              j = j + 1
            }
          }
          if closed {
            out.push(buf.to_string())
            i = j
            continue
          }
        }
      }
      i = i + 7
    } else {
      i = i + 1
    }
  }
  out
}

///|
fn sg_extract_moonbit(
  lines : Array[String],
) -> (Array[SgRawSymbol], Array[SgRawRef]) {
  let cleaned = sg_strip_comments(lines)
  let symbols : Array[SgRawSymbol] = []
  let refs : Array[SgRawRef] = []
  let fn_keywords : Array[String] = ["pub(all) fn", "pub fn", "priv fn", "fn"]
  let struct_keywords : Array[String] = [
    "pub(all) struct", "pub struct", "struct",
  ]
  let enum_keywords : Array[String] = ["pub(all) enum", "pub enum", "enum"]
  let type_keywords : Array[String] = ["pub(all) type", "pub type", "type"]
  let let_keywords : Array[String] = ["pub(all) let", "pub let", "let"]
  let impl_keywords : Array[String] = ["pub impl", "impl"]
  let mut depth = 0
  let containers : Array[(String, Int32)] = []
  let mut in_import = false
  let mut i = 0
  while i < cleaned.length() {
    let line_no = i + 1
    while containers.length() > 0 &&
          containers[containers.length() - 1].1 > depth {
      let _ = containers.pop()
    }
    let trimmed = cleaned[i].trim().to_owned()
    let mut handled_import = false
    if in_import {
      handled_import = true
      for spec in sg_quoted_strings(trimmed) {
        if spec.length() > 0 {
          refs.push(SgRawRef::{ specifier: spec, kind: Import, line: line_no, })
        }
      }
      if trimmed.contains("}") {
        in_import = false
      }
    } else if sg_keyword_line(trimmed, "import") {
      handled_import = true
      let specs = sg_quoted_strings(trimmed)
      for spec in specs {
        if spec.length() > 0 {
          refs.push(SgRawRef::{ specifier: spec, kind: Import, line: line_no, })
        }
      }
      if specs.length() == 0 ||
        (trimmed.contains("{") && !trimmed.contains("}")) {
        in_import = true
      }
    }
    let mut new_container : String? = None
    if !handled_import && trimmed.length() > 0 {
      let container : String? = if containers.length() > 0 &&
        containers[containers.length() - 1].1 == depth {
        Some(containers[containers.length() - 1].0)
      } else {
        None
      }
      if depth == 0 {
        match sg_keyword_rest(trimmed, fn_keywords) {
          Some((_, rest)) =>
            sg_push_named(symbols, rest, Function, line_no, depth, None)
          None => ()
        }
        match sg_keyword_rest(trimmed, struct_keywords) {
          Some((_, rest)) =>
            sg_push_named(symbols, rest, Type, line_no, depth, None)
          None => ()
        }
        match sg_keyword_rest(trimmed, enum_keywords) {
          Some((_, rest)) =>
            sg_push_named(symbols, rest, Type, line_no, depth, None)
          None => ()
        }
        match sg_keyword_rest(trimmed, type_keywords) {
          Some((_, rest)) =>
            sg_push_named(symbols, rest, Type, line_no, depth, None)
          None => ()
        }
        match sg_keyword_rest(trimmed, let_keywords) {
          Some((_, rest)) =>
            sg_push_named(symbols, rest, Value, line_no, depth, None)
          None => ()
        }
        match sg_keyword_rest(trimmed, impl_keywords) {
          Some((_, rest)) => {
            let name = sg_take_identifier(rest)
            if name.length() > 0 {
              symbols.push(SgRawSymbol::{
                name,
                kind: Impl,
                start_line: line_no,
                scope_depth: depth,
                container: None,
              })
              new_container = Some(name)
            }
          }
          None => ()
        }
        match sg_prefix_rest(trimmed, "test") {
          Some(rest) => {
            let strings = sg_quoted_strings(rest)
            if strings.length() > 0 && strings[0].length() > 0 {
              symbols.push(SgRawSymbol::{
                name: strings[0],
                kind: Test,
                start_line: line_no,
                scope_depth: depth,
                container: None,
              })
            }
          }
          None => ()
        }
      } else {
        match container {
          Some(container_name) =>
            match sg_keyword_rest(trimmed, fn_keywords) {
              Some((_, rest)) =>
                sg_push_named(
                  symbols,
                  rest,
                  Function,
                  line_no,
                  depth,
                  Some(container_name),
                )
              None => ()
            }
          None => ()
        }
      }
    }
    let new_depth = depth + sg_brace_delta(cleaned[i])
    match new_container {
      Some(name) => if new_depth > depth { containers.push((name, new_depth)) }
      None => ()
    }
    depth = new_depth
    i = i + 1
  }
  (symbols, refs)
}

///|
fn sg_push_named(
  symbols : Array[SgRawSymbol],
  rest : String,
  kind : SymbolKind,
  line_no : Int32,
  depth : Int32,
  container : String?,
) -> Unit {
  let name = sg_take_identifier(rest)
  if name.length() > 0 {
    symbols.push(SgRawSymbol::{
      name,
      kind,
      start_line: line_no,
      scope_depth: depth,
      container,
    })
  }
}

///|
/// Strip leading JS/TS declaration modifiers (export/default/async/...).
fn sg_strip_js_modifiers(text : String) -> String {
  let modifiers : Array[String] = [
    "export", "default", "async", "abstract", "declare",
  ]
  let mut current = text.trim().to_owned()
  let mut changed = true
  while changed {
    changed = false
    for m in modifiers {
      if !changed {
        match sg_prefix_rest(current, m) {
          Some(rest) =>
            if rest.length() > 0 {
              current = rest
              changed = true
            }
          None => ()
        }
      }
    }
  }
  current
}

///|
/// Strip leading class-member modifiers before detecting a method name.
fn sg_strip_js_member_modifiers(text : String) -> String {
  let modifiers : Array[String] = [
    "public", "private", "protected", "static", "readonly", "override", "abstract",
    "async", "get", "set",
  ]
  let mut current = text.trim().to_owned()
  let mut changed = true
  while changed {
    changed = false
    for m in modifiers {
      if !changed {
        match sg_prefix_rest(current, m) {
          Some(rest) =>
            if rest.length() > 0 {
              current = rest
              changed = true
            }
          None => ()
        }
      }
    }
  }
  current
}

///|
fn sg_js_method_name(trimmed : String) -> String? {
  let mut rest = sg_strip_js_member_modifiers(trimmed)
  if rest.has_prefix("*") {
    rest = rest[1:].trim().to_owned()
  }
  let name = sg_take_identifier(rest)
  if name.length() == 0 {
    return None
  }
  let excluded : Array[String] = [
    "if", "for", "while", "switch", "catch", "return", "new", "else", "do", "try",
    "function", "class",
  ]
  for kw in excluded {
    if name == kw {
      return None
    }
  }
  let after = sg_slice_from(rest, name.length()).to_array()
  let mut i = 0
  while i < after.length() && after[i].is_whitespace() {
    i = i + 1
  }
  if i >= after.length() {
    return None
  }
  let next = after[i]
  if next == '(' {
    return Some(name)
  }
  if next == '<' {
    // Generic method: accept when a `(` follows before the body.
    let mut j = i + 1
    while j < after.length() {
      if after[j] == '(' {
        return Some(name)
      }
      if after[j] == '{' || after[j] == '=' || after[j] == ';' {
        return None
      }
      j = j + 1
    }
  }
  None
}

///|
fn sg_extract_js(
  lines : Array[String],
) -> (Array[SgRawSymbol], Array[SgRawRef]) {
  let cleaned = sg_strip_comments(lines)
  let symbols : Array[SgRawSymbol] = []
  let refs : Array[SgRawRef] = []
  let mut depth = 0
  let containers : Array[(String, Int32)] = []
  let mut pending_import = false
  let mut i = 0
  while i < cleaned.length() {
    let line_no = i + 1
    while containers.length() > 0 &&
          containers[containers.length() - 1].1 > depth {
      let _ = containers.pop()
    }
    let raw_code = cleaned[i]
    let trimmed = raw_code.trim().to_owned()
    for spec in sg_require_specs(raw_code) {
      if spec.length() > 0 {
        refs.push(SgRawRef::{ specifier: spec, kind: Require, line: line_no, })
      }
    }
    let mut handled_import = false
    if pending_import {
      handled_import = true
      let specs = sg_quoted_strings(trimmed)
      if specs.length() > 0 {
        refs.push(SgRawRef::{
          specifier: specs[0],
          kind: Import,
          line: line_no,
        })
        pending_import = false
      } else if trimmed.contains(";") {
        pending_import = false
      }
    } else if sg_keyword_line(trimmed, "import") {
      handled_import = true
      let specs = sg_quoted_strings(trimmed)
      if specs.length() > 0 {
        refs.push(SgRawRef::{
          specifier: specs[0],
          kind: Import,
          line: line_no,
        })
      } else {
        pending_import = true
      }
    }
    let mut new_container : String? = None
    if !handled_import && trimmed.length() > 0 {
      let container : String? = if containers.length() > 0 &&
        containers[containers.length() - 1].1 == depth {
        Some(containers[containers.length() - 1].0)
      } else {
        None
      }
      if depth == 0 {
        let current = sg_strip_js_modifiers(trimmed)
        if current.has_prefix("function*") {
          let r = sg_slice_from(current, 9).trim().to_owned()
          sg_push_named(symbols, r, Function, line_no, depth, None)
        } else {
          match sg_prefix_rest(current, "function") {
            Some(rest) => {
              let mut r = rest
              if r.has_prefix("*") {
                r = sg_slice_from(r, 1).trim().to_owned()
              }
              sg_push_named(symbols, r, Function, line_no, depth, None)
            }
            None => ()
          }
        }
        match sg_prefix_rest(current, "class") {
          Some(rest) => {
            let name = sg_take_identifier(rest)
            if name.length() > 0 {
              symbols.push(SgRawSymbol::{
                name,
                kind: Type,
                start_line: line_no,
                scope_depth: depth,
                container: None,
              })
              new_container = Some(name)
            }
          }
          None => ()
        }
        match sg_prefix_rest(current, "interface") {
          Some(rest) => sg_push_named(symbols, rest, Type, line_no, depth, None)
          None => ()
        }
        match sg_prefix_rest(current, "type") {
          Some(rest) => sg_push_named(symbols, rest, Type, line_no, depth, None)
          None => ()
        }
        match sg_prefix_rest(current, "enum") {
          Some(rest) => sg_push_named(symbols, rest, Type, line_no, depth, None)
          None => ()
        }
        match sg_prefix_rest(current, "const") {
          Some(rest) =>
            sg_push_named(symbols, rest, Value, line_no, depth, None)
          None => ()
        }
        match sg_prefix_rest(current, "let") {
          Some(rest) =>
            sg_push_named(symbols, rest, Value, line_no, depth, None)
          None => ()
        }
        match sg_prefix_rest(current, "var") {
          Some(rest) =>
            sg_push_named(symbols, rest, Value, line_no, depth, None)
          None => ()
        }
      } else {
        match container {
          Some(container_name) =>
            match sg_js_method_name(trimmed) {
              Some(name) =>
                symbols.push(SgRawSymbol::{
                  name,
                  kind: Function,
                  start_line: line_no,
                  scope_depth: depth,
                  container: Some(container_name),
                })
              None => ()
            }
          None => ()
        }
      }
    }
    let new_depth = depth + sg_brace_delta(raw_code)
    match new_container {
      Some(name) => if new_depth > depth { containers.push((name, new_depth)) }
      None => ()
    }
    depth = new_depth
    i = i + 1
  }
  (symbols, refs)
}

///|
fn sg_finalize_symbols(
  path : String,
  raw : Array[SgRawSymbol],
  line_count : Int32,
) -> Array[SymbolEntry] {
  let out : Array[SymbolEntry] = []
  let mut i = 0
  while i < raw.length() {
    let current = raw[i]
    let mut end_line = line_count
    let mut j = i + 1
    while j < raw.length() {
      if raw[j].scope_depth <= current.scope_depth {
        end_line = raw[j].start_line - 1
        break
      }
      j = j + 1
    }
    if end_line < current.start_line {
      end_line = current.start_line
    }
    out.push(SymbolEntry::{
      name: current.name,
      kind: current.kind,
      path,
      start_line: current.start_line,
      end_line,
      container: current.container,
    })
    i = i + 1
  }
  out
}

///|
/// Prebuilt path index shared by all files in one symbol-graph build. Avoids
/// recomputing directories and scanning `known_paths` per file/import.
priv struct SgPathIndex {
  files : Array[String]
  file_set : @hashmap.HashMap[String, Unit]
  dirs : Array[String]
}

///|
fn sg_path_index(known_paths : Array[String]) -> SgPathIndex {
  let file_set : @hashmap.HashMap[String, Unit] = @hashmap.HashMap([])
  for path in known_paths {
    if path.length() > 0 {
      file_set.set(path, ())
    }
  }
  let dirs = sg_directories(known_paths)
  SgPathIndex::{ files: known_paths, file_set, dirs, }
}

///|
fn sg_resolve_refs(
  from_path : String,
  family : String,
  raw_refs : Array[SgRawRef],
  path_index : SgPathIndex,
) -> (Array[ReferenceEdge], Int32) {
  let edges : Array[ReferenceEdge] = []
  let mut unresolved : Int32 = 0
  for raw in raw_refs {
    let spec = raw.specifier.trim().to_owned()
    if spec.length() == 0 {
      continue
    }
    let target = if family == "moonbit" {
      sg_resolve_moonbit_specifier(
        spec,
        path_index.files,
        path_index.file_set,
        path_index.dirs,
      )
    } else {
      sg_resolve_js_specifier(from_path, spec, path_index.file_set)
    }
    match target {
      None => unresolved = unresolved + 1
      Some(_) => ()
    }
    edges.push(ReferenceEdge::{
      from_path,
      specifier: spec,
      to_path: target,
      kind: raw.kind,
      line: raw.line,
    })
  }
  (edges, unresolved)
}

///|
fn sg_directories(paths : Array[String]) -> Array[String] {
  let dirs : Array[String] = []
  let seen : @hashmap.HashMap[String, Unit] = @hashmap.HashMap([])
  for path in paths {
    let chars = path.to_array()
    let mut i = 0
    while i < chars.length() {
      if chars[i] == '/' {
        let dir = path[:i].to_owned()
        if dir.length() > 0 && !seen.contains(dir) {
          seen.set(dir, ())
          dirs.push(dir)
        }
      }
      i = i + 1
    }
  }
  dirs.sort_by(fn(a, b) { a.lexical_compare(b) })
  dirs
}

///|
fn sg_resolve_moonbit_specifier(
  spec : String,
  known_files : Array[String],
  file_set : @hashmap.HashMap[String, Unit],
  known_dirs : Array[String],
) -> String? {
  let _ = known_files
  if file_set.contains(spec) {
    return Some(spec)
  }
  let matches : Array[String] = []
  for dir in known_dirs {
    if spec == dir || spec.has_suffix("/" + dir) {
      matches.push(dir)
    }
  }
  if matches.length() == 1 {
    Some(matches[0])
  } else {
    None
  }
}

///|
fn sg_resolve_js_specifier(
  from_path : String,
  spec : String,
  file_set : @hashmap.HashMap[String, Unit],
) -> String? {
  let relative = spec == "." ||
    spec == ".." ||
    spec.has_prefix("./") ||
    spec.has_prefix("../")
  if !relative {
    return None
  }
  let normalized = match sg_normalize_relative(from_path, spec) {
    Some(value) => value
    None => return None
  }
  let candidates : Array[String] = [normalized]
  if normalized.has_suffix(".js") {
    let prefix = normalized[:normalized.length() - 3].to_owned()
    candidates.push(prefix + ".ts")
    candidates.push(prefix + ".tsx")
  }
  if normalized.has_suffix(".mjs") {
    let prefix = normalized[:normalized.length() - 4].to_owned()
    candidates.push(prefix + ".mts")
  }
  if normalized.has_suffix(".cjs") {
    let prefix = normalized[:normalized.length() - 4].to_owned()
    candidates.push(prefix + ".cts")
  }
  let exts : Array[String] = [
    ".ts", ".tsx", ".js", ".jsx", ".mjs", ".cjs", ".mts", ".cts",
  ]
  for ext in exts {
    candidates.push(normalized + ext)
  }
  for ext in exts {
    candidates.push(normalized + "/index" + ext)
  }
  for candidate in candidates {
    if file_set.contains(candidate) {
      return Some(candidate)
    }
  }
  None
}

///|
fn sg_normalize_relative(from_path : String, spec : String) -> String? {
  let stack : Array[String] = []
  let from_chars = from_path.to_array()
  let mut last_slash = -1
  let mut k = 0
  while k < from_chars.length() {
    if from_chars[k] == '/' {
      last_slash = k
    }
    k = k + 1
  }
  if last_slash > 0 {
    let base = from_path[:last_slash].to_owned()
    for seg in base.split("/") {
      let s = seg.to_owned()
      if s.length() > 0 {
        stack.push(s)
      }
    }
  }
  for seg in spec.split("/") {
    let s = seg.to_owned()
    if s.length() == 0 || s == "." {
      continue
    }
    if s == ".." {
      if stack.length() == 0 {
        return None
      }
      let _ = stack.pop()
    } else {
      stack.push(s)
    }
  }
  if stack.length() == 0 {
    return None
  }
  let buf = StringBuilder()
  let mut first = true
  for part in stack {
    if !first {
      buf.write_string("/")
    }
    first = false
    buf.write_string(part)
  }
  Some(buf.to_string())
}
