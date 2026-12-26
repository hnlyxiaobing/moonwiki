///|
#derive(Eq, Debug)
pub struct Source {
  url : String?
  local_path : String?
  branch : String?
  tag : String?
  commit : String?
  subdir : String
}

///|
pub fn Source::make_git(
  url : String,
  branch : String?,
  tag : String?,
  commit : String?,
  subdir : String,
) -> Result[Source, SpiError] {
  if url.length() == 0 {
    return Err(InvalidSource("url is empty"))
  }
  if url_authority_has_userinfo(url) {
    return Err(InvalidSource("url must not contain userinfo"))
  }
  match validate_subdir(subdir) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  Ok(Source::{ url: Some(url), local_path: None, branch, tag, commit, subdir, })
}

///|
pub fn Source::make_local(
  local_path : String,
  subdir : String,
) -> Result[Source, SpiError] {
  if local_path.length() == 0 {
    return Err(InvalidSource("local_path is empty"))
  }
  match validate_subdir(subdir) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  Ok(Source::{
    url: None,
    local_path: Some(local_path),
    branch: None,
    tag: None,
    commit: None,
    subdir,
  })
}

///|
pub fn Source::url(self : Source) -> String? {
  self.url
}

///|
pub fn Source::local_path(self : Source) -> String? {
  self.local_path
}

///|
pub fn Source::branch(self : Source) -> String? {
  self.branch
}

///|
pub fn Source::tag(self : Source) -> String? {
  self.tag
}

///|
pub fn Source::commit(self : Source) -> String? {
  self.commit
}

///|
pub fn Source::subdir(self : Source) -> String {
  self.subdir
}

///|
pub fn Source::is_remote(self : Source) -> Bool {
  match self.url {
    Some(_) => true
    None => false
  }
}

///|
pub fn Source::is_local(self : Source) -> Bool {
  match self.local_path {
    Some(_) => true
    None => false
  }
}

///|
fn url_authority_has_userinfo(url : String) -> Bool {
  let n = url.length()
  let mut scheme_end : Int32? = None
  let mut k = 0
  while k + 3 <= n {
    if url.at(k) == 58 && url.at(k + 1) == 47 && url.at(k + 2) == 47 {
      scheme_end = Some(k)
      break
    }
    k = k + 1
  }
  let (start, end) = match scheme_end {
    Some(s) => {
      let st = s + 3
      let mut e = st
      while e < n {
        let c = url.at(e)
        if c == 47 || c == 63 || c == 35 {
          break
        }
        e = e + 1
      }
      (st, e)
    }
    None => {
      let mut e = 0
      while e < n {
        let c = url.at(e)
        if c == 47 || c == 63 || c == 35 {
          break
        }
        e = e + 1
      }
      (0, e)
    }
  }
  let mut i = start
  while i < end {
    if url.at(i) == 64 {
      return true
    }
    i = i + 1
  }
  false
}

///|
fn validate_subdir(subdir : String) -> Result[Unit, SpiError] {
  if subdir.length() == 0 {
    return Ok(())
  }
  match @model.RepoPath::parse(subdir) {
    Ok(_) => Ok(())
    Err(e) => Err(InvalidSource(e.message()))
  }
}

///|
#derive(Eq, Debug)
pub struct InventoryPolicy {
  includes : Array[String]
  exclude : Array[String]
  max_files : Int32
  max_bytes : Int32
}

///|
pub fn InventoryPolicy::make(
  includes : Array[String],
  exclude : Array[String],
  max_files : Int32,
  max_bytes : Int32,
) -> Result[InventoryPolicy, SpiError] {
  if max_files < 0 {
    return Err(InvalidPolicy("max_files must be >= 0"))
  }
  if max_bytes < 0 {
    return Err(InvalidPolicy("max_bytes must be >= 0"))
  }
  Ok(InventoryPolicy::{ includes, exclude, max_files, max_bytes, })
}

///|
pub fn InventoryPolicy::includes(self : InventoryPolicy) -> ArrayView[String] {
  self.includes.clamped_view()
}

///|
pub fn InventoryPolicy::exclude(self : InventoryPolicy) -> ArrayView[String] {
  self.exclude.clamped_view()
}

