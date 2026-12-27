///|
pub const CHUNK_SCHEMA_VERSION : Int32 = 1

///|
pub const DEFAULT_TEXT_LANGUAGE : String = "text"

///|
pub fn normalize_chunk_language(language : String) -> String {
  if language.length() == 0 {
    DEFAULT_TEXT_LANGUAGE
  } else {
    language
  }
}

///|
#derive(Eq, Debug)
pub(all) enum ChunkKind {
  Code
  Doc
  Config
  Manifest
  Other
}

///|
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
pub fn Chunk::schema_version(self : Chunk) -> Int32 {
  self.schema_version
}

///|
pub fn Chunk::id(self : Chunk) -> String {
  self.id
}

///|
pub fn Chunk::path(self : Chunk) -> String {
  self.path
}

///|
pub fn Chunk::start_line(self : Chunk) -> Int32 {
  self.start_line
}

///|
pub fn Chunk::end_line(self : Chunk) -> Int32 {
  self.end_line
}

///|
pub fn Chunk::language(self : Chunk) -> String {
  self.language
}

///|
pub fn Chunk::kind(self : Chunk) -> ChunkKind {
  self.kind
}

///|
pub fn Chunk::heading_path(self : Chunk) -> Array[String] {
  self.heading_path.copy()
}

///|
pub fn symbol_from_parts(heading_path : Array[String], text : String) -> String {
  if heading_path.length() > 0 {
    return heading_path[heading_path.length() - 1]
  }
  for raw in text.split("\n") {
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
pub fn Chunk::symbol(self : Chunk) -> String {
  symbol_from_parts(self.heading_path, self.text)
}

///|
pub fn declared_symbols_from_text(text : String) -> Array[String] {
  let out : Array[String] = []
  for raw in text.split("\n") {
    let line = raw.trim().to_owned()
    if line.length() == 0 {
      continue
    }
    match symbol_from_declaration(line) {
      Some(sym) => if !out.contains(sym) { out.push(sym) }
      None => ()
    }
  }
  out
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
pub fn Chunk::content_hash(self : Chunk) -> String {
  self.content_hash
}

///|
pub fn Chunk::text(self : Chunk) -> String {
  self.text
}

///|
#derive(Eq, Debug)
pub struct ChunkInput {
  path : @model.RepoPath
  language : String
  kind : @model.FileKind
  content_hash : String
  text : String
}

///|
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
pub fn ChunkInput::path(self : ChunkInput) -> @model.RepoPath {
  self.path
}

///|
pub fn ChunkInput::language(self : ChunkInput) -> String {
  self.language
}

///|
pub fn ChunkInput::kind(self : ChunkInput) -> @model.FileKind {
  self.kind
}

///|
pub fn ChunkInput::content_hash(self : ChunkInput) -> String {
  self.content_hash
}

///|
pub fn ChunkInput::text(self : ChunkInput) -> String {
  self.text
}
