// Deterministic symbol/reference extraction and reference graph (ADR-014).
//
// Pure functions only: no filesystem, network, clock, environment or random
// source is consulted. Extraction works on a small, line-oriented syntax
// subset for MoonBit, JavaScript/TypeScript, Go, Python, Java and Vue SFC
// `<script>` blocks (ADR-051/053);
// unsupported languages degrade with a fixed warning category instead of
// inventing symbols or edges. No warning or edge echoes source text.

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
/// language is supported (MoonBit, JS/TS, Go, Python, Java or Vue SFC). Unsupported languages are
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
/// Supported languages are MoonBit (`moonbit`), JavaScript/TypeScript
/// (`javascript`, `js`, `typescript`, `ts`), Go (`go`), Python (`python`),
/// Java (`java`) and Vue SFC (`vue`, only `<script>` / `<script setup>`
/// blocks; ADR-053), all case-insensitive.
/// An unsupported language returns empty arrays plus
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
      let (finalized, raw_refs) = if kind == "moonbit" {
        let (raw_symbols, refs) = sg_extract_moonbit(lines)
        (sg_finalize_symbols(path, raw_symbols, lines.length()), refs)
      } else if kind == "go" {
        sg_extract_go(path, lines)
      } else if kind == "python" {
        sg_extract_python(path, lines)
      } else if kind == "java" {
        sg_extract_java(path, lines)
      } else if kind == "vue" {
        sg_extract_vue(path, lines)
      } else {
        let (raw_symbols, refs) = sg_extract_js(lines)
        (sg_finalize_symbols(path, raw_symbols, lines.length()), refs)
      }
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
        let (finalized, raw_refs) = if kind == "moonbit" {
          let (raw_symbols, refs) = sg_extract_moonbit(lines)
          (sg_finalize_symbols(file.path, raw_symbols, lines.length()), refs)
        } else if kind == "go" {
          sg_extract_go(file.path, lines)
        } else if kind == "python" {
          sg_extract_python(file.path, lines)
        } else if kind == "java" {
          sg_extract_java(file.path, lines)
        } else if kind == "vue" {
          sg_extract_vue(file.path, lines)
        } else {
          let (raw_symbols, refs) = sg_extract_js(lines)
          (sg_finalize_symbols(file.path, raw_symbols, lines.length()), refs)
        }
        for entry in finalized {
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
  let no_extra : Array[SymbolFile] = []
  build_symbol_graph_from_chunks_with_extra_files(chunks, no_extra)
}

