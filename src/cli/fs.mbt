///|
pub enum FsError {
  NotFound
  IoError
  InvalidPath
}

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

///|
#borrow(path)
extern "c" fn mw_cli_fs_real_path(path : Bytes, path_len : Int32) -> Bytes = "moonwiki_cli_fs_real_path"

///|
#borrow(path)
extern "c" fn mw_cli_fs_read_limited(
  path : Bytes,
  path_len : Int32,
  max_bytes : Int32,
) -> Bytes = "moonwiki_cli_fs_read_limited"

///|
#borrow(path)
extern "c" fn mw_cli_fs_remove_dir(path : Bytes, path_len : Int32) -> Int32 = "moonwiki_cli_fs_remove_dir"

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

///|
pub(all) struct LimitedText {
  text : String
  truncated : Bool
  size : Int64
}

///|
fn i64_at(bytes : Bytes, offset : Int32) -> Int64 {
  let mut value : Int64 = 0L
  let mut i = 7
  while i >= 0 {
    value = (value << 8) | bytes[offset + i].to_int().to_int64()
    i = i - 1
  }
  value
}

///|
fn decode_limited_frame(frame : Bytes) -> Result[LimitedText, FsError] {
  if frame.length() < 8 {
    return Err(IoError)
  }
  let status = i32_at(frame, 0)
  let len = i32_at(frame, 4)
  match status_to_error(status) {
    Err(e) => Err(e)
    Ok(_) => {
      if len < 9 || 8 + len > frame.length() {
        return Err(IoError)
      }
      let truncated = frame[8].to_int() != 0
      let size = i64_at(frame, 9)
      if truncated {
        return Ok(LimitedText::{ text: "", truncated: true, size, })
      }
      let payload = frame.clamped_view(start=17, end=8 + len).to_owned()
      match decode_text(payload) {
        Ok(text) => Ok(LimitedText::{ text, truncated: false, size, })
        Err(e) => Err(e)
      }
    }
  }
}

///|
pub(all) struct PublishRecoveryView {
  warnings : Array[String]
  full_rebuild_required : String?
}

///|
pub(all) struct PublishReceipt {
  warnings : Array[String]
}

///|
pub trait FileSystem {
  fn read_file(Self, String) -> Result[String, FsError]
  fn read_file_limited(Self, String, Int32) -> Result[LimitedText, FsError]
  fn real_path(Self, String) -> Result[String, FsError]
  fn remove_dir(Self, String) -> Result[Unit, FsError]
  fn write_file(Self, String, String) -> Result[Unit, FsError]
  fn list_dir(Self, String) -> Result[Array[String], FsError]
  fn exists(Self, String) -> Bool
  fn mkdir_p(Self, String) -> Result[Unit, FsError]
  fn recover_publish(Self, String) -> Result[
    PublishRecoveryView,
    @session.SessionError,
  ]
  fn publish_artifacts(
    Self,
    String,
    String,
    Array[@session.PublishArtifact],
    String,
  ) -> Result[PublishReceipt, @session.SessionError]
  fn read_workspace_state(Self, String) -> Result[
    @session.WorkspaceState?,
    @session.SessionError,
  ]
}

///|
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
impl FileSystem for RealFileSystem with fn read_file_limited(
  self : RealFileSystem,
  path : String,
  max_bytes : Int32,
) -> Result[LimitedText, FsError] {
  let _ = self
  let b = @encoding/utf8.encode(path)
  let frame = mw_cli_fs_read_limited(b, b.length(), max_bytes)
  decode_limited_frame(frame)
}

///|
impl FileSystem for RealFileSystem with fn real_path(
  self : RealFileSystem,
  path : String,
) -> Result[String, FsError] {
  let _ = self
  let b = @encoding/utf8.encode(path)
  let frame = mw_cli_fs_real_path(b, b.length())
  decode_text_frame(frame)
}

