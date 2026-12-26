///|
#derive(Eq, Debug)
pub enum LockError {
  Busy(String)
  Io(String)
}

///|
pub fn LockError::message(self : LockError) -> String {
  match self {
    Busy(path) => "workspace is already locked: " + path
    Io(detail) => "lock error: " + detail
  }
}

///|
struct WorkspaceLock {
  path : String
  file : @fs.File
  mut released : Bool
}

///|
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
pub fn WorkspaceLock::release(self : WorkspaceLock) -> Unit {
  if self.released {
    return
  }
  self.released = true
  self.file.unlock()
  self.file.close()
}

///|
pub fn WorkspaceLock::path(self : WorkspaceLock) -> String {
  self.path
}

///|
pub fn WorkspaceLock::is_held(self : WorkspaceLock) -> Bool {
  !self.released
}
