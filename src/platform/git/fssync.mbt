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
