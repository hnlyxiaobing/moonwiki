// Synchronous file read for the MANUAL L3 live-judge path.
//
// `eval`'s `main` is synchronous: the live judge calls the synchronous model
// provider, and nesting the async file bridge inside that process would
// fail-fast (one event loop per process). Only the manual live mode and the
// offline `replay` mode read files; everything else stays in-memory. Offline
// tests and CI never execute this path with real network.

///|
#borrow(path)
extern "c" fn mw_eval_read_file(path : Bytes, path_len : Int32) -> Bytes = "moonwiki_eval_read_file"

///|
fn eval_i32_at(bytes : Bytes, offset : Int32) -> Int32 {
  let b0 = bytes[offset].to_int()
  let b1 = bytes[offset + 1].to_int()
  let b2 = bytes[offset + 2].to_int()
  let b3 = bytes[offset + 3].to_int()
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

///|
/// Read a UTF-8 text file synchronously. Errors are `Result`, never panics.
fn read_text_sync(path : String) -> Result[String, String] {
  let path_bytes = @encoding/utf8.encode(path)
  let frame = mw_eval_read_file(path_bytes, path_bytes.length())
  if frame.length() < 8 {
    return Err("file read returned a malformed frame")
  }
  let status = eval_i32_at(frame, 0)
  let len = eval_i32_at(frame, 4)
  if status != 0 {
    if status == 1 {
      return Err("file not found: " + path)
    }
    return Err("cannot read file: " + path)
  }
  if len < 0 || 8 + len > frame.length() {
    return Err("file read returned a malformed frame")
  }
  let payload = frame.clamped_view(start=8, end=8 + len).to_owned()
  match (Some(@encoding/utf8.decode(payload)) catch { _ => None }) {
    Some(text) => Ok(text)
    None => Err("file is not valid UTF-8: " + path)
  }
}
