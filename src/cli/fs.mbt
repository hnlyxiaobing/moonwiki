// File-system access for the CLI entry layer. The MoonBit core stdlib ships no
// `fs` package, and cli must not import platform (the dependency audit enforces
// cli -> only api/session + api/spi), so the entry layer performs its own tiny
// native I/O through stub.c. This file owns the MoonBit side: the extern
// declarations, the frame decoding, and a `FileSystem` trait so L0 tests can
// inject an in-memory fake instead of touching real disk.
//
// All failures are `Result` (never panic): invalid UTF-8 / IO errors map to
// FsError, which the command runners translate to an exit code. No business
// rules live here.

///|
/// File-system error surfaced by the entry layer. The mapping to an exit code
/// lives in the command runners (which fold it into CliOutcome); this enum is
/// pure and fully constructible from L0 tests.
pub enum FsError {
  NotFound
  IoError
  InvalidPath
}

// ---------------------------------------------------------------------------
// Native externs (stub.c). Bytes args are borrowed; returns are owned.
// ---------------------------------------------------------------------------

///|
#borrow(path)
extern "c" fn mw_cli_fs_read_file(path : Bytes, path_len : Int32) -> Bytes = "moonwiki_cli_fs_read_file"

///|
#borrow(path, content)
extern "c" fn mw_cli_fs_write_file(
  path : Bytes,
  path_len : Int32,
  content : Bytes,
  content_len : Int32,
) -> Int32 = "moonwiki_cli_fs_write_file"

///|
#borrow(path)
extern "c" fn mw_cli_fs_list_dir(path : Bytes, path_len : Int32) -> Bytes = "moonwiki_cli_fs_list_dir"

///|
#borrow(path)
extern "c" fn mw_cli_fs_exists(path : Bytes, path_len : Int32) -> Int32 = "moonwiki_cli_fs_exists"

///|
#borrow(path)
extern "c" fn mw_cli_fs_mkdir_p(path : Bytes, path_len : Int32) -> Int32 = "moonwiki_cli_fs_mkdir_p"

// ---------------------------------------------------------------------------
// Frame decoding
// ---------------------------------------------------------------------------

