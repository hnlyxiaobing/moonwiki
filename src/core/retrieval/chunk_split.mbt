///|
pub const DEFAULT_CHUNK_MAX_LINES : Int32 = 200

///|
pub const DEFAULT_CHUNK_MAX_BYTES : Int32 = 8000

///|
#derive(Eq, Debug)
pub struct ChunkPolicy {
  max_lines : Int32
  max_bytes : Int32
}

///|
pub fn ChunkPolicy::make(
  max_lines : Int32,
  max_bytes : Int32,
) -> Result[ChunkPolicy, RetrievalError] {
  if max_lines < 1 {
    return Err(InvalidChunkPolicy("max_lines must be >= 1"))
  }
  if max_bytes < 1 {
    return Err(InvalidChunkPolicy("max_bytes must be >= 1"))
  }
  Ok(ChunkPolicy::{ max_lines, max_bytes, })
}

///|
pub fn ChunkPolicy::default() -> ChunkPolicy {
  ChunkPolicy::{
    max_lines: DEFAULT_CHUNK_MAX_LINES,
    max_bytes: DEFAULT_CHUNK_MAX_BYTES,
  }
}

///|
pub fn ChunkPolicy::max_lines(self : ChunkPolicy) -> Int32 {
  self.max_lines
}

///|
pub fn ChunkPolicy::max_bytes(self : ChunkPolicy) -> Int32 {
  self.max_bytes
}

///|
pub fn chunk_file(
  input : ChunkInput,
  policy : ChunkPolicy,
) -> Result[Array[Chunk], RetrievalError] {
  let lines = split_lines(input.text())
  let count = lines.length()
  if count == 0 {
    return Err(EmptyText)
  }
  let line_bytes : Array[Int32] = []
  let mut i = 0
  while i < count {
    line_bytes.push(utf8_len(lines[i]))
    i = i + 1
  }
  let tracked_heads : Array[Array[String]] = match input.kind() {
    Documentation => heading_paths(lines)
    _ => []
  }
  let heading_lines : Array[Bool] = match input.kind() {
    Documentation => heading_flags(lines)
    _ => []
  }
  let chunks : Array[Chunk] = []
  let mut start = 0
  while start < count {
    let mut stop = start + 1
    let mut bytes = line_bytes[start]
    while stop < count {
      if stop - start >= policy.max_lines() {
        break
      }
      let next_bytes = bytes + 1 + line_bytes[stop]
      if next_bytes > policy.max_bytes() {
        break
      }
      if heading_lines.length() > 0 && heading_lines[stop] {
        break
      }
      bytes = next_bytes
      stop = stop + 1
    }
    let is_code = match input.kind() {
      Source | Test => true
      _ => false
    }
    if stop < count &&
      is_code &&
      policy.max_lines() == DEFAULT_CHUNK_MAX_LINES &&
      policy.max_bytes() == DEFAULT_CHUNK_MAX_BYTES {
      let min_split = start + policy.max_lines() / 2
      let mut split_at = -1
      let mut j = stop - 1
      while j > min_split {
        if is_symbol_boundary(lines[j]) {
          split_at = j
          break
        }
        j = j - 1
      }
      if split_at > start {
        stop = split_at
      }
    }
    let head = if tracked_heads.length() > 0 {
      tracked_heads[start]
    } else {
      []
    }
    let chunk = match
      Chunk::make_checked(
        input.path(),
        start + 1,
        stop,
        input.language(),
        input.kind(),
        head,
        input.content_hash(),
        join_lines(lines, start, stop),
      ) {
      Ok(c) => c
      Err(e) => return Err(e)
    }
    chunks.push(chunk)
    start = stop
  }
  Ok(chunks)
}

///|
fn is_symbol_boundary(line : String) -> Bool {
  let t = line.trim().to_owned()
  if t.length() == 0 {
    return false
  }
  let prefixes : Array[String] = [
    "pub fn ", "fn ", "pub(all) fn ", "pub struct ", "struct ", "pub(all) struct ",
    "pub enum ", "enum ", "impl ", "pub(all) type ", "type ", "def ", "class ", "function ",
    "export function ", "export class ", "export const ", "interface ",
  ]
  for prefix in prefixes {
    if t.has_prefix(prefix) {
      return true
    }
  }
  false
}

