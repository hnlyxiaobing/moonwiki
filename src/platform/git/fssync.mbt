///|
/// Synchronous filesystem primitives for the *remote* git cache.
///
/// The frozen `GitAccess::prepare` is synchronous, so the remote path cannot
/// use `platform/local`'s async filesystem API. These thin wrappers call the
/// native stub directly: create directory trees, remove trees, rename, write a
/// file, test existence, and measure a tree (bytes + file count, never
/// following symlinks / reparse points).
///
/// Every path handled here is a *trusted* cache path computed with
/// `remote_cache_path` (under the user cache directory, or under an explicitly
/// injected test root); no repository-controlled path is ever passed in. None
/// of these functions touches credentials.

///|
/// `moonwiki_fs_call` operation codes (mirrored in `stub.c`).
const FS_OP_ENSURE_DIR : Int32 = 0

///|
const FS_OP_REMOVE_TREE : Int32 = 1

///|
const FS_OP_RENAME : Int32 = 2

///|
const FS_OP_WRITE_FILE : Int32 = 3

///|
const FS_OP_EXISTS : Int32 = 4

///|
const FS_OP_CHMOD_PRIVATE : Int32 = 5

///|
/// Path status returned by the native call.
const FS_OK : Int32 = 0

///|
const FS_PRESENT : Int32 = 1

///|
/// Size of the `moonwiki_fs_measure` frame: status, int64 bytes, file count.
const MEASURE_FRAME : Int32 = 16

///|
/// Native synchronous filesystem call. `arg` carries the target path of a
/// rename or the bytes of a file write.
#borrow(path, arg)
extern "c" fn moonwiki_fs_call(
  op : Int32,
  path : Bytes,
  path_len : Int32,
  arg : Bytes,
  arg_len : Int32,
) -> Int32 = "moonwiki_fs_call"

///|
/// Native recursive measurement of a directory tree (16-byte frame).
#borrow(path)
extern "c" fn moonwiki_fs_measure(path : Bytes, path_len : Int32) -> Bytes = "moonwiki_fs_measure"

///|
/// One filesystem call; `arg` is the rename target or file content.
fn fs_call(op : Int32, path : String, arg : String) -> Int32 {
  let path_bytes = @encoding/utf8.encode(path)
  let arg_bytes = @encoding/utf8.encode(arg)
  moonwiki_fs_call(
    op,
    path_bytes,
    path_bytes.length(),
    arg_bytes,
    arg_bytes.length(),
  )
}

///|
/// Create `path` (and every missing parent) as a private directory tree.
fn fs_ensure_dir(path : String) -> Result[Unit, @spi.SpiError] {
  if fs_call(FS_OP_ENSURE_DIR, path, "") == FS_OK {
    Ok(())
  } else {
    Err(
      make_remote_failure(
        CacheUnavailable,
        "cannot create the git cache directory " + path,
      ),
    )
  }
}

///|
/// Recursively remove `path`; a missing path is not an error. Failures are
/// swallowed because this is the best-effort isolation/cleanup path (a stale
/// directory is re-validated on the next prepare).
fn fs_remove_tree(path : String) -> Unit {
  let _ = fs_call(FS_OP_REMOVE_TREE, path, "")
}

///|
/// Atomically rename `from` to `to` on the same volume.
fn fs_rename(from : String, to : String) -> Result[Unit, @spi.SpiError] {
  if fs_call(FS_OP_RENAME, from, to) == FS_OK {
    Ok(())
  } else {
    Err(
      make_remote_failure(
        CacheUnavailable,
        "cannot move the git cache into place (" + from + " -> " + to + ")",
      ),
    )
  }
}

///|
/// Write a file with owner-private permissions where the platform supports it
/// (POSIX `0600`; Windows inherits the per-user cache directory ACL).
fn fs_write_file(
  path : String,
  content : String,
) -> Result[Unit, @spi.SpiError] {
  if fs_call(FS_OP_WRITE_FILE, path, content) == FS_OK {
    Ok(())
  } else {
    Err(
      make_remote_failure(
        CacheUnavailable,
        "cannot write the git cache file " + path,
      ),
    )
  }
}

///|
/// `true` when the path exists (file or directory).
fn fs_exists(path : String) -> Bool {
  fs_call(FS_OP_EXISTS, path, "") == FS_PRESENT
}

///|
/// Mark a file owner-private and executable (POSIX `0700`).
///
/// The POSIX askpass helper is invoked through a shell and therefore needs the
/// execute bit; on Windows this is a no-op (the file is a `cmd` script in the
/// per-user cache directory and contains no secret anyway).
fn fs_make_private_executable(path : String) -> Result[Unit, @spi.SpiError] {
  if fs_call(FS_OP_CHMOD_PRIVATE, path, "") == FS_OK {
    Ok(())
  } else {
    Err(
      make_remote_failure(
        CacheUnavailable,
        "cannot make the askpass helper private/executable at " + path,
      ),
    )
  }
}

