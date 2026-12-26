///|
#derive(Eq, Debug)
pub struct JournalRecord {
  seq : Int64
  kind : String
  payload : String
}

///|
#derive(Eq, Debug)
pub enum JournalError {
  Io(String)
  Corrupt(String, Int32)
  InvalidRecord(String)
  TooLarge(Int32, Int64)
}

///|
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
struct Journal {
  path : String
  entries : Array[JournalRecord]
  mut next_seq : Int64
  max_bytes : Int32
}

///|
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
pub fn Journal::entries(self : Journal) -> Array[JournalRecord] {
  self.entries.copy()
}

///|
pub fn Journal::length(self : Journal) -> Int32 {
  self.entries.length()
}

///|
pub fn Journal::next_seq(self : Journal) -> Int64 {
  self.next_seq
}

///|
fn serialize_record(record : JournalRecord) -> String {
  record.seq.to_string() +
  "\t" +
  escape_field(record.kind) +
  "\t" +
  escape_field(record.payload) +
  "\n"
}

///|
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
