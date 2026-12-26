///|
pub let workspace_state_relative : String = ".moonwiki/state.json"

///|
pub let workspace_state_max_bytes : Int32 = 4_194_304

///|
#derive(Eq, Debug)
pub enum StateFileError {
  Io(String)
  TooLarge(String, Int32, Int64)
  NotUtf8(String)
  InvalidContent(String)
}

///|
pub fn StateFileError::message(self : StateFileError) -> String {
  match self {
    Io(detail) => "cannot read workspace state: " + detail
    TooLarge(path, max_bytes, actual_bytes) =>
      "workspace state exceeds the byte budget: " +
      path +
      " (" +
      actual_bytes.to_string() +
      " > " +
      max_bytes.to_string() +
      ")"
    NotUtf8(path) => "workspace state is not valid UTF-8: " + path
    InvalidContent(detail) => "invalid workspace state content: " + detail
  }
}

///|
fn state_file_path(root : String) -> Result[String, StateFileError] {
  if root.length() == 0 {
    return Err(InvalidContent("workspace root must not be empty"))
  }
  match resolve_under(root, workspace_state_relative) {
    Ok(path) => Ok(path)
    Err(e) => Err(Io(e.message()))
  }
}

///|
fn contains_carriage_return(text : String) -> Bool {
  for c in text {
    if c == '\r' {
      return true
    }
  }
  false
}

///|
pub async fn read_state_file(
  root : String,
  max_bytes~ : Int32 = workspace_state_max_bytes,
) -> Result[String?, StateFileError] {
  if max_bytes < 0 {
    return Err(InvalidContent("state byte budget must not be negative"))
  }
  let path = match state_file_path(root) {
    Ok(path) => path
    Err(e) => return Err(e)
  }
  let exists = @fs.exists(path) catch { err => return Err(Io(err.to_string())) }
  if !exists {
    return Ok(None)
  }
  let size = @fs.file_size(path) catch {
    err => return Err(Io(err.to_string()))
  }
  if size > max_bytes.to_int64() {
    return Err(TooLarge(path, max_bytes, size))
  }
  let bytes = @fs.read_binary(path) catch {
    err => return Err(Io(err.to_string()))
  }
  let text = match (Some(@utf8.decode(bytes)) catch { _ => None }) {
    Some(value) => value
    None => return Err(NotUtf8(path))
  }
  if text.length() == 0 {
    return Err(InvalidContent("workspace state file is empty: " + path))
  }
  if text.contains_code_unit(0) {
    return Err(InvalidContent("workspace state contains a NUL byte: " + path))
  }
  if contains_carriage_return(text) {
    return Err(
      InvalidContent("workspace state must use LF line endings, not CRLF/CR"),
    )
  }
  Ok(Some(text))
}

///|
pub fn state_file_digest(text : String) -> String {
  content_digest(text)
}
