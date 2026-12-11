// platform/local: bounded, strict persistence reader for `.moonwiki/state.json`.
//
// Division of responsibilities (architecture sections 5.6, 7.1 and 7.2):
//
//   * this module owns the *mechanism*: the workspace-relative location, a
//     bounded/safe read of the exact bytes, and the FNV-1a content digest the
//     durable publish transaction already records for every target;
//   * `api/session/state.mbt` owns the *schema* (v1 types, canonical JSON,
//     corruption/version detection and the rebuild policy wording);
//   * the *atomic write* path is the durable publish transaction in
//     `publish_txn.mbt`: the state target is staged with every other artifact
//     and renamed into place LAST, so this module deliberately exposes no write
//     helper that could bypass that ordering.
//
// The reader is intentionally stricter than a generic text read: product state
// is UTF-8/LF by contract (architecture section 5.6), so invalid UTF-8, NUL
// bytes and CR characters are reported as corruption instead of being decoded
// lossily and silently rewritten.

///|
/// The workspace-relative location of the generation state file
/// (architecture section 7.1 / product-spec section 5.2).
pub let workspace_state_relative : String = ".moonwiki/state.json"

///|
/// The default byte cap for one state file.
///
/// The state records one entry per planned page; a cap keeps a hostile or
/// corrupted file from being loaded into memory unboundedly. It is generous
/// (four mebibytes) so even very large monorepo plans fit.
pub let workspace_state_max_bytes : Int32 = 4_194_304

///|
/// Errors returned by the state-file reader.
///
/// Every expected failure is a `Result`; the reader never panics and never
/// partially decodes a file.
#derive(Eq, Debug)
pub enum StateFileError {
  /// An OS-level failure; carries the platform error text.
  Io(String)
  /// The file exceeds the caller's byte budget.
  TooLarge(String, Int32, Int64)
  /// The bytes are not valid UTF-8.
  NotUtf8(String)
  /// The file violates the UTF-8/LF state contract (empty, NUL byte or CR).
  InvalidContent(String)
}

///|
/// Render a stable, human-readable diagnostic for the error.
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
/// Concatenate a trusted workspace root and the state-relative path.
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
/// Whether `text` contains a carriage return.
///
/// Kept local (instead of reusing `is_lf_only`) so the diagnostic can name the
/// exact contract that was violated; the predicate is identical.
fn contains_carriage_return(text : String) -> Bool {
  for c in text {
    if c == '\r' {
      return true
    }
  }
  false
}

///|
/// Read `.moonwiki/state.json` under `root`.
///
/// Returns `Ok(None)` when the file does not exist (a fresh workspace: the next
/// publish creates it as its terminal marker). An existing file is read at most
/// `max_bytes` bytes, must decode as strict UTF-8, and must not contain NUL or
/// CR characters. The schema itself is parsed by the api layer; this function
/// never guesses at or rewrites the content.
///
/// `max_bytes` exists for deterministic tests of the size bound; production
/// callers use the default cap.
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
/// The integrity digest of state text.
///
/// This is the same FNV-1a 64-bit value the durable publish transaction records
/// for every staged target (`content_digest` over the exact UTF-8 bytes). A
/// caller that holds the digest the transaction committed can therefore compare
/// it with the on-disk state and report a hash mismatch instead of trusting a
/// tampered file (architecture section 7.2).
pub fn state_file_digest(text : String) -> String {
  content_digest(text)
}
