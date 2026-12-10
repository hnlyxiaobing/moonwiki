///|
/// Git SPI DTOs and the `GitAccess` extension boundary (architecture §5.4).
///
/// `FileMetadata` wraps `core/model`'s `FileEntry` directly so path / hash /
/// size definitions can never drift; this package never duplicates them.

// ---------------------------------------------------------------------------
// Source
// ---------------------------------------------------------------------------

///|
/// Where repository content comes from. Either a remote `url` or an explicit
/// `local_path` is set (never both, never neither). A URL must never carry
/// userinfo (`https://user:secret@host/...` is rejected); credentials are
/// supplied out-of-band by trusted configuration, never embedded in the Source.
///
/// `branch` / `tag` / `commit` select the revision; all may be `None` (use the
/// source default). `subdir` scopes the snapshot to a repository subdirectory
/// (`""` = root) and is validated with `core/model`'s `RepoPath`.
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
/// Build a remote Source. Rejects an empty url, userinfo in the url authority,
/// and an invalid subdir.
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
/// Build a local-directory Source. Rejects an empty path and an invalid subdir.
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
/// The remote url, if this is a remote source.
pub fn Source::url(self : Source) -> String? {
  self.url
}

///|
/// The local path, if this is a local source.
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
/// Subdirectory scope (`""` = repository root).
pub fn Source::subdir(self : Source) -> String {
  self.subdir
}

///|
/// `true` for a remote url source.
pub fn Source::is_remote(self : Source) -> Bool {
  match self.url {
    Some(_) => true
    None => false
  }
}

///|
/// `true` for a local-directory source.
pub fn Source::is_local(self : Source) -> Bool {
  match self.local_path {
    Some(_) => true
    None => false
  }
}

///|
/// Reject `@` in the url authority (userinfo). The authority runs from the end
/// of `://` to the first `/`, `?` or `#`; for scheme-less urls it runs to the
/// first `/`, `?` or `#` as well. A `:` before the host stays inside the
/// authority, so `user:secret@host/...` is rejected (the colon does not
/// truncate the scan and hide a following `@`).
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
/// Validate subdir against core/model's RepoPath; map its error to SpiError so
/// the path/hash definition stays single-sourced.
fn validate_subdir(subdir : String) -> Result[Unit, SpiError] {
  if subdir.length() == 0 {
    return Ok(())
  }
  match @model.RepoPath::parse(subdir) {
    Ok(_) => Ok(())
    Err(e) => Err(InvalidSource(e.message()))
  }
}

// ---------------------------------------------------------------------------
// InventoryPolicy
// ---------------------------------------------------------------------------

///|
/// How a snapshot is inventoried: include/exclude glob patterns plus hard caps
/// on file count and total bytes. The caps bound manifest/read work; a provider
/// must never return an unbounded manifest or a read larger than `byte_limit`.
#derive(Eq, Debug)
pub struct InventoryPolicy {
  includes : Array[String]
  exclude : Array[String]
  max_files : Int32
  max_bytes : Int32
}

///|
/// Construct a validated policy. `max_files` and `max_bytes` must be >= 0.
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
/// Deterministic identity string for the policy (no clock, no randomness).
/// Used to feed `Snapshot.inventory_policy_hash`. Not cryptographic.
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

// ---------------------------------------------------------------------------
// SnapshotHandle / FileMetadata / ManifestStream / ReadOutput
// ---------------------------------------------------------------------------

///|
/// An opaque reference to a prepared snapshot. `prepare` returns it; `manifest`
/// / `read` / `compare` / `churn` accept it.
#derive(Eq, Debug)
pub struct SnapshotHandle {
  snapshot_id : String
}

///|
/// Build a handle; the id must be non-empty.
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
/// One entry in a manifest stream. Wraps `core/model.FileEntry` so path / hash
/// / size are never redefined here.
#derive(Eq, Debug)
pub struct FileMetadata {
  entry : @model.FileEntry
}

///|
pub fn FileMetadata::from_entry(entry : @model.FileEntry) -> FileMetadata {
  FileMetadata::{ entry, }
}

///|
/// The underlying `core/model.FileEntry` (read-only).
pub fn FileMetadata::entry(self : FileMetadata) -> @model.FileEntry {
  self.entry
}