///|
/// Build a symbol graph from chunks plus explicit extra files (ADR-057).
///
/// Empty eligible source files produce no chunks, so chunk-only callers cannot
/// represent them. Callers may pass supported-language files with empty text
/// here; they are parsed as a trivially empty symbol set and therefore count
/// as graph-analyzed instead of silently lowering the coverage ratio.
pub fn build_symbol_graph_from_chunks_with_extra_files(
  chunks : Array[Chunk],
  extra_files : Array[SymbolFile],
) -> SymbolGraph {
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
  for file in extra_files {
    files.push(file)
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
  } else if lang == "go" {
    Some("go")
  } else if lang == "python" {
    Some("python")
  } else if lang == "java" {
    Some("java")
  } else if lang == "vue" {
    Some("vue")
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
/// ADR-042/051: whether `language` is handled by the symbol/reference graph
/// extractor (`moonbit`, `go`, `python`, `java`, or JS/TS family labels).
pub fn symbol_graph_language_supported(language : String) -> Bool {
  sg_language_family(sg_normalize_language(language)) is Some(_)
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
  go_dirs : Array[String]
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
  let go_dirs = sg_go_package_dirs(known_paths)
  SgPathIndex::{ files: known_paths, file_set, dirs, go_dirs, }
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
    } else if family == "go" {
      sg_resolve_go_specifier(spec, path_index)
    } else if family == "python" {
      sg_resolve_python_specifier(from_path, spec, path_index)
    } else if family == "java" {
      sg_resolve_java_specifier(spec, path_index)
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
    ".ts", ".tsx", ".js", ".jsx", ".mjs", ".cjs", ".mts", ".cts", ".vue",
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

// ---------------------------------------------------------------------------
// Go subset extractor (ADR-042)
// ---------------------------------------------------------------------------

///|
/// Mask Go comments and literals across lines without shifting line numbers or
/// brace/paren structure. Returns `(code_lines, lit_lines)`: `code_lines` has all
/// comments, strings and rune literals replaced by spaces; `lit_lines` keeps
/// string literals verbatim (for import specifiers) with comments removed.
fn sg_go_mask_lines(lines : Array[String]) -> (Array[String], Array[String]) {
  let code_lines : Array[String] = []
  let lit_lines : Array[String] = []
  // state: 0 = code, 1 = block comment, 2 = raw string literal
  let mut state = 0
  for raw in lines {
    let chars = raw.to_array()
    let code_buf = StringBuilder()
    let lit_buf = StringBuilder()
    let mut i = 0
    while i < chars.length() {
      if state == 1 {
        if chars[i] == '*' && i + 1 < chars.length() && chars[i + 1] == '/' {
          code_buf.write_char(' ')
          code_buf.write_char(' ')
          lit_buf.write_char(' ')
          lit_buf.write_char(' ')
          state = 0
          i = i + 2
        } else {
          code_buf.write_char(' ')
          lit_buf.write_char(' ')
          i = i + 1
        }
      } else if state == 2 {
        if chars[i] == '`' {
          code_buf.write_char(' ')
          lit_buf.write_char('`')
          state = 0
          i = i + 1
        } else {
          code_buf.write_char(' ')
          lit_buf.write_char(chars[i])
          i = i + 1
        }
      } else {
        let c = chars[i]
        if c == '/' && i + 1 < chars.length() && chars[i + 1] == '/' {
          break
        } else if c == '/' && i + 1 < chars.length() && chars[i + 1] == '*' {
          code_buf.write_char(' ')
          code_buf.write_char(' ')
          lit_buf.write_char(' ')
          lit_buf.write_char(' ')
          state = 1
          i = i + 2
        } else if c == '`' {
          code_buf.write_char(' ')
          lit_buf.write_char('`')
          state = 2
          i = i + 1
        } else if c == '"' || c == '\'' {
          let quote = c
          code_buf.write_char(' ')
          lit_buf.write_char(c)
          i = i + 1
          let mut closed = false
          while i < chars.length() && !closed {
            let ch = chars[i]
            if ch == '\\' && i + 1 < chars.length() {
              code_buf.write_char(' ')
              code_buf.write_char(' ')
              lit_buf.write_char(ch)
              lit_buf.write_char(chars[i + 1])
              i = i + 2
            } else if ch == quote {
              code_buf.write_char(' ')
              lit_buf.write_char(ch)
              i = i + 1
              closed = true
            } else {
              code_buf.write_char(' ')
              lit_buf.write_char(ch)
              i = i + 1
            }
          }
        } else {
          code_buf.write_char(c)
          lit_buf.write_char(c)
          i = i + 1
        }
      }
    }
    code_lines.push(code_buf.to_string())
    lit_lines.push(lit_buf.to_string())
  }
  (code_lines, lit_lines)
}

///|
fn sg_paren_delta(line : String) -> Int32 {
  let mut delta : Int32 = 0
  for c in line {
    if c == '(' {
      delta = delta + 1
    } else if c == ')' {
      delta = delta - 1
    }
  }
  delta
}

///|
/// Keyword followed by whitespace, `(`, `{` or end of line; `None` otherwise.
fn sg_go_keyword_rest(line : String, keyword : String) -> String? {
  match sg_prefix_rest(line, keyword) {
    Some(rest) => return Some(rest)
    None => ()
  }
  if line.has_prefix(keyword) {
    let rest = sg_slice_from(line, keyword.length())
    if rest.has_prefix("(") || rest.has_prefix("{") {
      return Some(rest.trim().to_owned())
    }
  }
  None
}

///|
fn sg_go_is_keyword(word : String) -> Bool {
  let keywords : Array[String] = [
    "break", "case", "chan", "const", "continue", "default", "defer", "else", "fallthrough",
    "for", "func", "go", "goto", "if", "import", "interface", "map", "package", "range",
    "return", "select", "struct", "switch", "type", "var",
  ]
  for kw in keywords {
    if kw == word {
      return true
    }
  }
  false
}

///|
fn sg_go_chars_slice(chars : Array[Char], from : Int32, to : Int32) -> String {
  let buf = StringBuilder()
  let mut i = from
  while i < to && i < chars.length() {
    if i >= 0 {
      buf.write_char(chars[i])
    }
    i = i + 1
  }
  buf.to_string()
}

///|
/// Strip leading generic type parameter list `[...]` (if present) after a
/// declaration name and return the trimmed remainder.
fn sg_go_after_type_params(text : String) -> String {
  let t = text.trim().to_owned()
  if !t.has_prefix("[") {
    return t
  }
  let chars = t.to_array()
  let mut depth = 0
  let mut i = 0
  while i < chars.length() {
    if chars[i] == '[' {
      depth = depth + 1
    } else if chars[i] == ']' {
      depth = depth - 1
      if depth == 0 {
        return sg_slice_from(t, i + 1).trim().to_owned()
      }
    }
    i = i + 1
  }
  t
}

///|
/// Receiver type name from inside `( ... )`: strips parameter variable name,
/// leading `*`, and generic type arguments (`Stack[T]` -> `Stack`).
fn sg_go_receiver_name(inner : String) -> String {
  let tokens : Array[String] = []
  let chars = inner.to_array()
  let mut start = -1
  let mut bracket = 0
  let mut i = 0
  while i < chars.length() {
    let c = chars[i]
    if c == '[' {
      bracket = bracket + 1
    } else if c == ']' && bracket > 0 {
      bracket = bracket - 1
    }
    if c.is_whitespace() && bracket == 0 {
      if start >= 0 {
        tokens.push(sg_go_chars_slice(chars, start, i))
        start = -1
      }
    } else if start < 0 {
      start = i
    }
    i = i + 1
  }
  if start >= 0 {
    tokens.push(sg_go_chars_slice(chars, start, chars.length()))
  }
  if tokens.length() == 0 {
    return ""
  }
  let mut token = tokens[tokens.length() - 1]
  while token.has_prefix("*") {
    token = sg_slice_from(token, 1)
  }
  sg_take_identifier(token)
}

///|
/// 1-based line number of the `}` matching the first `{` on `code_lines[start_idx]`
/// at char index `open_char_idx`. Clamps to last line on unbalanced input.
fn sg_go_matching_brace_line(
  code_lines : Array[String],
  start_idx : Int32,
  open_char_idx : Int32,
) -> Int32 {
  let mut bal = 0
  let mut k = start_idx
  while k < code_lines.length() {
    let chars = code_lines[k].to_array()
    let mut j : Int32 = if k == start_idx { open_char_idx } else { 0 }
    while j < chars.length() {
      let c = chars[j]
      if c == '{' {
        bal = bal + 1
      } else if c == '}' {
        bal = bal - 1
        if bal == 0 {
          return k + 1
        }
      }
      j = j + 1
    }
    k = k + 1
  }
  code_lines.length()
}

///|
/// Closing line of a function/method body (line of its closing `}`), or the last
/// signature line for declarations without a body (including interface methods).
fn sg_go_func_body_end(code_lines : Array[String], start_idx : Int32) -> Int32 {
  let mut paren_bal = 0
  let mut seen_paren = false
  let mut k = start_idx
  while k < code_lines.length() {
    let chars = code_lines[k].to_array()
    let mut j = 0
    while j < chars.length() {
      let c = chars[j]
      if c == '(' {
        paren_bal = paren_bal + 1
        seen_paren = true
      } else if c == ')' {
        paren_bal = paren_bal - 1
      } else if c == '{' && seen_paren && paren_bal == 0 {
        return sg_go_matching_brace_line(code_lines, k, j)
      }
      j = j + 1
    }
    let t = code_lines[k].trim().to_owned()
    if seen_paren && paren_bal <= 0 && !t.has_suffix(",") && !t.has_suffix("(") {
      return k + 1
    }
    k = k + 1
  }
  code_lines.length()
}

///|
fn sg_go_line_open_brace(
  code_lines : Array[String],
  idx : Int32,
) -> (Int32, Int32) {
  if idx < 0 || idx >= code_lines.length() {
    return (-1, -1)
  }
  let chars = code_lines[idx].to_array()
  let mut j = 0
  while j < chars.length() {
    if chars[j] == '{' {
      return (idx, j)
    }
    j = j + 1
  }
  (-1, -1)
}

///|
/// Locate opening `{` of a struct/interface type spec, allowing `{` on the next
/// line when the current line ends with `struct` or `interface`.
fn sg_go_type_open_brace(
  code_lines : Array[String],
  line_idx : Int32,
  spec_text : String,
) -> (Int32, Int32) {
  let found = sg_go_line_open_brace(code_lines, line_idx)
  if found.0 >= 0 {
    return found
  }
  let t = spec_text.trim().to_owned()
  if t.has_suffix("struct") || t.has_suffix("interface") || t.has_suffix("=") {
    return sg_go_line_open_brace(code_lines, line_idx + 1)
  }
  (-1, -1)
}

///|
/// Extract interface methods inside `type Name interface { ... }` as `Function`
/// symbols with `container = Some(Name)` and `start_line == end_line` for normal
/// single-line signatures.
fn sg_go_push_interface_methods(
  symbols : Array[SymbolEntry],
  path : String,
  iface_name : String,
  code_lines : Array[String],
  open_idx : Int32,
  end_line : Int32,
) -> Unit {
  let mut i_depth : Int32 = 1
  let mut k : Int32 = open_idx + 1
  while k < end_line - 1 && k < code_lines.length() {
    if i_depth == 1 {
      let t = code_lines[k].trim().to_owned()
      let mname = sg_take_identifier(t)
      if mname.length() > 0 && !sg_go_is_keyword(mname) {
        let after_m = sg_slice_from(t, mname.length()).trim().to_owned()
        if after_m.has_prefix("(") {
          let mut mend = sg_go_func_body_end(code_lines, k)
          if mend > end_line {
            mend = end_line
          }
          symbols.push(SymbolEntry::{
            name: mname,
            kind: Function,
            path,
            start_line: k + 1,
            end_line: mend,
            container: Some(iface_name),
          })
        }
      }
    }
    i_depth = i_depth + sg_brace_delta(code_lines[k])
    if i_depth < 1 {
      i_depth = 1
    }
    k = k + 1
  }
}

///|
/// `spec_text` starts with the declared type name (already stripped of `type`
/// keyword or inside a `type (...)` group). Computes exact closing-brace
/// `end_line` for struct/interface bodies and `line_no` for simple aliases.
fn sg_go_extract_type_spec(
  symbols : Array[SymbolEntry],
  path : String,
  spec_text : String,
  code_lines : Array[String],
  line_idx : Int32,
) -> Unit {
  let line_no = line_idx + 1
  let name = sg_take_identifier(spec_text)
  if name.length() == 0 || sg_go_is_keyword(name) {
    return
  }
  let after_name = sg_go_after_type_params(
    sg_slice_from(spec_text, name.length()),
  )
  if after_name.length() == 0 {
    return
  }
  let (open_idx, open_char) = sg_go_type_open_brace(
    code_lines, line_idx, spec_text,
  )
  let end_line = if open_idx >= 0 {
    sg_go_matching_brace_line(code_lines, open_idx, open_char)
  } else {
    line_no
  }
  symbols.push(SymbolEntry::{
    name,
    kind: Type,
    path,
    start_line: line_no,
    end_line,
    container: None,
  })
  let mut body_head = after_name
  if body_head.has_prefix("=") {
    body_head = sg_slice_from(body_head, 1).trim().to_owned()
  }
  let is_iface = match sg_prefix_rest(body_head, "interface") {
    Some(_) => true
    None => body_head.has_prefix("interface{")
  }
  if is_iface && open_idx >= 0 {
    sg_go_push_interface_methods(
      symbols, path, name, code_lines, open_idx, end_line,
    )
  }
}

///|
/// Extract one `var`/`const` spec (`Name ...` or bare `Name` inside a const
/// block) as a `Value` symbol on its declaration line.
fn sg_go_push_value_spec(
  symbols : Array[SymbolEntry],
  path : String,
  spec_text : String,
  line_no : Int32,
) -> Unit {
  let t = spec_text.trim().to_owned()
  if t.length() == 0 || t.has_prefix(")") {
    return
  }
  let name = sg_take_identifier(t)
  if name.length() == 0 || name == "_" || sg_go_is_keyword(name) {
    return
  }
  symbols.push(SymbolEntry::{
    name,
    kind: Value,
    path,
    start_line: line_no,
    end_line: line_no,
    container: None,
  })
}

///|
/// Extract `func Name(...)` and `func (r *Recv) Method(...)` declarations.
/// Methods map to `Function` with `container = Some(Recv)` (matching MoonBit and
/// JS methods); `Impl` stays reserved for MoonBit `impl` container declarations.
fn sg_go_try_func(
  symbols : Array[SymbolEntry],
  path : String,
  trimmed : String,
  code_lines : Array[String],
  line_idx : Int32,
) -> Unit {
  let line_no = line_idx + 1
  match sg_go_keyword_rest(trimmed, "func") {
    None => ()
    Some(rest) =>
      if rest.has_prefix("(") {
        let chars = rest.to_array()
        let mut pbal = 0
        let mut close_idx = -1
        let mut k = 0
        while k < chars.length() {
          if chars[k] == '(' {
            pbal = pbal + 1
          } else if chars[k] == ')' {
            pbal = pbal - 1
            if pbal == 0 {
              close_idx = k
              break
            }
          }
          k = k + 1
        }
        if close_idx > 0 {
          let inner = sg_go_chars_slice(chars, 1, close_idx)
          let recv = sg_go_receiver_name(inner)
          let after_recv = sg_slice_from(rest, close_idx + 1).trim().to_owned()
          let mname = sg_take_identifier(after_recv)
          if mname.length() > 0 && !sg_go_is_keyword(mname) && recv.length() > 0 {
            let after_mname = sg_slice_from(after_recv, mname.length())
              .trim()
              .to_owned()
            if after_mname.has_prefix("(") {
              let end_line = sg_go_func_body_end(code_lines, line_idx)
              symbols.push(SymbolEntry::{
                name: mname,
                kind: Function,
                path,
                start_line: line_no,
                end_line,
                container: Some(recv),
              })
            }
          }
        }
      } else {
        let fname = sg_take_identifier(rest)
        if fname.length() > 0 && !sg_go_is_keyword(fname) {
          let after_f = sg_go_after_type_params(
            sg_slice_from(rest, fname.length()),
          )
          if after_f.has_prefix("(") {
            let end_line = sg_go_func_body_end(code_lines, line_idx)
            symbols.push(SymbolEntry::{
              name: fname,
              kind: Function,
              path,
              start_line: line_no,
              end_line,
              container: None,
            })
          }
        }
      }
  }
}

///|
/// Go line-oriented subset extractor with exact closing-brace line ranges for
/// functions/methods and struct/interface bodies. Top-level scope is tracked by
/// brace depth over masked code, so function-local `var`/`:=` declarations and
/// struct fields are never emitted as package-level symbols.
fn sg_extract_go(
  path : String,
  lines : Array[String],
) -> (Array[SymbolEntry], Array[SgRawRef]) {
  let (code_lines, lit_lines) = sg_go_mask_lines(lines)
  let symbols : Array[SymbolEntry] = []
  let refs : Array[SgRawRef] = []
  let mut brace_depth : Int32 = 0
  let mut in_group = ""
  let mut group_paren : Int32 = 0
  let mut i : Int32 = 0
  while i < code_lines.length() {
    let line_no = i + 1
    let prev_group = in_group
    let code_line = code_lines[i]
    let lit_trimmed = lit_lines[i].trim().to_owned()
    let trimmed = code_line.trim().to_owned()
    if brace_depth == 0 {
      if prev_group == "import" {
        for spec in sg_quoted_strings(lit_trimmed) {
          if spec.length() > 0 {
            refs.push(SgRawRef::{
              specifier: spec,
              kind: Import,
              line: line_no,
            })
          }
        }
      } else if prev_group == "type" {
        if !trimmed.has_prefix(")") && trimmed.length() > 0 {
          sg_go_extract_type_spec(symbols, path, trimmed, code_lines, i)
        }
      } else if prev_group == "var" || prev_group == "const" {
        if !trimmed.has_prefix(")") {
          sg_go_push_value_spec(symbols, path, trimmed, line_no)
        }
      } else {
        let mut handled = false
        match sg_go_keyword_rest(trimmed, "import") {
          Some(rest) => {
            handled = true
            if rest.has_prefix("(") {
              in_group = "import"
              group_paren = 0
              match sg_go_keyword_rest(lit_trimmed, "import") {
                Some(lit_rest) =>
                  for spec in sg_quoted_strings(sg_slice_from(lit_rest, 1)) {
                    if spec.length() > 0 {
                      refs.push(SgRawRef::{
                        specifier: spec,
                        kind: Import,
                        line: line_no,
                      })
                    }
                  }
                None => ()
              }
            } else {
              for spec in sg_quoted_strings(lit_trimmed) {
                if spec.length() > 0 {
                  refs.push(SgRawRef::{
                    specifier: spec,
                    kind: Import,
                    line: line_no,
                  })
                }
              }
            }
          }
          None => ()
        }
        if !handled {
          match sg_go_keyword_rest(trimmed, "func") {
            Some(_) => {
              handled = true
              sg_go_try_func(symbols, path, trimmed, code_lines, i)
            }
            None => ()
          }
        }
        if !handled {
          match sg_go_keyword_rest(trimmed, "type") {
            Some(rest) => {
              handled = true
              if rest.has_prefix("(") {
                in_group = "type"
                group_paren = 0
                let inline_spec = sg_slice_from(rest, 1).trim().to_owned()
                if inline_spec.length() > 0 && !inline_spec.has_prefix(")") {
                  sg_go_extract_type_spec(
                    symbols, path, inline_spec, code_lines, i,
                  )
                }
              } else {
                sg_go_extract_type_spec(symbols, path, rest, code_lines, i)
              }
            }
            None => ()
          }
        }
        if !handled {
          match sg_go_keyword_rest(trimmed, "var") {
            Some(rest) => {
              handled = true
              if rest.has_prefix("(") {
                in_group = "var"
                group_paren = 0
                sg_go_push_value_spec(
                  symbols,
                  path,
                  sg_slice_from(rest, 1),
                  line_no,
                )
              } else {
                sg_go_push_value_spec(symbols, path, rest, line_no)
              }
            }
            None => ()
          }
        }
        if !handled {
          match sg_go_keyword_rest(trimmed, "const") {
            Some(rest) =>
              if rest.has_prefix("(") {
                in_group = "const"
                group_paren = 0
                sg_go_push_value_spec(
                  symbols,
                  path,
                  sg_slice_from(rest, 1),
                  line_no,
                )
              } else {
                sg_go_push_value_spec(symbols, path, rest, line_no)
              }
            None => ()
          }
        }
      }
    }
    if in_group != "" {
      group_paren = group_paren + sg_paren_delta(code_line)
      if group_paren <= 0 {
        in_group = ""
        group_paren = 0
      }
    }
    brace_depth = brace_depth + sg_brace_delta(code_line)
    if brace_depth < 0 {
      brace_depth = 0
    }
    i = i + 1
  }
  (symbols, refs)
}

///|
/// Sorted unique repository directories that directly contain `.go` files.
fn sg_go_package_dirs(paths : Array[String]) -> Array[String] {
  let dirs : Array[String] = []
  let seen : @hashmap.HashMap[String, Unit] = @hashmap.HashMap([])
  for p in paths {
    if p.has_suffix(".go") {
      let chars = p.to_array()
      let mut last_slash : Int32 = -1
      let mut k = 0
      while k < chars.length() {
        if chars[k] == '/' {
          last_slash = k
        }
        k = k + 1
      }
      if last_slash > 0 {
        let dir = p[:last_slash].to_owned()
        if !seen.contains(dir) {
          seen.set(dir, ())
          dirs.push(dir)
        }
      }
    }
  }
  dirs.sort_by(fn(a, b) { a.lexical_compare(b) })
  dirs
}

///|
/// Resolve a Go package import path conservatively: only a unique repository
/// package directory (containing `.go` files) matched exactly or by full path
/// suffix (`spec == dir` or `spec.has_suffix("/" + dir)`) resolves. External
/// module paths and standard-library packages (`fmt`, `strings`, ...) therefore
/// stay unresolved with `to_path = None` instead of fabricating a target.
fn sg_resolve_go_specifier(spec : String, path_index : SgPathIndex) -> String? {
  if path_index.file_set.contains(spec) && spec.has_suffix(".go") {
    return Some(spec)
  }
  let matches : Array[String] = []
  for dir in path_index.go_dirs {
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