///|
impl FileSystem for RealFileSystem with fn remove_dir(
  self : RealFileSystem,
  path : String,
) -> Result[Unit, FsError] {
  let _ = self
  let b = @encoding/utf8.encode(path)
  status_to_error(mw_cli_fs_remove_dir(b, b.length()))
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
impl FileSystem for RealFileSystem with fn recover_publish(
  self : RealFileSystem,
  root : String,
) -> Result[PublishRecoveryView, @session.SessionError] {
  let _ = self
  match @session.recover_workspace(root) {
    Ok(view) =>
      Ok(PublishRecoveryView::{
        warnings: view.warnings,
        full_rebuild_required: view.full_rebuild_reason(),
      })
    Err(e) => Err(e)
  }
}

///|
impl FileSystem for RealFileSystem with fn publish_artifacts(
  self : RealFileSystem,
  root : String,
  run_id : String,
  artifacts : Array[@session.PublishArtifact],
  state_relative : String,
) -> Result[PublishReceipt, @session.SessionError] {
  let _ = self
  match
    @session.commit_generation_artifacts(
      root, run_id, artifacts, state_relative,
    ) {
    Ok(report) => Ok(PublishReceipt::{ warnings: report.warnings(), })
    Err(e) => Err(e)
  }
}

///|
impl FileSystem for RealFileSystem with fn read_workspace_state(
  self : RealFileSystem,
  root : String,
) -> Result[@session.WorkspaceState?, @session.SessionError] {
  let _ = self
  @session.read_workspace_state(root)
}

///|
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
impl FileSystem for FakeFileSystem with fn read_file_limited(
  self : FakeFileSystem,
  path : String,
  max_bytes : Int32,
) -> Result[LimitedText, FsError] {
  let content = match FileSystem::read_file(self, path) {
    Ok(c) => c
    Err(e) => return Err(e)
  }
  let bytes = @encoding/utf8.encode(content)
  let size = bytes.length().to_int64()
  if bytes.length() > max_bytes {
    Ok(LimitedText::{ text: "", truncated: true, size, })
  } else {
    Ok(LimitedText::{ text: content, truncated: false, size, })
  }
}

///|
impl FileSystem for FakeFileSystem with fn real_path(
  self : FakeFileSystem,
  path : String,
) -> Result[String, FsError] {
  let _ = self
  let normalized = path.replace_all(old="\\", new="/")
  let absolute = normalized.has_prefix("/")
  let stack : Array[String] = []
  for raw in normalized.split("/") {
    let seg = raw.trim().to_owned()
    if seg.length() == 0 || seg == "." {
      continue
    }
    if seg == ".." {
      if stack.length() > 0 && stack[stack.length() - 1] != ".." {
        let _ = stack.pop()
      } else if !absolute {
        stack.push("..")
      }
    } else {
      stack.push(seg)
    }
  }
  let mut out = if absolute { "/" } else { "" }
  let mut i = 0
  while i < stack.length() {
    if i > 0 {
      out = out + "/"
    }
    out = out + stack[i]
    i = i + 1
  }
  if out.length() == 0 {
    out = "."
  }
  Ok(out)
}

///|
impl FileSystem for FakeFileSystem with fn remove_dir(
  self : FakeFileSystem,
  path : String,
) -> Result[Unit, FsError] {
  let kept : Array[String] = []
  for d in self.dirs {
    if d != path {
      kept.push(d)
    }
  }
  self.dirs.clear()
  for d in kept {
    self.dirs.push(d)
  }
  Ok(())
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

///|
fn parent_relative(path : String) -> String? {
  let mut last_separator = -1
  let mut index = 0
  while index < path.length() {
    if path.at(index) == '/' {
      last_separator = index
    }
    index = index + 1
  }
  if last_separator <= 0 {
    None
  } else {
    Some(path[:last_separator].to_owned())
  }
}

///|
fn fake_publish_error() -> @session.SessionError {
  @session.SessionError::InvalidInput("in-memory file system publish failed")
}

///|
impl FileSystem for FakeFileSystem with fn recover_publish(
  self : FakeFileSystem,
  root : String,
) -> Result[PublishRecoveryView, @session.SessionError] {
  let _ = self
  let _ = root
  Ok(PublishRecoveryView::{ warnings: [], full_rebuild_required: None, })
}

///|
impl FileSystem for FakeFileSystem with fn publish_artifacts(
  self : FakeFileSystem,
  root : String,
  run_id : String,
  artifacts : Array[@session.PublishArtifact],
  state_relative : String,
) -> Result[PublishReceipt, @session.SessionError] {
  let _ = root
  let _ = run_id
  let _ = state_relative
  for artifact in artifacts {
    match parent_relative(artifact.relative) {
      Some(parent) =>
        match FileSystem::mkdir_p(self, parent) {
          Ok(_) => ()
          Err(_) => return Err(fake_publish_error())
        }
      None => ()
    }
    match FileSystem::write_file(self, artifact.relative, artifact.content) {
      Ok(_) => ()
      Err(_) => return Err(fake_publish_error())
    }
  }
  Ok(PublishReceipt::{ warnings: [], })
}

///|
fn[FS : FileSystem] list_files_recursive(
  fs : FS,
  root : String,
) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  collect_files_recursive(fs, root, "", out)
  out.sort_by(fn(a : (String, String), b : (String, String)) -> Int32 {
    a.0.compare(b.0)
  })
  out
}

///|
fn[FS : FileSystem] collect_files_recursive(
  fs : FS,
  dir_path : String,
  rel_prefix : String,
  out : Array[(String, String)],
) -> Unit {
  let names = match fs.list_dir(dir_path) {
    Ok(ns) => ns
    Err(_) => return
  }
  for name in names {
    let rel = if rel_prefix.length() == 0 {
      name
    } else {
      rel_prefix + "/" + name
    }
    let path = dir_path + "/" + name
    match fs.read_file(path) {
      Ok(content) => out.push((rel, content))
      Err(_) =>
        match fs.list_dir(path) {
          Ok(children) =>
            if children.length() > 0 {
              collect_files_recursive(fs, path, rel, out)
            }
          Err(_) => ()
        }
    }
  }
}

///|
impl FileSystem for FakeFileSystem with fn read_workspace_state(
  self : FakeFileSystem,
  root : String,
) -> Result[@session.WorkspaceState?, @session.SessionError] {
  let _ = root
  match FileSystem::read_file(self, @session.workspace_state_relative) {
    Ok(content) =>
      match @session.parse_workspace_state(content) {
        Ok(state) => Ok(Some(state))
        Err(e) => Err(@session.workspace_state_error_to_session(e))
      }
    Err(NotFound) => Ok(None)
    Err(_) => Ok(None)
  }
}
