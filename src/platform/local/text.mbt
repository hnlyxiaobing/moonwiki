// platform/local: text newline normalization for cross-platform IO.
//
// The product's persistent artifact contract (architecture section 5.6) is UTF-8 with
// LF line endings and a stable key order. Files are written byte-for-byte, so
// writers must emit LF; readers normalize a CRLF file produced by a Windows
// checkout or editor so the parsed content does not depend on the platform that
// last touched the file.
//
// Normalization is deliberately lossless for everything except line endings:
// `\r\n` and a lone `\r` both become `\n`.

///|
/// Normalize every line ending to LF.
///
/// - `\r\n` (CRLF) becomes `\n`;
/// - a lone `\r` (CR) becomes `\n`;
/// - `\n` is unchanged.
///
/// Pure and deterministic: the result contains no `\r` character.
///
/// Cost is linear in the input:
/// - an input that is already LF-only (the normal case for generated
///   artifacts) is returned as-is after a single scan, with no copy at all;
/// - otherwise one `StringBuilder` pass copies the ordinary runs between CRs
///   by slice and rewrites only the CR itself. The previous implementation
///   appended one character at a time to a growing `String`, which is
///   quadratic and dominated publish time on multi-megabyte artifacts.
pub fn normalize_newlines(text : String) -> String {
  if is_lf_only(text) {
    return text
  }
  let n = text.length()
  // A CR-heavy input shrinks or keeps its code-unit length; capacity is only
  // a hint, so over-reserving by the input length is safe and avoids regrowth.
  let buf = StringBuilder(capacity=n)
  let mut run_start = 0
  let mut i = 0
  // Pending-CR state machine, batch form: the bytes before a CR are copied as
  // one slice, the CR becomes LF, and a following LF is swallowed (CRLF -> LF).
  while i < n {
    if text.at(i) == '\r' {
      if run_start < i {
        buf.write_view(text[run_start:i])
      }
      buf.write_char('\n')
      if i + 1 < n && text.at(i + 1) == '\n' {
        i = i + 2
      } else {
        i = i + 1
      }
      run_start = i
    } else {
      i = i + 1
    }
  }
  if run_start < n {
    buf.write_view(text[run_start:n])
  }
  buf.to_string()
}

///|
/// Whether `text` is already LF-only (contains no CR character).
///
/// This is the guard the artifact writers use: generated content must satisfy
/// it, otherwise the platform would emit CRLF on one machine and LF on another.
pub fn is_lf_only(text : String) -> Bool {
  for c in text {
    if c == '\r' {
      return false
    }
  }
  true
}

///|
/// Read a text file with a byte budget and normalize CRLF/CR to LF.
///
/// The size budget applies to the on-disk bytes and is checked before decoding
/// (see [`read_text_bounded`]); normalization is applied afterwards and can only
/// shrink the string. Files that are not valid UTF-8 are decoded with the
/// standard lossy replacement rather than panicking.
pub async fn read_text_normalized(
  path : String,
  max_bytes : Int32,
) -> Result[String, FsError] {
  match read_text_bounded(path, max_bytes) {
    Ok(text) => Ok(normalize_newlines(text))
    Err(e) => Err(e)
  }
}
