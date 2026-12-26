// Newline-delimited stdin line reader for `mw mcp` (ADR-065).
//
// The MoonBit core stdlib available to cli exposes no line-oriented stdin
// reader, so the entry layer performs its own tiny native read through stub.c
// (same pattern as fs.mbt). A `LineReader` trait keeps the protocol loop L0
// testable with an in-memory fake; the production implementation decodes the
// native frame and enforces the 1 MiB per-line DoS bound.

///|
/// Result of one stdin line read.
pub(all) enum McpLine {
  /// One complete line with the trailing LF/CRLF removed (may be empty).
  Line(String)
  /// End of input (no more lines).
  Eof
  /// The line exceeded the maximum length; the remainder of the line was
  /// drained so the stream stays aligned.
  TooLong
  /// The line bytes were not valid UTF-8.
  InvalidUtf8
  /// Underlying stdin read failed.
  IoError
}

///|
/// Injectable line reader: production reads stdin through the native stub,
/// tests feed a deterministic in-memory sequence.
pub trait LineReader {
  fn next_line(Self) -> McpLine
}

///|
/// Maximum bytes accepted for one protocol line (1 MiB). Longer lines are
/// rejected as a parse error and drained.
pub const MCP_MAX_LINE_BYTES : Int32 = 1_048_576

// ---------------------------------------------------------------------------
// Native extern (stub.c)
// ---------------------------------------------------------------------------

///|
/// Native line read: returns a frame `[i32 status][i32 len][payload]` where
/// status is 0 ok, 1 eof, 2 too long (drained), 3 io error. `max_len` bounds
/// the payload bytes (excluding the trailing LF/CRLF).
extern "c" fn mw_cli_read_line(max_len : Int32) -> Bytes = "moonwiki_cli_read_line"

///|
/// Decode a native line frame into an `McpLine`.
fn decode_line_frame(frame : Bytes) -> McpLine {
  if frame.length() < 8 {
    return IoError
  }
  let status = i32_at(frame, 0)
  let len = i32_at(frame, 4)
  if status == 1 {
    return Eof
  }
  if status == 2 {
    return TooLong
  }
  if status != 0 {
    return IoError
  }
  if len < 0 || 8 + len > frame.length() {
    return IoError
  }
  let payload = frame.clamped_view(start=8, end=8 + len).to_owned()
  match (Some(@encoding/utf8.decode(payload)) catch { _ => None }) {
    Some(text) => Line(text)
    None => InvalidUtf8
  }
}

///|
/// Production reader backed by the native stdin stub.
pub struct RealLineReader {}

///|
/// Build the production stdin line reader.
pub fn real_line_reader() -> RealLineReader {
  RealLineReader::{ }
}

///|
impl LineReader for RealLineReader with fn next_line(self : RealLineReader) -> McpLine {
  let _ = self
  decode_line_frame(mw_cli_read_line(MCP_MAX_LINE_BYTES))
}

///|
/// Deterministic in-memory reader for L0 tests. Returns the queued lines in
/// order and `Eof` once exhausted.
pub struct FakeLineReader {
  lines : Array[McpLine]
  mut index : Int32
}

///|
/// Build a fake reader from an explicit `McpLine` sequence.
pub fn fake_line_reader(lines : Array[McpLine]) -> FakeLineReader {
  FakeLineReader::{ lines, index: 0, }
}

///|
impl LineReader for FakeLineReader with fn next_line(self : FakeLineReader) -> McpLine {
  if self.index >= self.lines.length() {
    return Eof
  }
  let line = self.lines[self.index]
  self.index = self.index + 1
  line
}
