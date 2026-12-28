///|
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
const FS_OK : Int32 = 0

///|
const FS_PRESENT : Int32 = 1

///|
const MEASURE_FRAME : Int32 = 16

///|
#borrow(path, arg)
extern "c" fn moonwiki_fs_call(
  op : Int32,
  path : Bytes,
  path_len : Int32,
  arg : Bytes,
  arg_len : Int32,
) -> Int32 = "moonwiki_fs_call"

///|
#borrow(path)
extern "c" fn moonwiki_fs_measure(path : Bytes, path_len : Int32) -> Bytes = "moonwiki_fs_measure"

///|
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
fn fs_remove_tree(path : String) -> Unit {
  let _ = fs_call(FS_OP_REMOVE_TREE, path, "")
}

///|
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
fn fs_exists(path : String) -> Bool {
  fs_call(FS_OP_EXISTS, path, "") == FS_PRESENT
}

///|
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
priv struct TreeUsage {
  bytes : Int64
  files : Int32
}

///|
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
#borrow(parent, prefix)
extern "c" fn moonwiki_fs_unique_dir(
  parent : Bytes,
  parent_len : Int32,
  prefix : Bytes,
  prefix_len : Int32,
) -> Bytes = "moonwiki_fs_unique_dir"

///|
#borrow(path)
extern "c" fn moonwiki_fs_lock_acquire(path : Bytes, path_len : Int32) -> Bytes = "moonwiki_fs_lock_acquire"

///|
#borrow(token)
extern "c" fn moonwiki_fs_lock_release(
  token : Bytes,
  token_len : Int32,
) -> Int32 = "moonwiki_fs_lock_release"

///|
priv struct CacheLock {
  token : Bytes
}

///|
fn fs_make_unique_dir(
  parent : String,
  prefix : String,
) -> Result[String, @spi.SpiError] {
  let pb = @encoding/utf8.encode(parent)
  let kb = @encoding/utf8.encode(prefix)
  let frame = moonwiki_fs_unique_dir(pb, pb.length(), kb, kb.length())
  if frame.length() < 8 || i32_at_frame(frame, 0) != FS_OK {
    return Err(
      make_remote_failure(
        CacheUnavailable,
        "cannot allocate a unique temporary directory under " + parent,
      ),
    )
  }
  let len = i32_at_frame(frame, 4)
  if len < 0 || 8 + len > frame.length() {
    return Err(
      make_remote_failure(
        CacheUnavailable,
        "unique directory allocation returned a truncated frame",
      ),
    )
  }
  let raw = frame.clamped_view(start=8, end=8 + len).to_owned()
  Ok(@encoding/utf8.decode_lossy(raw))
}

///|
fn fs_lock_acquire(path : String) -> Result[CacheLock, @spi.SpiError] {
  let pb = @encoding/utf8.encode(path)
  let frame = moonwiki_fs_lock_acquire(pb, pb.length())
  if frame.length() < 16 || i32_at_frame(frame, 0) != FS_OK {
    return Err(
      make_remote_failure(
        CacheUnavailable,
        "cannot acquire the cross-process cache lock " + path,
      ),
    )
  }
  Ok(CacheLock::{ token: frame, })
}

///|
fn fs_lock_release(lock : CacheLock) -> Unit {
  let _ = moonwiki_fs_lock_release(lock.token, lock.token.length())
}

///|
fn i32_at_frame(bytes : Bytes, offset : Int32) -> Int32 {
  let b0 = bytes[offset].to_int()
  let b1 = bytes[offset + 1].to_int()
  let b2 = bytes[offset + 2].to_int()
  let b3 = bytes[offset + 3].to_int()
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

///|
fn i64_at_frame(bytes : Bytes, offset : Int32) -> Int64 {
  let mut acc : Int64 = 0L
  let mut shift = 0
  while shift < 64 {
    acc = acc | (bytes[offset + shift / 8].to_int().to_int64() << shift)
    shift = shift + 8
  }
  acc
}

///|
const LOCAL_DIR_OK : Int32 = 0

///|
const LOCAL_DIR_MISSING : Int32 = 1

///|
const LOCAL_DIR_NOT_DIR : Int32 = 2

///|
const LOCAL_DIR_ERROR : Int32 = 3

///|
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
priv struct LocalScanEntry {
  path : String
  size : Int32
  digest : String
}

///|
priv struct LocalScanResult {
  entries : Array[LocalScanEntry]
  skipped : Int32
}

///|
priv enum LocalFsFailure {
  LocalFsMissing
  LocalFsNotDirectory
  LocalFsTooLarge
  LocalFsIo
  LocalFsMalformed
}

///|
priv struct LocalReadBytes {
  content : Array[Byte]
}

///|
#borrow(root)
extern "c" fn moonwiki_local_stat(root : Bytes, root_len : Int32) -> Int32 = "moonwiki_local_stat"

///|
#borrow(root)
extern "c" fn moonwiki_local_scan(root : Bytes, root_len : Int32) -> Bytes = "moonwiki_local_scan"

///|
#borrow(root, rel)
extern "c" fn moonwiki_local_read(
  root : Bytes,
  root_len : Int32,
  rel : Bytes,
  rel_len : Int32,
  byte_limit : Int32,
) -> Bytes = "moonwiki_local_read"

///|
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
fn decode_utf8_local(bytes : Bytes) -> String? {
  Some(@encoding/utf8.decode(bytes)) catch {
    _ => None
  }
}
