///|
pub(all) enum McpLine {
  Line(String)
  Eof
  TooLong
  InvalidUtf8
  IoError
}

///|
pub trait LineReader {
  fn next_line(Self) -> McpLine
}

///|
pub const MCP_MAX_LINE_BYTES : Int32 = 1_048_576

///|
extern "c" fn mw_cli_read_line(max_len : Int32) -> Bytes = "moonwiki_cli_read_line"

///|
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
pub struct RealLineReader {}

///|
pub fn real_line_reader() -> RealLineReader {
  RealLineReader::{ }
}

///|
impl LineReader for RealLineReader with fn next_line(self : RealLineReader) -> McpLine {
  let _ = self
  decode_line_frame(mw_cli_read_line(MCP_MAX_LINE_BYTES))
}

///|
pub struct FakeLineReader {
  lines : Array[McpLine]
  mut index : Int32
}

///|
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
