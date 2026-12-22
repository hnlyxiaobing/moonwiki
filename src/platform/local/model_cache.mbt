// platform/local: owner-only model response cache storage.
//
// Architecture §7.3 requires the model response cache to live outside the
// analyzed repository (under the user's OS cache directory), to use owner-only
// permissions, to reject symlink/reparse-point traversal below the cache root,
// and to use put-if-absent semantics. This module owns only the storage
// mechanism; `api/session` owns the complete identity key and strict cache
// record schema (architecture §7.3), and `app/usecases` treats cache hits and
// misses as an optimization around the budget boundary.
//
// The synchronous wrappers use the same one-shot event-loop bridge as the
// synchronous HTTP client; like every synchronous provider/cache bridge they
// must not be called from inside an async context.

///|
/// Maximum accepted size of one cache entry (16 MiB). The whole page prompt is
/// part of the complete identity key, so the limit is generous while still
/// bounding a corrupt or hostile cache file before it is decoded.
pub let model_cache_max_entry_bytes : Int32 = 16_777_216

///|
/// Errors returned by the model cache storage helpers.
#derive(Eq, Debug)
pub enum ModelCacheError {
  /// The cache root path is empty or contains an unsafe character/segment.
  InvalidRoot(String)
  /// The cache key is not the fixed 16-lowercase-hex locator shape.
  InvalidKey(String)
  /// A path below the cache root crosses a symlink or reparse point, or has
  /// the wrong file type.
  UnsafePath(String)
  /// An OS-level filesystem failure; never includes cache entry contents.
  Io(String)
}

///|
/// Render a stable, human-readable diagnostic for the error.
pub fn ModelCacheError::message(self : ModelCacheError) -> String {
  match self {
    InvalidRoot(reason) => "invalid model cache root: " + reason
    InvalidKey(reason) => "invalid model cache key: " + reason
    UnsafePath(reason) => "unsafe model cache path: " + reason
    Io(detail) => "model cache IO error: " + detail
  }
}

///|
/// Result of one cache lookup.
///
/// `Corrupt` and `Unavailable` are both cache misses at the caller: cache
/// contents are untrusted and a failure to read them must never fail a model
/// run (architecture §7.3). The caller surfaces a fixed warning and proceeds.
#derive(Eq, Debug)
pub enum ModelCacheRead {
  /// A safe regular file exists; its UTF-8 content is returned verbatim for
  /// the caller's strict schema/identity validation.
  Hit(String)
  /// No entry exists (or the cache root does not exist yet).
  Miss
  /// An entry or path component exists but is corrupt, oversized, or unsafe.
  Corrupt(String)
  /// The cache root or entry could not be accessed.
  Unavailable(String)
}

///|
/// Result of one put-if-absent cache store.
///
/// An existing entry is never overwritten: `AlreadyExists` is the required
/// conflict outcome (architecture §7.3 "put-if-absent; 冲突不覆盖并记录").
#derive(Eq, Debug)
pub enum ModelCacheWrite {
  /// The entry was committed atomically without replacing an existing file.
  Stored
  /// The target already exists; the existing entry was left untouched.
  AlreadyExists
  /// The entry could not be written; this is a cache miss/optimization only.
  Failed(String)
}

///|
/// Resolve the default per-user model cache root:
/// `<user cache dir>/moonwiki/model-cache`.
pub fn default_model_cache_root() -> Result[String, ModelCacheError] {
  match UserDirs::resolve(None) {
    Ok(dirs) => Ok(dirs.cache_dir() + "/moonwiki/model-cache")
    Err(e) => Err(Io(e.message()))
  }
}

///|
/// Resolve the default per-user deterministic compiler cache root:
/// `<user cache dir>/moonwiki/deterministic-cache` (ADR-033 Phase 4). Stored
/// outside the analyzed repository with the same owner-only mechanics as the
/// model response cache.
pub fn default_deterministic_cache_root() -> Result[String, ModelCacheError] {
  match UserDirs::resolve(None) {
    Ok(dirs) => Ok(dirs.cache_dir() + "/moonwiki/deterministic-cache")
    Err(e) => Err(Io(e.message()))
  }
}

