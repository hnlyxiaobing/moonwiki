///|
/// Schema version of the chunk record defined by product spec §8.4.
///
/// Every `Chunk` produced by this package carries this exact value; the field
/// exists so that `chunks.jsonl` consumers can version-dispatch.
pub const CHUNK_SCHEMA_VERSION : Int32 = 1

///|
/// Deterministic fallback language label for files with no recognised
/// extension (ADR-019 C0). Never empty: chunk construction rejects an empty
/// language, so an eligible text file must never be silently dropped because
/// its language was unknown.
pub const DEFAULT_TEXT_LANGUAGE : String = "text"

///|
/// Deterministically normalise a chunk language tag (ADR-019 C0).
///
/// An empty/unknown language becomes [`DEFAULT_TEXT_LANGUAGE`] (`"text"`) and a
/// non-empty language is returned unchanged. Pure and total, so index export,
/// generate/update chunking and search share the exact same language tag for
/// the same file and produce identical chunk identities.
pub fn normalize_chunk_language(language : String) -> String {
  if language.length() == 0 {
    DEFAULT_TEXT_LANGUAGE
  } else {
    language
  }
}

///|
/// Search-index kind of a chunk (product spec §8.4 `kind` field).
///
/// The mapping from the inventory-level `FileKind` is deterministic:
/// `Source` and `Test` become `Code`, `Documentation` becomes `Doc`, and the
/// remaining kinds map one-to-one. The schema spelling is exposed through
/// `schema_string`.
#derive(Eq, Debug)
pub(all) enum ChunkKind {
  /// Source or test code (`"code"`).
  Code
  /// Documentation such as Markdown (`"doc"`).
  Doc
  /// Configuration files (`"config"`).
  Config
  /// Manifest / inventory files (`"manifest"`).
  Manifest
  /// Anything not covered above (`"other"`).
  Other
}

///|
/// Map an inventory `FileKind` to the chunk kind recorded in the index.
pub fn ChunkKind::from_file_kind(kind : @model.FileKind) -> ChunkKind {
  match kind {
    Source => Code
    Test => Code
    Documentation => Doc
    Config => Config
    Manifest => Manifest
    Other => Other
  }
}

///|
/// The stable schema spelling of the chunk kind (`"code"`, `"doc"`,
/// `"config"`, `"manifest"`, `"other"`).
pub fn ChunkKind::schema_string(self : ChunkKind) -> String {
  match self {
    Code => "code"
    Doc => "doc"
    Config => "config"
    Manifest => "manifest"
    Other => "other"
  }
}

///|
/// One chunk of a source file: a contiguous, 1-based closed line interval.
///
/// Invariants (validated by `Chunk::make`):
/// - `schema_version` is always `CHUNK_SCHEMA_VERSION` (1);
/// - `start_line >= 1` and `end_line >= start_line`;
/// - `id` is `path#Lstart-Lend`, derived from the location, so the same path
///   and interval always produce the same identifier;
/// - `language` and `content_hash` are non-empty (the hash is supplied by the
///   caller; this package never reads files or computes cryptographic hashes).
///
/// `text` may be empty when the chunk consists solely of blank lines.
#derive(Eq, Debug)
pub struct Chunk {
  schema_version : Int32
  id : String
  path : String
  start_line : Int32
  end_line : Int32
  language : String
  kind : ChunkKind
  heading_path : Array[String]
  content_hash : String
  text : String
}

