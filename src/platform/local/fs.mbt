// platform/local: filesystem primitives.
//
// All writes go through a same-directory temporary file plus an atomic
// rename, so a crash never leaves a half-written target visible. This module
// is an internal implementation detail; it is not a public Port/SPI.

///|
/// Errors returned by the filesystem helpers.
///
/// Every expected failure is a `Result`; this module never panics on IO or
/// validation errors. `message` renders a stable, actionable diagnostic.
#derive(Eq, Debug)
pub enum FsError {
  /// An OS-level failure; carries the platform error text.
  Io(String)
  /// The target path is empty or contains a NUL byte.
  NotSafePath(String)
  /// `overwrite = false` and the target already exists.
  AlreadyExists(String)
  /// The file exceeds the caller's byte budget.
  TooLarge(String, Int32, Int64)
}

///|
/// Render a stable, human-readable diagnostic for the error.
pub fn FsError::message(self : FsError) -> String {
  match self {
    Io(detail) => "filesystem error: " + detail
    NotSafePath(reason) => "unsafe target path: " + reason
    AlreadyExists(path) => "target already exists: " + path
    TooLarge(path, max_bytes, actual_bytes) =>
      "file exceeds byte budget: " +
      path +
      " (" +
      actual_bytes.to_string() +
      " > " +
      max_bytes.to_string() +
      ")"
  }
}

///|
/// Resolve a caller-supplied safe relative path under a trusted root.
///
/// `relative` is normalized by [`normalize`] first, so `..`, absolute paths,
/// drive letters, UNC paths and Windows reserved names are rejected before a
/// filesystem operation is attempted. `root` is trusted configuration (an
/// output directory chosen by the user), not repository content.
pub fn resolve_under(
  root : String,
  relative : String,
) -> Result[String, PathError] {
  let rel = match normalize(relative) {
    Ok(r) => r
    Err(e) => return Err(e)
  }
  if root.length() == 0 {
    return Err(Empty)
  }
  let base = if root.has_suffix("/") || root.has_suffix("\\") {
    root[:root.length() - 1].to_owned()
  } else {
    root
  }
  Ok(base + "/" + rel)
}

///|
/// Write `content` bytes to `path` atomically.
///
/// The content is first written to the sibling temporary file
/// `<path>.moonwiki-tmp` with `sync = Full`, then renamed onto `path`:
///
/// - `overwrite = false` (default) fails with [`FsError::AlreadyExists`] when
///   the target already exists, leaving the original untouched;
/// - `overwrite = true` atomically replaces the target (explicit overwrite
///   semantics; the old content is gone once the rename succeeds);
/// - on any failure the temporary file is removed, so no partial target and
///   no stray sibling is left behind.
///
/// The bytes are written verbatim on every platform (no newline translation),
/// which is what lets the artifact writers guarantee the LF/UTF-8 contract.
/// The parent directory must already exist; this function never creates it.
///
/// Concurrency contract: the temporary name is fixed (`<path>.moonwiki-tmp`),
/// so the caller MUST hold the [`WorkspaceLock`] for the target tree. Two
/// concurrent writers to the same target are not supported; use one lock
/// holder per workspace. A stale temporary file left by a crash is simply
/// truncated by the next write.
pub async fn atomic_write_bytes(
  path : String,
  content : Bytes,
  overwrite~ : Bool = false,
) -> Result[Unit, FsError] {
  if path.length() == 0 {
    return Err(NotSafePath("target path is empty"))
  }
  if path.contains_code_unit(0) {
    return Err(NotSafePath("target path contains a NUL byte"))
  }
  if !overwrite {
    let exists = @fs.exists(path) catch {
      err => return Err(Io(err.to_string()))
    }
    if exists {
      return Err(AlreadyExists(path))
    }
  }
  let tmp = path + ".moonwiki-tmp"
  @fs.write_binary(
    tmp,
    content,
    create_mode=@fs.CreateOrTruncate,
    sync=@fs.Full,
  ) catch {
    err => {
      remove_quietly(tmp)
      return Err(Io(err.to_string()))
    }
  }
  @fs.rename(tmp, path, replace=overwrite) catch {
    err => {
      remove_quietly(tmp)
      let exists = @fs.exists(path) catch { _ => false }
      if !overwrite && exists {
        return Err(AlreadyExists(path))
      }
      return Err(Io(err.to_string()))
    }
  }
  Ok(())
}