///|
/// Validate and normalize a trusted cache root path (forward slashes, no
/// trailing separator except a root). The root is user configuration or a test
/// directory, never repository-controlled content.
fn normalize_cache_root(root : String) -> Result[String, ModelCacheError] {
  if root.length() == 0 {
    return Err(InvalidRoot("root is empty"))
  }
  if root.contains_code_unit(0) {
    return Err(InvalidRoot("root contains a NUL byte"))
  }
  for c in root {
    if c.to_int() < 0x20 {
      return Err(InvalidRoot("root contains a control character"))
    }
  }
  let unified = root.replace_all(old="\\", new="/")
  for segment in unified.split("/") {
    if segment == ".." {
      return Err(InvalidRoot("root must not contain a '..' segment"))
    }
  }
  let mut end = unified.length()
  while end > 1 && unified.at(end - 1) == 47 {
    end = end - 1
  }
  let cleaned = if end == unified.length() {
    unified
  } else {
    unified[:end].to_owned()
  }
  if cleaned.length() == 0 {
    Err(InvalidRoot("root is empty after normalization"))
  } else {
    Ok(cleaned)
  }
}

///|
/// Validate a 16-lowercase-hex cache locator.
fn normalize_cache_key(key : String) -> Result[String, ModelCacheError] {
  if key.length() != 16 {
    return Err(InvalidKey("key must be 16 lowercase hexadecimal digits"))
  }
  for c in key {
    let code = c.to_int()
    let lower_hex = (code >= 48 && code <= 57) || (code >= 97 && code <= 102)
    if !lower_hex {
      return Err(InvalidKey("key must be 16 lowercase hexadecimal digits"))
    }
  }
  Ok(key)
}

///|
/// Join a root and a relative forward-slash path.
fn cache_join(base : String, relative : String) -> String {
  if base.has_suffix("/") {
    base + relative
  } else {
    base + "/" + relative
  }
}

///|
/// Whether two absolute path strings name the same location (case-insensitive
/// on Windows, after separator normalization).
fn cache_same_path(left : String, right : String) -> Bool {
  cache_same_path_impl(
    left.replace_all(old="\\", new="/"),
    right.replace_all(old="\\", new="/"),
  )
}

///|
/// Windows path comparison is case-insensitive.
#cfg(platform="windows")
fn cache_same_path_impl(left : String, right : String) -> Bool {
  left.equal_ignore_ascii_case(right)
}

///|
/// POSIX path comparison is case-sensitive.
#cfg(not(platform="windows"))
fn cache_same_path_impl(left : String, right : String) -> Bool {
  left == right
}

///|
/// Enforce owner-only permissions on cache directories (POSIX `0700`; on
/// Windows the per-user `%LOCALAPPDATA%` ACL is inherited and mode bits are
/// not applicable).
#cfg(not(platform="windows"))
async fn make_private_dir(path : String) -> Result[Unit, ModelCacheError] {
  @fs.chmod(path, 0o700) catch {
    e =>
      return Err(
        Io(
          "cannot set owner-only permissions on cache directory: " +
          e.to_string(),
        ),
      )
  }
  Ok(())
}

///|
/// Owner-only directory permissions on Windows come from the per-user cache
/// ACL; no extra operation is needed.
#cfg(platform="windows")
fn make_private_dir(_path : String) -> Result[Unit, ModelCacheError] {
  Ok(())
}

///|
/// Enforce owner-only permissions on cache files (POSIX `0600`; Windows uses
/// the inherited per-user ACL).
#cfg(not(platform="windows"))
async fn make_private_file(path : String) -> Result[Unit, ModelCacheError] {
  @fs.chmod(path, 0o600) catch {
    e =>
      return Err(
        Io("cannot set owner-only permissions on cache entry: " + e.to_string()),
      )
  }
  Ok(())
}

