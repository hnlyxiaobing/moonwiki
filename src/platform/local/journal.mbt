// platform/local: append-only run journal with atomic replacement.
//
// Layout: one record per line, `<seq>\t<kind>\t<escaped payload>`; fields are
// escaped so a record can never contain a raw tab/newline. A journal update
// rewrites the whole file through `<path>.tmp` and an atomic rename, so a
// crash either keeps the previous journal intact or reveals the complete new
// one -- never a half-updated file.
//
// Reading is strict: a corrupt line is an error (with its 1-based line
// number); records are never silently dropped or skipped. A leftover
// `<path>.tmp` from a crashed writer is removed on open, which is the recovery
// path for interrupted writes.

///|
/// One stable journal record.
#derive(Eq, Debug)
pub struct JournalRecord {
  /// Monotonic 0-based sequence number within one journal.
  seq : Int64
  /// Stable record kind (for example `write`, `commit`, `abort`).
  kind : String
  /// Free-form payload; may contain tabs/newlines (escaped on disk).
  payload : String
}

///|
/// Errors returned by [`Journal::open`] and [`Journal::append`].
#derive(Eq, Debug)
pub enum JournalError {
  /// An OS-level failure; carries the platform error text.
  Io(String)
  /// A line could not be parsed; carries the reason and 1-based line number.
  Corrupt(String, Int32)
  /// A record rejected before it was written (empty kind, NUL, control, ...).
  InvalidRecord(String)
  /// The journal would exceed its byte budget; `(max_bytes, actual_bytes)`.
  TooLarge(Int32, Int64)
}

///|
/// Render a stable, human-readable diagnostic for the error.
pub fn JournalError::message(self : JournalError) -> String {
  match self {
    Io(detail) => "journal error: " + detail
    Corrupt(reason, line) =>
      "corrupt journal at line " + line.to_string() + ": " + reason
    InvalidRecord(reason) => "invalid journal record: " + reason
    TooLarge(max_bytes, actual_bytes) =>
      "journal exceeds byte budget (" +
      actual_bytes.to_string() +
      " > " +
      max_bytes.to_string() +
      ")"
  }
}

///|
/// An open journal: the records already persisted plus the next sequence.
///
/// The journal is not thread-safe. `append` rewrites a fixed sibling temporary
/// file `<path>.tmp`, so the caller MUST hold the [`WorkspaceLock`] for the
/// target tree (single writer) and must not append from two places
/// concurrently.
pub struct Journal {
  priv path : String
  priv entries : Array[JournalRecord]
  priv mut next_seq : Int64
  priv max_bytes : Int32
}

///|
/// Open (or initialize) the journal at `path`.
///
/// - a missing file yields an empty journal;
/// - a leftover `<path>.tmp` from a crashed writer is removed first (recovery);
/// - the file size is checked against `max_bytes` *before* reading, so an
///   oversized journal is rejected without loading it;
/// - every line must parse and sequence numbers must strictly increase; the
///   first violation is reported with its 1-based line number.
///
/// The budget is remembered and enforced again by [`Journal::append`].
pub async fn Journal::open(
  path : String,
  max_bytes~ : Int32 = 16777216,
) -> Result[Journal, JournalError] {
  if path.length() == 0 {
    return Err(InvalidRecord("journal path is empty"))
  }
  if max_bytes <= 0 {
    return Err(InvalidRecord("journal byte budget must be positive"))
  }
  remove_quietly(path + ".tmp")
  let exists = @fs.exists(path) catch { err => return Err(Io(err.to_string())) }
  if !exists {
    return Ok(Journal::{ path, entries: [], next_seq: 0, max_bytes, })
  }
  let size = @fs.file_size(path) catch {
    err => return Err(Io(err.to_string()))
  }
  if size > max_bytes.to_int64() {
    return Err(TooLarge(max_bytes, size))
  }
  // Normalize CRLF to LF on read: the writer always emits LF, but a file that
  // travelled through a Windows checkout/editor may carry CRLF, and the record
  // parser treats raw control characters in fields as corruption.
  let text = match read_text_normalized(path, max_bytes) {
    Ok(t) => t
    Err(TooLarge(_, budget, actual)) => return Err(TooLarge(budget, actual))
    Err(err) => return Err(Io(err.message()))
  }
  let lines : Array[String] = []
  for part in text.split("\n") {
    lines.push(part.to_owned())
  }
  let entries : Array[JournalRecord] = []
  let mut last_seq : Int64 = -1
  let mut i = 0
  while i < lines.length() {
    let line = lines[i]
    let line_no = i + 1
    if line.length() == 0 {
      // A single trailing newline is normal; any other blank line is corrupt.
      if i == lines.length() - 1 {
        i = i + 1
        continue
      }
      return Err(Corrupt("empty line", line_no))
    }
    let record = match parse_record(line, line_no, last_seq) {
      Ok(r) => r
      Err(e) => return Err(e)
    }
    last_seq = record.seq
    entries.push(record)
    i = i + 1
  }
  Ok(Journal::{ path, entries, next_seq: last_seq + 1, max_bytes, })
}