///|
/// Construct a chunk, validating its line range and identity fields.
///
/// The identifier is derived deterministically as `path#Lstart-Lend`; the
/// schema version is fixed to `CHUNK_SCHEMA_VERSION`. Illegal ranges, an empty
/// language or an empty content hash yield `Err`, never a panic.
///
/// This constructor validates the interval shape only and does not inspect
/// `text`: metadata-only callers may supply any text. When the chunk text is
/// available, prefer `Chunk::make_checked`, which additionally requires the
/// text to contain exactly `end_line - start_line + 1` physical lines.
pub fn Chunk::make(
  path : @model.RepoPath,
  start_line : Int32,
  end_line : Int32,
  language : String,
  kind : @model.FileKind,
  heading_path : Array[String],
  content_hash : String,
  text : String,
) -> Result[Chunk, RetrievalError] {
  if start_line < 1 {
    return Err(InvalidLineRange("start_line must be >= 1"))
  }
  if end_line < start_line {
    return Err(InvalidLineRange("end_line must be >= start_line"))
  }
  if language.length() == 0 {
    return Err(EmptyLanguage)
  }
  if content_hash.length() == 0 {
    return Err(EmptyContentHash)
  }
  let path_text = path.to_string()
  let id = path_text +
    "#L" +
    start_line.to_string() +
    "-L" +
    end_line.to_string()
  Ok(Chunk::{
    schema_version: CHUNK_SCHEMA_VERSION,
    id,
    path: path_text,
    start_line,
    end_line,
    language,
    kind: ChunkKind::from_file_kind(kind),
    heading_path: heading_path.copy(),
    content_hash,
    text,
  })
}

///|
/// Construct a chunk and cross-check its text against the declared interval.
///
/// Besides every `Chunk::make` validation, the chunk text must contain exactly
/// `end_line - start_line + 1` physical lines, where an empty string counts as
/// one blank line and lines are separated by `"\n"`. A chunk text is therefore
/// always consistent with its 1-based closed line interval. `chunk_file` uses
/// this constructor, so every chunk produced by the package satisfies the
/// invariant. Mismatches yield `Err(InconsistentChunkText(...))`, never a panic.
pub fn Chunk::make_checked(
  path : @model.RepoPath,
  start_line : Int32,
  end_line : Int32,
  language : String,
  kind : @model.FileKind,
  heading_path : Array[String],
  content_hash : String,
  text : String,
) -> Result[Chunk, RetrievalError] {
  let chunk = match
    Chunk::make(
      path, start_line, end_line, language, kind, heading_path, content_hash, text,
    ) {
    Ok(chunk) => chunk
    Err(e) => return Err(e)
  }
  let expected = end_line - start_line + 1
  let actual = physical_line_count(text)
  if actual != expected {
    return Err(
      InconsistentChunkText(
        "text has " +
        actual.to_string() +
        " line(s) but the interval expects " +
        expected.to_string(),
      ),
    )
  }
  Ok(chunk)
}

///|
/// Number of physical lines in `text`; the empty string has one blank line.
///
/// This is the same line model used by `chunk_file` before joining: lines are
/// separated by `"\n"` and a trailing newline therefore denotes a final empty
/// line.
fn physical_line_count(text : String) -> Int32 {
  let mut count = 1
  for c in text {
    if c == '\n' {
      count = count + 1
    }
  }
  count
}

///|
/// The schema version of this chunk record; always `1`.
pub fn Chunk::schema_version(self : Chunk) -> Int32 {
  self.schema_version
}

///|
/// The deterministic chunk identifier, `path#Lstart-Lend`.
pub fn Chunk::id(self : Chunk) -> String {
  self.id
}

///|
/// The repository-relative path of the chunked file.
pub fn Chunk::path(self : Chunk) -> String {
  self.path
}

///|
/// 1-based start line of the chunk (inclusive).
pub fn Chunk::start_line(self : Chunk) -> Int32 {
  self.start_line
}

///|
/// 1-based end line of the chunk (inclusive).
pub fn Chunk::end_line(self : Chunk) -> Int32 {
  self.end_line
}

///|
/// The language tag supplied by the caller.
pub fn Chunk::language(self : Chunk) -> String {
  self.language
}

///|
/// The schema kind of the chunk.
pub fn Chunk::kind(self : Chunk) -> ChunkKind {
  self.kind
}

///|
/// The heading hierarchy in effect at the chunk start, outermost first.
///
/// Empty for code chunks and for documentation chunks without a preceding
/// heading.
pub fn Chunk::heading_path(self : Chunk) -> Array[String] {
  self.heading_path.copy()
}