///|
/// Owner-only file permissions on Windows use the inherited per-user ACL.
#cfg(platform="windows")
fn make_private_file(_path : String) -> Result[Unit, ModelCacheError] {
  Ok(())
}

///|
/// Best-effort removal of a temporary file.
async fn remove_cache_temp(path : String) -> Unit {
  let _ = @fs.remove(path, allow_missing=true) catch { _ => () }
}

///|
/// Ensure the cache root exists as a real directory, not a symlink/reparse
/// point, and return its canonical real path.
async fn prepare_root_async(root : String) -> Result[String, ModelCacheError] {
  let cleaned = match normalize_cache_root(root) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let exists = @fs.exists(cleaned) catch {
    e => return Err(Io("cannot inspect model cache root: " + e.to_string()))
  }
  if !exists {
    @fs.mkdir(cleaned, permission=0o700, recursive=true, allow_existing=true) catch {
      e => return Err(Io("cannot create model cache root: " + e.to_string()))
    }
  }
  let kind = @fs.kind(cleaned, follow_symlink=false) catch {
    e => return Err(Io("cannot inspect model cache root: " + e.to_string()))
  }
  if kind is SymLink {
    return Err(UnsafePath("cache root is a symlink/reparse point"))
  }
  if !(kind is Directory) {
    return Err(InvalidRoot("cache root is not a directory"))
  }
  let real_root = @fs.realpath(cleaned) catch {
    e => return Err(Io("cannot resolve model cache root: " + e.to_string()))
  }
  match make_private_dir(real_root) {
    Ok(_) => Ok(real_root)
    Err(e) => Err(e)
  }
}

