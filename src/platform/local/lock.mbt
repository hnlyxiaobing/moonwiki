// platform/local: single-writer workspace lock.
//
// Mutual exclusion has two layers:
//   1. an in-process registry, so two actors in the same binary cannot both
//      believe they own the same workspace (the OS lock alone is not enough
//      on every platform / handle combination);
//   2. an OS advisory file lock (`try_lock(Exclusive)`), so a second process
//      fails fast instead of corrupting the output tree.
//
// Acquire never blocks: a held lock reports "busy" so the caller can decide.
// Release is idempotent.

///|
/// Errors returned by [`WorkspaceLock::acquire`].
#derive(Eq, Debug)
pub enum LockError {
  /// The workspace is already locked (by this process or another one).
  Busy(String)
  /// The lock file could not be opened or locked.
  Io(String)
}

///|
/// Render a stable, human-readable diagnostic for the error.
pub fn LockError::message(self : LockError) -> String {
  match self {
    Busy(path) => "workspace is already locked: " + path
    Io(detail) => "lock error: " + detail
  }
}

///|
/// Owns the workspace write lock until [`WorkspaceLock::release`] is called.
///
/// Callers must release the lock on every exit path (`defer`); releasing twice
/// is a no-op, so a double release never reports an error.
pub struct WorkspaceLock {
  priv path : String
  priv key : String
  priv file : @fs.File
  priv mut released : Bool
}

///|
/// Paths currently held by this process (canonicalized, case-folded).
let lock_registry : Map[String, Unit] = Map([])

///|
/// Try to acquire the write lock for one workspace.
///
/// Fails immediately with [`LockError::Busy`] when the lock is held; this
/// function never waits and never retries. The parent directory of `path`
/// must already exist. On success the returned value owns the OS file handle
/// and the in-process registry entry.
pub async fn WorkspaceLock::acquire(
  path : String,
) -> Result[WorkspaceLock, LockError] {
  if path.length() == 0 {
    return Err(Io("lock path is empty"))
  }
  if path.contains_code_unit(0) {
    return Err(Io("lock path contains a NUL byte"))
  }
  let key = lock_key(path)
  if lock_registry.contains(key) {
    return Err(Busy(path))
  }
  let file = @fs.open(
    path,
    mode=@fs.ReadWrite,
    create_mode=@fs.OpenOrCreate,
    permission=0o600,
  ) catch {
    err => return Err(Io(err.to_string()))
  }
  let locked = file.try_lock(@fs.Exclusive) catch {
    err => {
      file.close()
      return Err(Io(err.to_string()))
    }
  }
  if !locked {
    file.close()
    return Err(Busy(path))
  }
  lock_registry.set(key, ())
  Ok(WorkspaceLock::{ path, key, file, released: false, })
}

///|
/// Release the workspace lock. Idempotent: the second and later calls are
/// no-ops and report no error.
pub fn WorkspaceLock::release(self : WorkspaceLock) -> Unit {
  if self.released {
    return
  }
  self.released = true
  lock_registry.remove(self.key)
  self.file.unlock()
  self.file.close()
}

///|
/// The lock file path this handle was acquired for.
pub fn WorkspaceLock::path(self : WorkspaceLock) -> String {
  self.path
}

///|
/// Whether this handle still holds the lock (false after `release`).
pub fn WorkspaceLock::is_held(self : WorkspaceLock) -> Bool {
  !self.released
}

///|
/// Canonical key for the in-process registry.
///
/// Backslashes are folded to `/`, duplicate separators and a trailing
/// separator are dropped, and the result is lower-cased. Case folding is
/// deliberately conservative: on case-sensitive filesystems it can only
/// over-report "busy" for two paths that differ solely by case, which is safer
/// than allowing two writers into the same tree.
fn lock_key(path : String) -> String {
  let unified = path.replace_all(old="\\", new="/")
  let without_trailing = if unified.length() > 1 && unified.has_suffix("/") {
    unified[:unified.length() - 1].to_owned()
  } else {
    unified
  }
  let mut out = ""
  let mut last_was_separator = false
  for c in without_trailing {
    if c == '/' {
      if last_was_separator {
        continue
      }
      last_was_separator = true
    } else {
      last_was_separator = false
    }
    out = out + c.to_string()
  }
  out.to_lower()
}