///|
/// Write `content` to `path` atomically.
///
/// The content is first written to the sibling temporary file
/// `<path>.moonwiki-tmp` with `sync = Full`, then renamed onto `path`:
///
/// - `overwrite = false` (default) fails with [`FsError::AlreadyExists`] when
///   the target already exists, leaving the original untouched;
/// - `overwrite = true` atomically replaces the target (explicit overwrite
///   semantics; the old content is gone once the rename succeeds);
/// - on any failure the temporary file is removed, so no partial target and
///   no stray sibling is left behind.
///
/// The parent directory must already exist; this function never creates it.
///
/// Concurrency contract: the temporary name is fixed (`<path>.moonwiki-tmp`),
/// so the caller MUST hold the [`WorkspaceLock`] for the target tree. Two
/// concurrent writers to the same target are not supported; use one lock
/// holder per workspace. A stale temporary file left by a crash is simply
/// truncated by the next write.
pub async fn atomic_write_text(
  path : String,
  content : String,
  overwrite~ : Bool = false,
) -> Result[Unit, FsError] {
  atomic_write_bytes(path, @utf8.encode(content), overwrite~)
}

///|
/// Read a text file, rejecting files larger than `max_bytes`.
///
/// The byte count is checked before decoding, so an oversized file fails with
/// [`FsError::TooLarge`] instead of being loaded. Expected failures never
/// panic.
pub async fn read_text_bounded(
  path : String,
  max_bytes : Int32,
) -> Result[String, FsError] {
  if max_bytes < 0 {
    return Err(NotSafePath("byte budget must not be negative"))
  }
  match read_head(path, max_bytes) {
    Ok((bytes, truncated, size)) =>
      if truncated {
        Err(TooLarge(path, max_bytes, size))
      } else {
        Ok(@utf8.decode_lossy(bytes))
      }
    Err(e) => Err(e)
  }
}

///|
/// Decode the first `limit` bytes of a file as UTF-8 text and report whether
/// the file was longer than `limit`. Used by the process wrapper for bounded
/// stdout/stderr capture.
///
/// A cut in the middle of a multi-byte sequence is decoded with the standard
/// lossy replacement, so the result is always valid UTF-8.
pub async fn read_text_head(
  path : String,
  limit : Int32,
) -> Result[(String, Bool), FsError] {
  if limit <= 0 {
    return Err(NotSafePath("capture limit must be positive"))
  }
  match read_head(path, limit) {
    Ok((bytes, truncated, _)) => Ok((@utf8.decode_lossy(bytes), truncated))
    Err(e) => Err(e)
  }
}

///|
/// Read at most `limit` bytes from `path`.
///
/// Returns `(bytes, truncated, actual_size)`. The in-memory buffer is bounded
/// by `limit`; the remainder, if any, is never read.
async fn read_head(
  path : String,
  limit : Int32,
) -> Result[(Bytes, Bool, Int64), FsError] {
  let size = @fs.file_size(path) catch {
    err => return Err(Io(err.to_string()))
  }
  let limit_i64 = limit.to_int64()
  if size <= limit_i64 {
    let bytes = @fs.read_binary(path) catch {
      err => return Err(Io(err.to_string()))
    }
    return Ok((bytes, false, size))
  }
  let bytes = try {
    let file = @fs.open(path, mode=@fs.ReadOnly, create_mode=@fs.OpenExisting)
    defer file.close()
    file.read_exactly(limit)
  } catch {
    err => return Err(Io(err.to_string()))
  }
  Ok((bytes, true, size))
}

///|
/// Best-effort removal used only for cleanup paths; failures are ignored so a
/// cleanup error never masks the original error.
async fn remove_quietly(path : String) -> Unit {
  @fs.remove(path, allow_missing=true) catch {
    _ => ()
  }
}
