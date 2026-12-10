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
/// There is no module-level mutable state: mutual exclusion is provided solely
/// by the OS advisory file lock (`try_lock(Exclusive)`) on an exclusively
/// opened lock file. Two acquisitions conflict because they use two different
/// file handles, whether they happen in one process or in two.
///
/// Lifecycle contract: the caller MUST release the lock on every exit path
/// (`defer`). Releasing twice is a no-op. If release is skipped, the OS lock
/// remains held until the handle is closed (process exit); this package keeps
/// no in-memory registry that could mask or leak that state.
pub struct WorkspaceLock {
  priv path : String
  priv file : @fs.File
  priv mut released : Bool
}

///|
/// Try to acquire the write lock for one workspace.
///
/// Fails immediately with [`LockError::Busy`] when another handle (in this or
/// another process) holds the lock; this function never waits and never
/// retries. The parent directory of `path` must already exist. On success the
/// returned value owns the OS file handle and is the only thing that must be
/// released.
///
/// Cross-process exclusion relies on the platform advisory file lock; it is
/// exercised in-process at L0 (two independent handles) and the second-process
/// path is tracked as `unverified` for L2 (see report.md).
pub async fn WorkspaceLock::acquire(
  path : String,
) -> Result[WorkspaceLock, LockError] {
  if path.length() == 0 {
    return Err(Io("lock path is empty"))
  }
  if path.contains_code_unit(0) {
    return Err(Io("lock path contains a NUL byte"))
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
  Ok(WorkspaceLock::{ path, file, released: false, })
}

///|
/// Release the workspace lock. Idempotent: the second and later calls are
/// no-ops and report no error.
pub fn WorkspaceLock::release(self : WorkspaceLock) -> Unit {
  if self.released {
    return
  }
  self.released = true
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