///|
/// Append one record and persist it atomically.
///
/// The record is rejected with [`JournalError::InvalidRecord`] when `kind` is
/// empty, when either field contains NUL, or when `payload` contains a C0
/// control character other than tab/newline/carriage-return (those are escaped
/// on disk, so every record this API accepts can be read back by
/// [`Journal::open`]).
///
/// The serialized journal is checked against the `max_bytes` budget captured
/// by `open`; exceeding it returns [`JournalError::TooLarge`] and writes
/// nothing.
///
/// On success the record is returned and the in-memory view is updated. On
/// failure the journal on disk and the in-memory view are unchanged and the
/// temporary file is removed; nothing is partially appended.
pub async fn Journal::append(
  self : Journal,
  kind : String,
  payload : String,
) -> Result[JournalRecord, JournalError] {
  if kind.length() == 0 {
    return Err(InvalidRecord("kind must not be empty"))
  }
  if kind.contains_code_unit(0) || payload.contains_code_unit(0) {
    return Err(InvalidRecord("record must not contain a NUL byte"))
  }
  for c in kind {
    if c.to_int() < 0x20 {
      return Err(InvalidRecord("kind must not contain control characters"))
    }
  }
  for c in payload {
    let code = c.to_int()
    if code < 0x20 && code != 9 && code != 10 && code != 13 {
      return Err(
        InvalidRecord("payload must not contain unescaped control characters"),
      )
    }
  }
  let record = JournalRecord::{ seq: self.next_seq, kind, payload, }
  let mut buffer = ""
  for entry in self.entries {
    buffer = buffer + serialize_record(entry)
  }
  buffer = buffer + serialize_record(record)
  let size = @utf8.encode(buffer).length()
  if size > self.max_bytes {
    return Err(TooLarge(self.max_bytes, size.to_int64()))
  }
  let tmp = self.path + ".tmp"
  @fs.write_text(tmp, buffer, create_mode=@fs.CreateOrTruncate, sync=@fs.Full) catch {
    err => {
      remove_quietly(tmp)
      return Err(Io(err.to_string()))
    }
  }
  @fs.rename(tmp, self.path, replace=true) catch {
    err => {
      remove_quietly(tmp)
      return Err(Io(err.to_string()))
    }
  }
  self.entries.push(record)
  self.next_seq = self.next_seq + 1
  Ok(record)
}

///|
/// Copy of the records persisted so far, in sequence order.
pub fn Journal::entries(self : Journal) -> Array[JournalRecord] {
  self.entries.copy()
}

///|
/// Number of records persisted so far.
pub fn Journal::length(self : Journal) -> Int32 {
  self.entries.length()
}

///|
/// The next sequence number to be assigned.
pub fn Journal::next_seq(self : Journal) -> Int64 {
  self.next_seq
}

///|
/// One serialized record line (including the trailing newline).
fn serialize_record(record : JournalRecord) -> String {
  record.seq.to_string() +
  "\t" +
  escape_field(record.kind) +
  "\t" +
  escape_field(record.payload) +
  "\n"
}

///|
/// Parse one non-empty journal line.
fn parse_record(
  line : String,
  line_no : Int32,
  last_seq : Int64,
) -> Result[JournalRecord, JournalError] {
  let parts : Array[String] = []
  for part in line.split("\t") {
    parts.push(part.to_owned())
  }
  if parts.length() != 3 {
    return Err(
      Corrupt(
        "expected 3 tab-separated fields, got " + parts.length().to_string(),
        line_no,
      ),
    )
  }
  let seq = match parse_seq(parts[0]) {
    Some(n) => n
    None => return Err(Corrupt("invalid sequence number", line_no))
  }
  if seq <= last_seq {
    return Err(Corrupt("sequence numbers must strictly increase", line_no))
  }
  let kind = match unescape_field(parts[1]) {
    Ok(s) => s
    Err(reason) => return Err(Corrupt(reason, line_no))
  }
  let payload = match unescape_field(parts[2]) {
    Ok(s) => s
    Err(reason) => return Err(Corrupt(reason, line_no))
  }
  if kind.length() == 0 {
    return Err(Corrupt("empty record kind", line_no))
  }
  Ok(JournalRecord::{ seq, kind, payload, })
}

///|
/// Parse a non-negative decimal `Int64`; overflow is rejected.
fn parse_seq(text : String) -> Int64? {
  if text.length() == 0 {
    return None
  }
  let mut value : Int64 = 0
  for c in text {
    let digit = c.to_int() - '0'.to_int()
    if digit < 0 || digit > 9 {
      return None
    }
    if value > 922337203685477580 || (value == 922337203685477580 && digit > 7) {
      return None
    }
    value = value * 10 + digit.to_int64()
  }
  Some(value)
}

///|
/// Escape a field so it stays on one line and cannot contain a raw tab.
fn escape_field(text : String) -> String {
  let mut out = ""
  for c in text {
    if c == '\\' {
      out = out + "\\\\"
    } else if c == '\t' {
      out = out + "\\t"
    } else if c == '\n' {
      out = out + "\\n"
    } else if c == '\r' {
      out = out + "\\r"
    } else {
      out = out + c.to_string()
    }
  }
  out
}

///|
/// Reverse [`escape_field`]; rejects unknown escapes, dangling escapes and raw
/// control characters.
fn unescape_field(text : String) -> Result[String, String] {
  let mut out = ""
  let mut escaped = false
  for c in text {
    if escaped {
      if c == '\\' {
        out = out + "\\"
      } else if c == 'n' {
        out = out + "\n"
      } else if c == 't' {
        out = out + "\t"
      } else if c == 'r' {
        out = out + "\r"
      } else {
        return Err("unknown escape sequence")
      }
      escaped = false
    } else if c == '\\' {
      escaped = true
    } else if c.to_int() < 0x20 {
      return Err("raw control character in field")
    } else {
      out = out + c.to_string()
    }
  }
  if escaped {
    return Err("dangling escape at end of field")
  }
  Ok(out)
}
