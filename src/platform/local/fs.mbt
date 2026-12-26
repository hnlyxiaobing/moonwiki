///|
#derive(Eq, Debug)
pub enum FsError {
  Io(String)
  NotSafePath(String)
  AlreadyExists(String)
  TooLarge(String, Int32, Int64)
}

///|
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
pub async fn atomic_write_text(
  path : String,
  content : String,
  overwrite~ : Bool = false,
) -> Result[Unit, FsError] {
  atomic_write_bytes(path, @utf8.encode(content), overwrite~)
}

///|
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
async fn remove_quietly(path : String) -> Unit {
  @fs.remove(path, allow_missing=true) catch {
    _ => ()
  }
}