///|
/// Ensure `entries/<shard>` below a canonical cache root exists, each component
/// a real directory, and return the shard directory path.
async fn ensure_shard_dir(
  real_root : String,
  key : String,
) -> Result[String, ModelCacheError] {
  let mut prefix = real_root
  let mut expected = real_root
  let segments = ["entries", key[:2].to_owned()]
  for segment in segments {
    prefix = cache_join(prefix, segment)
    expected = cache_join(expected, segment)
    let exists = @fs.exists(prefix) catch {
      e =>
        return Err(Io("cannot inspect model cache directory: " + e.to_string()))
    }
    if !exists {
      @fs.mkdir(prefix, permission=0o700, recursive=false, allow_existing=true) catch {
        e =>
          return Err(
            Io("cannot create model cache directory: " + e.to_string()),
          )
      }
    }
    let kind = @fs.kind(prefix, follow_symlink=false) catch {
      e =>
        return Err(Io("cannot inspect model cache directory: " + e.to_string()))
    }
    if kind is SymLink {
      return Err(
        UnsafePath("path below cache root crosses a symlink/reparse point"),
      )
    }
    if !(kind is Directory) {
      return Err(
        UnsafePath("path component below cache root is not a directory"),
      )
    }
    let real = @fs.realpath(prefix) catch {
      e =>
        return Err(Io("cannot resolve model cache directory: " + e.to_string()))
    }
    if !cache_same_path(real, expected) {
      return Err(
        UnsafePath("path below cache root crosses a symlink/reparse point"),
      )
    }
    match make_private_dir(real) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  Ok(prefix)
}

///|
/// Inspect an existing cache entry path safely. Returns `Ok(None)` when any
/// component or the final file is missing, `Ok(Some(path))` for a safe regular
/// file, and `Err` when a symlink/reparse point or wrong file type is crossed.
async fn inspect_entry_path(
  real_root : String,
  key : String,
) -> Result[String?, ModelCacheError] {
  let mut prefix = real_root
  let mut expected = real_root
  let segments = ["entries", key[:2].to_owned()]
  for segment in segments {
    prefix = cache_join(prefix, segment)
    expected = cache_join(expected, segment)
    let exists = @fs.exists(prefix) catch {
      e =>
        return Err(Io("cannot inspect model cache directory: " + e.to_string()))
    }
    if !exists {
      return Ok(None)
    }
    let kind = @fs.kind(prefix, follow_symlink=false) catch {
      e =>
        return Err(Io("cannot inspect model cache directory: " + e.to_string()))
    }
    if kind is SymLink {
      return Err(
        UnsafePath("path below cache root crosses a symlink/reparse point"),
      )
    }
    if !(kind is Directory) {
      return Err(
        UnsafePath("path component below cache root is not a directory"),
      )
    }
    let real = @fs.realpath(prefix) catch {
      e =>
        return Err(Io("cannot resolve model cache directory: " + e.to_string()))
    }
    if !cache_same_path(real, expected) {
      return Err(
        UnsafePath("path below cache root crosses a symlink/reparse point"),
      )
    }
  }
  let file_name = key + ".json"
  let file_path = cache_join(prefix, file_name)
  let file_expected = cache_join(expected, file_name)
  let exists = @fs.exists(file_path) catch {
    e => return Err(Io("cannot inspect model cache entry: " + e.to_string()))
  }
  if !exists {
    return Ok(None)
  }
  let kind = @fs.kind(file_path, follow_symlink=false) catch {
    e => return Err(Io("cannot inspect model cache entry: " + e.to_string()))
  }
  if kind is SymLink {
    return Err(UnsafePath("cache entry is a symlink/reparse point"))
  }
  if !(kind is Regular) {
    return Err(UnsafePath("cache entry is not a regular file"))
  }
  let real = @fs.realpath(file_path) catch {
    e => return Err(Io("cannot resolve model cache entry: " + e.to_string()))
  }
  if !cache_same_path(real, file_expected) {
    return Err(UnsafePath("cache entry crosses a symlink/reparse point"))
  }
  Ok(Some(file_path))
}

///|
/// Read one cache entry by its 16-hex locator.
async fn read_async(root : String, key : String) -> ModelCacheRead {
  match normalize_cache_key(key) {
    Ok(_) => ()
    Err(e) => return Corrupt(e.message())
  }
  let cleaned = match normalize_cache_root(root) {
    Ok(value) => value
    Err(e) => return Corrupt(e.message())
  }
  let root_exists = @fs.exists(cleaned) catch {
    _ => return Unavailable("cannot inspect model cache root")
  }
  if !root_exists {
    return Miss
  }
  let kind = @fs.kind(cleaned, follow_symlink=false) catch {
    _ => return Unavailable("cannot inspect model cache root")
  }
  if kind is SymLink {
    return Corrupt("cache root is a symlink/reparse point")
  }
  if !(kind is Directory) {
    return Corrupt("cache root is not a directory")
  }
  let real_root = @fs.realpath(cleaned) catch {
    _ => return Unavailable("cannot resolve model cache root")
  }
  let entry_path = match inspect_entry_path(real_root, key) {
    Ok(None) => return Miss
    Ok(Some(path)) => path
    Err(e) =>
      match e {
        UnsafePath(_) => return Corrupt(e.message())
        _ => return Unavailable(e.message())
      }
  }
  let size = @fs.file_size(entry_path) catch {
    _ => return Unavailable("cannot inspect model cache entry")
  }
  if size > model_cache_max_entry_bytes.to_int64() {
    return Corrupt("cache entry exceeds size limit")
  }
  let bytes = @fs.read_binary(entry_path) catch {
    _ => return Unavailable("cannot read model cache entry")
  }
  match (Some(@utf8.decode(bytes)) catch { _ => None }) {
    Some(text) => Hit(text)
    None => Corrupt("cache entry is not valid UTF-8")
  }
}

///|
/// Write one cache entry with put-if-absent semantics.
async fn write_if_absent_async(
  root : String,
  key : String,
  content : String,
) -> ModelCacheWrite {
  match normalize_cache_key(key) {
    Ok(_) => ()
    Err(e) => return Failed(e.message())
  }
  let bytes = @utf8.encode(content)
  if bytes.length() > model_cache_max_entry_bytes {
    return Failed("cache entry exceeds size limit")
  }
  let real_root = match prepare_root_async(root) {
    Ok(value) => value
    Err(e) => return Failed(e.message())
  }
  let shard = match ensure_shard_dir(real_root, key) {
    Ok(value) => value
    Err(e) => return Failed(e.message())
  }
  let final_path = cache_join(shard, key + ".json")
  let exists = @fs.exists(final_path) catch {
    _ => return Failed("cannot inspect model cache entry")
  }
  if exists {
    return AlreadyExists
  }
  let mut tmp_path = ""
  let mut attempt = 0
  let mut allocated = false
  while attempt < 32 && !allocated {
    let candidate = cache_join(shard, ".tmp-" + key + "-" + attempt.to_string())
    let written = try {
      @fs.write_binary(
        candidate,
        bytes,
        create_mode=@fs.CreateNew,
        permission=0o600,
        sync=@fs.Full,
      )
      Ok(())
    } catch {
      e => Err(e)
    }
    match written {
      Ok(_) => {
        tmp_path = candidate
        allocated = true
      }
      Err(_) => {
        let candidate_exists = @fs.exists(candidate) catch { _ => false }
        if candidate_exists {
          attempt = attempt + 1
        } else {
          return Failed("cannot write model cache temporary entry")
        }
      }
    }
  }
  if !allocated {
    return Failed("cannot allocate a unique model cache temporary entry")
  }
  match make_private_file(tmp_path) {
    Ok(_) => ()
    Err(_) => {
      remove_cache_temp(tmp_path)
      return Failed("cannot set owner-only permissions on model cache entry")
    }
  }
  let renamed = try {
    @fs.rename(tmp_path, final_path, replace=false)
    Ok(())
  } catch {
    e => Err(e)
  }
  match renamed {
    Ok(_) => Stored
    Err(_) => {
      remove_cache_temp(tmp_path)
      let exists = @fs.exists(final_path) catch { _ => false }
      if exists {
        AlreadyExists
      } else {
        Failed("cannot commit model cache entry")
      }
    }
  }
}

///|
/// Prepare/validate the cache root from a synchronous context.
///
/// Must not be called from inside an async context (the one-shot event-loop
/// bridge owns the event loop). Creates the root with owner-only permissions
/// when missing and rejects a symlink/reparse-point root.
pub fn model_cache_prepare_root(root : String) -> Result[Unit, ModelCacheError] {
  let slot : Ref[Result[Unit, ModelCacheError]?] = Ref(None)
  @async.run_async_main(async fn() {
    slot.val = Some(
      match prepare_root_async(root) {
        Ok(_) => Ok(())
        Err(e) => Err(e)
      },
    )
  })
  match slot.val {
    Some(result) => result
    None => Err(Io("model cache root preparation returned without a result"))
  }
}

///|
/// Read one cache entry from a synchronous context. Cache failures are
/// `Miss`/`Corrupt`/`Unavailable`, never a raised error: the cache is an
/// optimization only (architecture §7.3).
pub fn model_cache_read(root : String, key : String) -> ModelCacheRead {
  let slot : Ref[ModelCacheRead?] = Ref(None)
  @async.run_async_main(async fn() { slot.val = Some(read_async(root, key)) })
  match slot.val {
    Some(result) => result
    None => Unavailable("model cache read returned without a result")
  }
}

///|
/// Write one cache entry from a synchronous context with put-if-absent
/// semantics. The synchronous bridge owns the event loop; do not call from an
/// async context.
pub fn model_cache_write_if_absent(
  root : String,
  key : String,
  content : String,
) -> ModelCacheWrite {
  let slot : Ref[ModelCacheWrite?] = Ref(None)
  @async.run_async_main(async fn() {
    slot.val = Some(write_if_absent_async(root, key, content))
  })
  match slot.val {
    Some(result) => result
    None => Failed("model cache write returned without a result")
  }
}