///|
/// Byte/file count of a cache tree (symlinks and reparse points are skipped).
priv struct TreeUsage {
  bytes : Int64
  files : Int32
}

///|
/// Measure a cache tree; a missing tree is zero-sized rather than an error, so
/// the limit check never races the clone.
fn fs_measure_tree(path : String) -> Result[TreeUsage, @spi.SpiError] {
  let encoded = @encoding/utf8.encode(path)
  let frame = moonwiki_fs_measure(encoded, encoded.length())
  if frame.length() < MEASURE_FRAME {
    return Err(
      make_remote_failure(
        CacheUnavailable,
        "git cache measurement returned a truncated frame",
      ),
    )
  }
  let status = i32_at_frame(frame, 0)
  if status != FS_OK {
    return Ok(TreeUsage::{ bytes: 0L, files: 0, })
  }
  Ok(TreeUsage::{
    bytes: i64_at_frame(frame, 4),
    files: i32_at_frame(frame, 12),
  })
}

///|
/// Read a little-endian `int32` from a frame.
fn i32_at_frame(bytes : Bytes, offset : Int32) -> Int32 {
  let b0 = bytes[offset].to_int()
  let b1 = bytes[offset + 1].to_int()
  let b2 = bytes[offset + 2].to_int()
  let b3 = bytes[offset + 3].to_int()
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

///|
/// Read a little-endian `int64` from a frame.
fn i64_at_frame(bytes : Bytes, offset : Int32) -> Int64 {
  let mut acc : Int64 = 0L
  let mut shift = 0
  while shift < 64 {
    acc = acc | (bytes[offset + shift / 8].to_int().to_int64() << shift)
    shift = shift + 8
  }
  acc
}

// ---------------------------------------------------------------------------
// Local directory snapshot scan/read (ADR-015)
// ---------------------------------------------------------------------------

///|
/// Status returned by the native local-directory existence/directory check.
const LOCAL_DIR_OK : Int32 = 0

///|
const LOCAL_DIR_MISSING : Int32 = 1

///|
const LOCAL_DIR_NOT_DIR : Int32 = 2

///|
const LOCAL_DIR_ERROR : Int32 = 3

///|
/// Native scan status codes (mirrored in `stub.c`).
const LOCAL_SCAN_OK : Int32 = 0

///|
const LOCAL_SCAN_MISSING : Int32 = 1

///|
const LOCAL_SCAN_NOT_DIR : Int32 = 2

///|
const LOCAL_SCAN_ERROR : Int32 = 3

///|
const LOCAL_SCAN_TOO_LARGE : Int32 = 4

///|
/// One scanned regular file: repository-relative UTF-8 path (`/` separated),
/// size in bytes and the 16-hex lowercase FNV-1a digest of its raw bytes.
priv struct LocalScanEntry {
  path : String
  size : Int32
  digest : String
}

///|
/// Complete scan result plus the count of safely skipped unrepresentable /
/// invalid-path entries.
priv struct LocalScanResult {
  entries : Array[LocalScanEntry]
  skipped : Int32
}

///|
/// Failure classes of the synchronous local-directory helpers.
priv enum LocalFsFailure {
  LocalFsMissing
  LocalFsNotDirectory
  LocalFsTooLarge
  LocalFsIo
  LocalFsMalformed
}

///|
/// Result of one bounded local file read.
priv struct LocalReadBytes {
  content : Array[Byte]
}

///|
/// Native synchronous root check: 0 directory, 1 missing, 2 not a directory,
/// 3 other error. Never follows credentials and echoes no diagnostic text.
#borrow(root)
extern "c" fn moonwiki_local_stat(root : Bytes, root_len : Int32) -> Int32 = "moonwiki_local_stat"

///|
/// Native synchronous recursive scan of a local directory. The framed result is
/// documented in `stub.c`; paths are sorted UTF-8 relative paths, digests are
/// the `@local.content_digest_bytes` FNV-1a 64-bit value.
#borrow(root)
extern "c" fn moonwiki_local_scan(root : Bytes, root_len : Int32) -> Bytes = "moonwiki_local_scan"

///|
/// Native synchronous bounded read of one relative file path under `root`.
#borrow(root, rel)
extern "c" fn moonwiki_local_read(
  root : Bytes,
  root_len : Int32,
  rel : Bytes,
  rel_len : Int32,
  byte_limit : Int32,
) -> Bytes = "moonwiki_local_read"

///|
/// Status of a candidate local snapshot root (`Ok` when it is a directory).
fn local_dir_status(path : String) -> LocalFsFailure? {
  let encoded = @encoding/utf8.encode(path)
  let status = moonwiki_local_stat(encoded, encoded.length())
  match status {
    LOCAL_DIR_OK => None
    LOCAL_DIR_MISSING => Some(LocalFsMissing)
    LOCAL_DIR_NOT_DIR => Some(LocalFsNotDirectory)
    LOCAL_DIR_ERROR => Some(LocalFsIo)
    _ => Some(LocalFsIo)
  }
}

///|
/// Scan a local directory with the native synchronous stub.
fn local_scan_dir(root : String) -> Result[LocalScanResult, LocalFsFailure] {
  let encoded = @encoding/utf8.encode(root)
  let frame = moonwiki_local_scan(encoded, encoded.length())
  if frame.length() < 16 {
    return Err(LocalFsMalformed)
  }
  let status = i32_at_frame(frame, 0)
  match status {
    LOCAL_SCAN_OK => ()
    LOCAL_SCAN_MISSING => return Err(LocalFsMissing)
    LOCAL_SCAN_NOT_DIR => return Err(LocalFsNotDirectory)
    LOCAL_SCAN_TOO_LARGE => return Err(LocalFsTooLarge)
    LOCAL_SCAN_ERROR => return Err(LocalFsIo)
    _ => return Err(LocalFsMalformed)
  }
  let count = i32_at_frame(frame, 4)
  let skipped = i32_at_frame(frame, 8)
  let payload_len = i32_at_frame(frame, 12)
  if count < 0 ||
    skipped < 0 ||
    payload_len < 0 ||
    16 + payload_len > frame.length() {
    return Err(LocalFsMalformed)
  }
  let end = 16 + payload_len
  let entries : Array[LocalScanEntry] = []
  let mut off = 16
  let mut i = 0
  while i < count {
    if off + 24 > end {
      return Err(LocalFsMalformed)
    }
    let path_len = i32_at_frame(frame, off)
    let size = i32_at_frame(frame, off + 4)
    if path_len <= 0 || size < 0 || off + 24 + path_len > end {
      return Err(LocalFsMalformed)
    }
    let digest_bytes = frame
      .clamped_view(start=off + 8, end=off + 24)
      .to_owned()
    let digest = match decode_utf8_local(digest_bytes) {
      Some(text) => text
      None => return Err(LocalFsMalformed)
    }
    let path_bytes = frame
      .clamped_view(start=off + 24, end=off + 24 + path_len)
      .to_owned()
    let path = match decode_utf8_local(path_bytes) {
      Some(text) => text
      None => return Err(LocalFsMalformed)
    }
    entries.push(LocalScanEntry::{ path, size, digest, })
    off = off + 24 + path_len
    i = i + 1
  }
  Ok(LocalScanResult::{ entries, skipped, })
}

///|
/// Bounded synchronous read through the native stub.
fn local_read_bytes(
  root : String,
  rel : String,
  byte_limit : Int32,
) -> Result[LocalReadBytes, LocalFsFailure] {
  let root_bytes = @encoding/utf8.encode(root)
  let rel_bytes = @encoding/utf8.encode(rel)
  let frame = moonwiki_local_read(
    root_bytes,
    root_bytes.length(),
    rel_bytes,
    rel_bytes.length(),
    byte_limit,
  )
  if frame.length() < 12 {
    return Err(LocalFsMalformed)
  }
  let status = i32_at_frame(frame, 0)
  match status {
    LOCAL_SCAN_OK => ()
    LOCAL_SCAN_MISSING => return Err(LocalFsMissing)
    LOCAL_SCAN_NOT_DIR => return Err(LocalFsNotDirectory)
    LOCAL_SCAN_TOO_LARGE => return Err(LocalFsTooLarge)
    LOCAL_SCAN_ERROR => return Err(LocalFsIo)
    _ => return Err(LocalFsMalformed)
  }
  // The truncation flag is derived from the snapshot entry size by the caller
  // (matching the git cat-file semantics); the native frame still carries it.
  let _ = i32_at_frame(frame, 4)
  let data_len = i32_at_frame(frame, 8)
  if data_len < 0 || 12 + data_len > frame.length() {
    return Err(LocalFsMalformed)
  }
  let content = frame
    .clamped_view(start=12, end=12 + data_len)
    .to_owned()
    .to_array()
  Ok(LocalReadBytes::{ content, })
}

///|
/// Decode bytes as strict UTF-8; `None` on invalid input.
fn decode_utf8_local(bytes : Bytes) -> String? {
  Some(@encoding/utf8.decode(bytes)) catch {
    _ => None
  }
}
