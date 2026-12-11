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
pub fn normalize_newlines(text : String) -> String {
  let mut out = ""
  let mut pending_cr = false
  for c in text {
    if pending_cr {
      pending_cr = false
      out = out + "\n"
      if c == '\n' {
        continue
      }
    }
    if c == '\r' {
      pending_cr = true
    } else {
      out = out + c.to_string()
    }
  }
  if pending_cr {
    out = out + "\n"
  }
  out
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