///|
/// A bounded pull stream of manifest entries. Consumers call `next_batch` with
/// a positive batch size; an empty batch signals exhaustion. Implemented as a
/// struct holding a function field: this toolchain does not support returning a
/// bare trait object ("trait is not a type"), so the pull contract is a concrete
/// holder. Providers build one with `ManifestStream::make`.
pub struct ManifestStream {
  next_fn : (Int32) -> Result[Array[FileMetadata], SpiError]
}

///|
/// Build a stream from a pull function. The function must return an empty array
/// when exhausted and never return an unbounded result.
pub fn ManifestStream::make(
  next_fn : (Int32) -> Result[Array[FileMetadata], SpiError],
) -> ManifestStream {
  ManifestStream::{ next_fn, }
}

///|
/// Pull the next batch of at most `limit` entries. `limit` must be >= 0; a
/// negative limit is `InvalidArgument`. An empty array means the stream is
/// exhausted.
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
/// The result of `GitAccess::read`: the (possibly truncated) bytes and whether
/// truncation happened. `read` must never return more than `byte_limit` bytes.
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
/// Read-only view of the returned bytes.
pub fn ReadOutput::content(self : ReadOutput) -> ArrayView[Byte] {
  self.content.clamped_view()
}

///|
/// `true` if the source content was longer than `byte_limit` and was truncated.
pub fn ReadOutput::truncated(self : ReadOutput) -> Bool {
  self.truncated
}

///|
pub fn ReadOutput::byte_length(self : ReadOutput) -> Int32 {
  self.content.length()
}

// ---------------------------------------------------------------------------
// ChangeCandidates / ChurnData (optional compare / churn outputs)
// ---------------------------------------------------------------------------

///|
/// Optional output of `compare`: candidate added / removed / modified paths
/// between two snapshots. This is a *candidate* enumeration only; the manifest /
/// fingerprint is the final correctness authority (architecture redline).
#derive(Eq, Debug)
pub(all) struct ChangeCandidates {
  added : Array[String]
  removed : Array[String]
  modified : Array[String]
}

///|
/// Optional output of `churn`: paths that changed within a window.
#derive(Eq, Debug)
pub(all) struct ChurnData {
  window : String
  changed_paths : Array[String]
  change_count : Int32
}

// ---------------------------------------------------------------------------
// GitAccess trait
// ---------------------------------------------------------------------------

///|
/// The Git extension boundary. Implementations live in `platform/**`; the
/// in-package `FakeGitAccess` is an offline test double. No method may retry,
/// read the clock, or access configuration on its own.
///
/// Declared `pub(open)` (api:spi@v2) so downstream `platform/**` adapters can
/// implement it: a plain `pub trait` is readonly and rejects cross-package
/// `impl` with `[4145]`. The method set and semantics are unchanged.
pub(open) trait GitAccess {
  /// Materialize a snapshot for `source` under `policy`. Cancellation before or
  /// during preparation yields `Err(Cancelled)`. Generic over the token type
  /// because MoonBit traits are not first-class types; the bound exposes only
  /// the `CancellationToken` interface, never a concrete provider type.
  fn[T : CancellationToken] prepare(
    Self,
    source : Source,
    policy : InventoryPolicy,
    cancel : T,
  ) -> Result[SnapshotHandle, SpiError]
  /// Open a bounded pull stream over the snapshot manifest.
  fn manifest(Self, snapshot : SnapshotHandle) -> Result[
    ManifestStream,
    SpiError,
  ]
  /// Read at most `byte_limit` bytes of `path` from the snapshot. Unknown paths
  /// and negative limits are explicit errors; content is truncated (never
  /// exceeds the limit).
  fn read(Self, snapshot : SnapshotHandle, path : String, byte_limit : Int32) -> Result[
    ReadOutput,
    SpiError,
  ]
  /// Optional candidate changes between two snapshots; `None` when compare is
  /// unavailable for this source.
  fn compare(Self, previous : SnapshotHandle, current : SnapshotHandle) -> Result[
    ChangeCandidates?,
    SpiError,
  ]
  /// Optional churn for a time/change window; `None` when unavailable.
  fn churn(Self, snapshot : SnapshotHandle, window : String) -> Result[
    ChurnData?,
    SpiError,
  ]
}