///|
fn i32_at(bytes : Bytes, offset : Int32) -> Int32 {
  let b0 = bytes[offset].to_int()
  let b1 = bytes[offset + 1].to_int()
  let b2 = bytes[offset + 2].to_int()
  let b3 = bytes[offset + 3].to_int()
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

///|
fn status_to_error(code : Int32) -> Result[Unit, FsError] {
  match code {
    0 => Ok(())
    1 => Err(NotFound)
    2 => Err(IoError)
    3 => Err(InvalidPath)
    _ => Err(IoError)
  }
}

///|
fn decode_text(bytes : Bytes) -> Result[String, FsError] {
  match (Some(@encoding/utf8.decode(bytes)) catch { _ => None }) {
    Some(s) => Ok(s)
    None => Err(IoError)
  }
}

///|
/// The native frame for read_file / list_dir is [i32 status][i32 len][payload].
fn decode_text_frame(frame : Bytes) -> Result[String, FsError] {
  if frame.length() < 8 {
    return Err(IoError)
  }
  let status = i32_at(frame, 0)
  let len = i32_at(frame, 4)
  match status_to_error(status) {
    Err(e) => Err(e)
    Ok(_) => {
      if len < 0 || 8 + len > frame.length() {
        return Err(IoError)
      }
      let payload = frame.clamped_view(start=8, end=8 + len).to_owned()
      decode_text(payload)
    }
  }
}

///|
fn split_nul(payload : Bytes) -> Result[Array[String], FsError] {
  let names : Array[String] = []
  let n = payload.length()
  let mut start : Int32 = 0
  let mut i = 0
  while i < n {
    if payload[i].to_int() == 0 {
      let slice = payload.clamped_view(start~, end=i).to_owned()
      match decode_text(slice) {
        Ok(name) => names.push(name)
        Err(e) => return Err(e)
      }
      start = i + 1
    }
    i = i + 1
  }
  Ok(names)
}

///|
fn decode_names_frame(frame : Bytes) -> Result[Array[String], FsError] {
  if frame.length() < 8 {
    return Err(IoError)
  }
  let status = i32_at(frame, 0)
  let len = i32_at(frame, 4)
  match status_to_error(status) {
    Err(e) => Err(e)
    Ok(_) => {
      if len < 0 || 8 + len > frame.length() {
        return Err(IoError)
      }
      let payload = frame.clamped_view(start=8, end=8 + len).to_owned()
      split_nul(payload)
    }
  }
}

// ---------------------------------------------------------------------------
// FileSystem trait + real / fake impls
// ---------------------------------------------------------------------------

///|
/// The file-system boundary used by the local CLI commands (init / config /
/// validate / doctor). Declared as a plain `pub trait` because both impls live
/// in this package; tests inject the fake, main injects the real one.
pub trait FileSystem {
  fn read_file(Self, String) -> Result[String, FsError]
  fn write_file(Self, String, String) -> Result[Unit, FsError]
  fn list_dir(Self, String) -> Result[Array[String], FsError]
  fn exists(Self, String) -> Bool
  fn mkdir_p(Self, String) -> Result[Unit, FsError]
}

///|
/// Production file system backed by the native stub.
pub struct RealFileSystem {}

///|
pub fn real_file_system() -> RealFileSystem {
  RealFileSystem::{ }
}

///|
impl FileSystem for RealFileSystem with fn read_file(
  self : RealFileSystem,
  path : String,
) -> Result[String, FsError] {
  let _ = self
  let b = @encoding/utf8.encode(path)
  let frame = mw_cli_fs_read_file(b, b.length())
  decode_text_frame(frame)
}

///|
impl FileSystem for RealFileSystem with fn write_file(
  self : RealFileSystem,
  path : String,
  content : String,
) -> Result[Unit, FsError] {
  let _ = self
  let pb = @encoding/utf8.encode(path)
  let cb = @encoding/utf8.encode(content)
  status_to_error(mw_cli_fs_write_file(pb, pb.length(), cb, cb.length()))
}

///|
impl FileSystem for RealFileSystem with fn list_dir(
  self : RealFileSystem,
  path : String,
) -> Result[Array[String], FsError] {
  let _ = self
  let b = @encoding/utf8.encode(path)
  let frame = mw_cli_fs_list_dir(b, b.length())
  decode_names_frame(frame)
}

///|
impl FileSystem for RealFileSystem with fn exists(
  self : RealFileSystem,
  path : String,
) -> Bool {
  let _ = self
  let b = @encoding/utf8.encode(path)
  mw_cli_fs_exists(b, b.length()) != 0
}

///|
impl FileSystem for RealFileSystem with fn mkdir_p(
  self : RealFileSystem,
  path : String,
) -> Result[Unit, FsError] {
  let _ = self
  let b = @encoding/utf8.encode(path)
  status_to_error(mw_cli_fs_mkdir_p(b, b.length()))
}

///|
/// In-memory file system for deterministic L0 tests. The backing arrays are
/// returned alongside the instance so blackbox tests can inspect what was
/// written (they cannot construct or read cli-private fields directly).
pub struct FakeFileSystem {
  files : Array[(String, String)]
  dirs : Array[String]
}

///|
pub fn fake_file_system() -> (
  FakeFileSystem,
  Array[(String, String)],
  Array[String],
) {
  let files : Array[(String, String)] = []
  let dirs : Array[String] = []
  (FakeFileSystem::{ files, dirs, }, files, dirs)
}

///|
fn drop_prefix(s : String, n : Int32) -> String {
  let mut out = ""
  let mut i = 0
  for c in s {
    if i >= n {
      out = out + c.to_string()
    }
    i = i + 1
  }
  out
}

///|
fn first_segment(s : String) -> String {
  let mut out = ""
  for c in s {
    if c == '/' {
      break
    }
    out = out + c.to_string()
  }
  out
}

///|
fn push_unique(
  names : Array[String],
  seen : Array[String],
  name : String,
) -> Unit {
  for s in seen {
    if s == name {
      return
    }
  }
  seen.push(name)
  names.push(name)
}

///|
impl FileSystem for FakeFileSystem with fn exists(
  self : FakeFileSystem,
  path : String,
) -> Bool {
  for (p, _) in self.files {
    if p == path {
      return true
    }
  }
  for d in self.dirs {
    if d == path {
      return true
    }
  }
  false
}

///|
impl FileSystem for FakeFileSystem with fn read_file(
  self : FakeFileSystem,
  path : String,
) -> Result[String, FsError] {
  for (p, content) in self.files {
    if p == path {
      return Ok(content)
    }
  }
  Err(NotFound)
}

///|
impl FileSystem for FakeFileSystem with fn write_file(
  self : FakeFileSystem,
  path : String,
  content : String,
) -> Result[Unit, FsError] {
  let mut i = 0
  while i < self.files.length() {
    let (p, _) = self.files[i]
    if p == path {
      self.files[i] = (path, content)
      return Ok(())
    }
    i = i + 1
  }
  self.files.push((path, content))
  Ok(())
}

///|
impl FileSystem for FakeFileSystem with fn mkdir_p(
  self : FakeFileSystem,
  path : String,
) -> Result[Unit, FsError] {
  for d in self.dirs {
    if d == path {
      return Ok(())
    }
  }
  self.dirs.push(path)
  Ok(())
}

///|
impl FileSystem for FakeFileSystem with fn list_dir(
  self : FakeFileSystem,
  dir : String,
) -> Result[Array[String], FsError] {
  let names : Array[String] = []
  let seen : Array[String] = []
  let prefix = dir + "/"
  for (p, _) in self.files {
    if p.length() > prefix.length() && p.has_prefix(prefix) {
      let rest = drop_prefix(p, prefix.length())
      push_unique(names, seen, first_segment(rest))
    }
  }
  for d in self.dirs {
    if d.length() > prefix.length() && d.has_prefix(prefix) {
      let rest = drop_prefix(d, prefix.length())
      push_unique(names, seen, first_segment(rest))
    }
  }
  Ok(names)
}