///|
/// Deterministic human-readable symbol label for the chunk (L2-8).
///
/// Documentation chunks use the innermost tracked heading; code chunks use
/// the first declaration-like line (MoonBit/TS/Python/Go/Rust keywords) or
/// the first non-empty line as a stable fallback. Empty chunks yield `""`.
pub fn Chunk::symbol(self : Chunk) -> String {
  let heads = self.heading_path
  if heads.length() > 0 {
    return heads[heads.length() - 1]
  }
  for raw in self.text.split("\n") {
    let line = raw.trim().to_owned()
    if line.length() == 0 {
      continue
    }
    match symbol_from_declaration(line) {
      Some(sym) => return sym
      None => ()
    }
  }
  ""
}

///|
fn retrieval_lower(text : String) -> String {
  let buf = StringBuilder()
  for c in text {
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
/// Extract a symbol name from a declaration-like code line.
fn symbol_from_declaration(line : String) -> String? {
  let lowered = retrieval_lower(line)
  let prefixes : Array[String] = [
    "pub(all) fn ", "pub fn ", "fn ", "pub(all) struct ", "pub struct ", "struct ",
    "pub(all) enum ", "pub enum ", "enum ", "impl ", "pub(all) type ", "type ", "def ",
    "function ", "class ", "interface ", "export function ", "export const ", "export class ",
    "const ", "let ", "test \"", "test '",
  ]
  for prefix in prefixes {
    if lowered.has_prefix(prefix) {
      let rest = line[prefix.length():].trim().to_owned()
      let name = match symbol_head(rest) {
        Some(n) => n
        None => rest
      }
      if name.length() > 0 {
        return Some(name)
      }
    }
  }
  None
}

///|
/// Take the identifier portion of `rest` up to a delimiter or whitespace.
fn symbol_head(rest : String) -> String? {
  let buf = StringBuilder()
  for c in rest {
    let code = c.to_int()
    let ok = (code >= 48 && code <= 57) ||
      (code >= 65 && code <= 90) ||
      (code >= 97 && code <= 122) ||
      c == '_' ||
      c == '-' ||
      c == '.'
    if ok {
      buf.write_char(c)
    } else {
      break
    }
  }
  let out = buf.to_string()
  if out.length() == 0 {
    None
  } else {
    Some(out)
  }
}

///|
/// The whole-file content hash supplied by the caller (opaque to this
/// package).
pub fn Chunk::content_hash(self : Chunk) -> String {
  self.content_hash
}

///|
/// The chunk text: its lines joined with `"\n"` (LF, no trailing newline).
pub fn Chunk::text(self : Chunk) -> String {
  self.text
}

///|
/// The caller-supplied file contents and metadata handed to `chunk_file`.
///
/// This package never reads the file system: the path, language, inventory
/// kind, content hash and text are all injected, which keeps chunking pure and
/// reproducible.
#derive(Eq, Debug)
pub struct ChunkInput {
  path : @model.RepoPath
  language : String
  kind : @model.FileKind
  content_hash : String
  text : String
}

///|
/// Construct a chunk input, rejecting empty text, language or content hash.
///
/// An empty file has no line to chunk and is reported as `EmptyText` instead
/// of silently producing zero chunks.
pub fn ChunkInput::make(
  path : @model.RepoPath,
  language : String,
  kind : @model.FileKind,
  content_hash : String,
  text : String,
) -> Result[ChunkInput, RetrievalError] {
  if text.length() == 0 {
    return Err(EmptyText)
  }
  if language.length() == 0 {
    return Err(EmptyLanguage)
  }
  if content_hash.length() == 0 {
    return Err(EmptyContentHash)
  }
  Ok(ChunkInput::{ path, language, kind, content_hash, text, })
}

///|
/// The file path of the input.
pub fn ChunkInput::path(self : ChunkInput) -> @model.RepoPath {
  self.path
}

///|
/// The language tag of the input.
pub fn ChunkInput::language(self : ChunkInput) -> String {
  self.language
}

///|
/// The inventory kind of the input, which decides the chunk kind and whether
/// heading tracking runs.
pub fn ChunkInput::kind(self : ChunkInput) -> @model.FileKind {
  self.kind
}

///|
/// The whole-file content hash supplied by the caller.
pub fn ChunkInput::content_hash(self : ChunkInput) -> String {
  self.content_hash
}

///|
/// The file text to split.
pub fn ChunkInput::text(self : ChunkInput) -> String {
  self.text
}