///|
pub fn InventoryPolicy::max_files(self : InventoryPolicy) -> Int32 {
  self.max_files
}

///|
pub fn InventoryPolicy::max_bytes(self : InventoryPolicy) -> Int32 {
  self.max_bytes
}

///|
pub fn InventoryPolicy::policy_hash(self : InventoryPolicy) -> String {
  "inc=" +
  join_strings(self.includes, ",") +
  ";exc=" +
  join_strings(self.exclude, ",") +
  ";mf=" +
  self.max_files.to_string() +
  ";mb=" +
  self.max_bytes.to_string()
}

///|
fn join_strings(arr : Array[String], sep : String) -> String {
  let mut out = ""
  let mut i = 0
  while i < arr.length() {
    if i > 0 {
      out = out + sep
    }
    out = out + arr[i]
    i = i + 1
  }
  out
}

///|
#derive(Eq, Debug)
pub struct SnapshotHandle {
  snapshot_id : String
}

///|
pub fn SnapshotHandle::make(
  snapshot_id : String,
) -> Result[SnapshotHandle, SpiError] {
  if snapshot_id.length() == 0 {
    return Err(InvalidArgument("snapshot_id is empty"))
  }
  Ok(SnapshotHandle::{ snapshot_id, })
}

///|
pub fn SnapshotHandle::snapshot_id(self : SnapshotHandle) -> String {
  self.snapshot_id
}

///|
#derive(Eq, Debug)
pub struct FileMetadata {
  entry : @model.FileEntry
}

///|
pub fn FileMetadata::from_entry(entry : @model.FileEntry) -> FileMetadata {
  FileMetadata::{ entry, }
}

///|
pub fn FileMetadata::entry(self : FileMetadata) -> @model.FileEntry {
  self.entry
}

///|
pub struct ManifestStream {
  next_fn : (Int32) -> Result[Array[FileMetadata], SpiError]
}

///|
pub fn ManifestStream::make(
  next_fn : (Int32) -> Result[Array[FileMetadata], SpiError],
) -> ManifestStream {
  ManifestStream::{ next_fn, }
}

///|
pub fn ManifestStream::next_batch(
  self : ManifestStream,
  limit : Int32,
) -> Result[Array[FileMetadata], SpiError] {
  if limit < 0 {
    return Err(InvalidArgument("manifest batch limit must be >= 0"))
  }
  (self.next_fn)(limit)
}

///|
#derive(Eq, Debug)
pub struct ReadOutput {
  content : Array[Byte]
  truncated : Bool
}

///|
pub fn ReadOutput::make(content : Array[Byte], truncated : Bool) -> ReadOutput {
  ReadOutput::{ content, truncated, }
}

///|
pub fn ReadOutput::content(self : ReadOutput) -> ArrayView[Byte] {
  self.content.clamped_view()
}

///|
pub fn ReadOutput::truncated(self : ReadOutput) -> Bool {
  self.truncated
}

///|
pub fn ReadOutput::byte_length(self : ReadOutput) -> Int32 {
  self.content.length()
}

///|
#derive(Eq, Debug)
pub(all) struct ChangeCandidates {
  added : Array[String]
  removed : Array[String]
  modified : Array[String]
}

///|
#derive(Eq, Debug)
pub(all) struct ChurnData {
  window : String
  changed_paths : Array[String]
  change_count : Int32
}

///|
pub(open) trait GitAccess {
  fn[T : CancellationToken] prepare(
    Self,
    source : Source,
    policy : InventoryPolicy,
    cancel : T,
  ) -> Result[SnapshotHandle, SpiError]
  fn manifest(Self, snapshot : SnapshotHandle) -> Result[
    ManifestStream,
    SpiError,
  ]
  fn read(Self, snapshot : SnapshotHandle, path : String, byte_limit : Int32) -> Result[
    ReadOutput,
    SpiError,
  ]
  fn compare(Self, previous : SnapshotHandle, current : SnapshotHandle) -> Result[
    ChangeCandidates?,
    SpiError,
  ]
  fn churn(Self, snapshot : SnapshotHandle, window : String) -> Result[
    ChurnData?,
    SpiError,
  ]
}
