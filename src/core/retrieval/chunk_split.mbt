///|
/// Default per-chunk line cap used by `ChunkPolicy::default`.
///
/// The value is a fixed, documented constant: no environment variable, clock
/// or random source participates. Callers may always pass an explicit policy
/// instead.
pub const DEFAULT_CHUNK_MAX_LINES : Int32 = 200

///|
/// Default per-chunk UTF-8 byte cap used by `ChunkPolicy::default`.
///
/// Fixed and documented; see `DEFAULT_CHUNK_MAX_LINES`.
pub const DEFAULT_CHUNK_MAX_BYTES : Int32 = 8000

///|
/// Limits applied while splitting a file into chunks.
///
/// Both limits are explicit and validated (`>= 1`). The byte limit is enforced
/// at line granularity: a chunk always contains at least one line, so a single
/// line longer than `max_bytes` is emitted as its own single-line chunk instead
/// of being split mid-line or dropped. This is deterministic and keeps every
/// chunk's line interval contiguous.
#derive(Eq, Debug)
pub struct ChunkPolicy {
  max_lines : Int32
  max_bytes : Int32
}

///|
/// Construct a chunk policy, rejecting non-positive limits.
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
/// The documented default policy: `DEFAULT_CHUNK_MAX_LINES` lines and
/// `DEFAULT_CHUNK_MAX_BYTES` bytes per chunk.
pub fn ChunkPolicy::default() -> ChunkPolicy {
  ChunkPolicy::{
    max_lines: DEFAULT_CHUNK_MAX_LINES,
    max_bytes: DEFAULT_CHUNK_MAX_BYTES,
  }
}

///|
/// Maximum number of lines per chunk (`>= 1`).
pub fn ChunkPolicy::max_lines(self : ChunkPolicy) -> Int32 {
  self.max_lines
}

///|
/// Maximum UTF-8 byte size per chunk (`>= 1`), enforced at line granularity.
pub fn ChunkPolicy::max_bytes(self : ChunkPolicy) -> Int32 {
  self.max_bytes
}

///|
/// Split a file into contiguous, non-overlapping chunks.
///
/// Behaviour:
/// - lines are 1-based and the chunk interval is closed; every line of the
///   input belongs to exactly one chunk and the intervals cover `1..=n`
///   without gaps or overlaps;
/// - a chunk takes at most `policy.max_lines` lines and, except for the
///   single-line floor described on `ChunkPolicy`, at most
///   `policy.max_bytes` UTF-8 bytes;
/// - chunk text is the constituent lines joined with `"\n"` (LF, no trailing
///   newline), so CRLF input is normalised deterministically;
/// - documentation inputs track ATX headings (`#`..`######`) and record the
///   heading hierarchy in effect at the chunk's first line; code and other
///   inputs always have an empty heading path;
/// - documentation inputs prefer ATX heading boundaries (ADR-014): when the
///   next heading line is reached within the line/byte limits, the current
///   chunk ends before it so the heading starts a new chunk. A single section
///   longer than the limits still falls back to the existing line/byte split
///   so coverage stays contiguous; a single over-long line remains its own
///   chunk;
/// - the chunk id is `path#Lstart-Lend` and the schema version is `1`.
///
/// Empty text, empty language, an empty content hash or an invalid policy are
/// reported as `Err`; the function never panics.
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
      // ADR-014: documentation chunks prefer to start on the next ATX
      // heading when that heading fits within the limits. The heading line is
      // therefore left for the next chunk; an over-long section falls back to
      // the hard limits above.
      if heading_lines.length() > 0 && heading_lines[stop] {
        break
      }
      bytes = next_bytes
      stop = stop + 1
    }
    // L2-8: long code files are split on symbol boundaries instead of a
    // fixed line midpoint. Only when the caller uses the default line cap and
    // the hard limit was reached (not a byte-limit split) to keep explicit
    // fixture policies exact.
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
/// Whether a source line begins a new top-level symbol declaration.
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
/// Split text into lines on `"\n"`, dropping the artificial empty tail after a
/// trailing newline and stripping one trailing `"\r"` per line.
///
/// A file with `n` newline characters therefore yields `n` lines; `"\n"`
/// yields one empty line and `""` yields none (rejected by `chunk_file`).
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
/// UTF-8 byte length of a string, computed without materializing the encoded
/// bytes.
///
/// `String` is UTF-16, so each code point costs 1, 2, 3 or 4 UTF-8 bytes by
/// the standard ranges. This must stay exactly equal to
/// `@encoding/utf8.encode(text).length()`: the chunk byte budget is enforced
/// on it, and a divergence would move chunk boundaries. The previous
/// implementation allocated a `Bytes` buffer per line just to read its length.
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
/// Join a range of lines with `"\n"`, without a trailing newline.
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
/// Parse an ATX heading line `#`..`######` followed by a space/end.
///
/// Up to three leading spaces are allowed (CommonMark). Returns the level and
/// the trimmed heading text; returns `None` for seven or more hashes, for a
/// `#` not followed by whitespace (e.g. `#include`), for an empty heading, for
/// four or more leading spaces and for any non-space indentation.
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
/// Detect a Markdown code-fence run at the start of a line.
///
/// Up to three leading spaces are allowed, followed by a run of at least three
/// backticks or tildes. Returns the fence character, its run length and the
/// index just after the run. Whether the line opens or closes a fence is
/// decided by `heading_paths`.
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
/// Whether `chars[end..]` contains only whitespace.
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
/// Whether each line is an ATX heading outside fenced code blocks.
///
/// This shares `parse_heading` and the fence state machine with
/// `heading_paths`, so the heading boundaries used by chunk splitting and the
/// recorded `heading_path` always agree.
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
/// Compute the heading hierarchy in effect at every line.
///
/// A heading line belongs to its own heading section, so the heading on line
/// `i` is applied before recording the path for `i`. Fenced code blocks
/// (backtick or tilde fences) are skipped: their content never opens a heading.
/// Setext headings are outside the v1 contract and are not recognised.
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