///|
fn split_lines(text : String) -> Array[String] {
  let parts = text.split("\n").collect()
  let n = parts.length()
  let count = if n > 0 && parts[n - 1].length() == 0 { n - 1 } else { n }
  let out : Array[String] = []
  let mut i = 0
  while i < count {
    let raw : String = parts[i].to_owned()
    let line = if raw.has_suffix("\r") {
      raw[:raw.length() - 1].to_owned()
    } else {
      raw
    }
    out.push(line)
    i = i + 1
  }
  out
}

///|
fn utf8_len(text : String) -> Int32 {
  let mut bytes = 0
  for c in text {
    let code = c.to_int()
    if code < 0x80 {
      bytes = bytes + 1
    } else if code < 0x800 {
      bytes = bytes + 2
    } else if code < 0x10000 {
      bytes = bytes + 3
    } else {
      bytes = bytes + 4
    }
  }
  bytes
}

///|
fn join_lines(lines : Array[String], start : Int32, stop : Int32) -> String {
  let buf = StringBuilder()
  let mut i = start
  while i < stop {
    if i > start {
      buf.write_string("\n")
    }
    buf.write_string(lines[i])
    i = i + 1
  }
  buf.to_string()
}

///|
fn parse_heading(line : String) -> (Int32, String)? {
  let chars = line.to_array()
  let n = chars.length()
  let mut start = 0
  while start < n && start < 3 && chars[start] == ' ' {
    start = start + 1
  }
  let mut hashes = 0
  while start + hashes < n && hashes < 7 && chars[start + hashes] == '#' {
    hashes = hashes + 1
  }
  if hashes == 0 || hashes > 6 {
    return None
  }
  let after = start + hashes
  if after < n && !chars[after].is_whitespace() {
    return None
  }
  let mut text_start = after
  while text_start < n && chars[text_start].is_whitespace() {
    text_start = text_start + 1
  }
  let mut text_end = n
  while text_end > text_start && chars[text_end - 1].is_whitespace() {
    text_end = text_end - 1
  }
  if text_start >= text_end {
    return None
  }
  Some((hashes, String::from_array(chars[text_start:text_end])))
}

///|
fn fence_run(line : String) -> (Char, Int32, Int32)? {
  let chars = line.to_array()
  let n = chars.length()
  let mut start = 0
  while start < n && start < 3 && chars[start] == ' ' {
    start = start + 1
  }
  if start >= n {
    return None
  }
  let marker = chars[start]
  if marker != '`' && marker != '~' {
    return None
  }
  let mut end = start
  while end < n && chars[end] == marker {
    end = end + 1
  }
  if end - start < 3 {
    return None
  }
  Some((marker, end - start, end))
}

///|
fn only_whitespace_from(chars : Array[Char], end : Int32) -> Bool {
  let mut i = end
  while i < chars.length() {
    if !chars[i].is_whitespace() {
      return false
    }
    i = i + 1
  }
  true
}

///|
fn heading_flags(lines : Array[String]) -> Array[Bool] {
  let out : Array[Bool] = []
  let mut fence_marker : Char? = None
  let mut fence_length = 0
  let mut i = 0
  let n = lines.length()
  while i < n {
    let line = lines[i]
    let mut is_heading = false
    match fence_run(line) {
      Some((marker, length, end)) =>
        match fence_marker {
          None => {
            fence_marker = Some(marker)
            fence_length = length
          }
          Some(opened) =>
            if marker == opened &&
              length >= fence_length &&
              only_whitespace_from(line.to_array(), end) {
              fence_marker = None
              fence_length = 0
            }
        }
      None => if fence_marker is None { is_heading = true }
    }
    let flag = if is_heading {
      match parse_heading(line) {
        Some(_) => true
        None => false
      }
    } else {
      false
    }
    out.push(flag)
    i = i + 1
  }
  out
}

///|
fn heading_paths(lines : Array[String]) -> Array[Array[String]] {
  let out : Array[Array[String]] = []
  let levels : Array[Int32] = []
  let texts : Array[String] = []
  let flags = heading_flags(lines)
  let mut i = 0
  let n = lines.length()
  while i < n {
    if flags[i] {
      match parse_heading(lines[i]) {
        Some((level, text)) => {
          let mut keep = levels.length()
          while keep > 0 && levels[keep - 1] >= level {
            keep = keep - 1
          }
          levels.truncate(keep)
          texts.truncate(keep)
          levels.push(level)
          texts.push(text)
        }
        None => ()
      }
    }
    out.push(texts.copy())
    i = i + 1
  }
  out
}
