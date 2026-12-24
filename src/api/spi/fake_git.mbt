///|
/// Offline test double for `GitAccess` (architecture §5.4 / L0 offline).
///
/// Materializes snapshots from a fixed template file set; each `prepare`
/// produces a fresh snapshot id. `manifest` / `read` / `compare` / `churn`
/// operate on prepared snapshots. There is no real filesystem, network, clock
/// or randomness: identity strings and content hashes are deterministic.
///
/// Mutable state (the prepared-entry list and the id counter) is stored in
/// array fields. MoonBit passes `self` by value, so a scalar `mut` field would
/// be mutated on the copy and lost; array contents are shared references and
/// persist across calls (verified by the package spike).
///
/// Each operation is exposed both as an inherent `pub fn` (so external tests
/// and downstream packages can call `fake.prepare(...)` directly) and as a
/// `pub impl` of `GitAccess` delegating to it (so the fake satisfies the
/// `T : GitAccess` bound used by the api assembly).

// ---------------------------------------------------------------------------
// FakeFile / FakeGitEntry
// ---------------------------------------------------------------------------

///|
/// A file in the fake template: a repository-relative path plus raw bytes.
/// `pub(all)` so tests and downstream packages can build fixtures directly.
pub(all) struct FakeFile {
  path : String
  content : Array[Byte]
}

///|
/// A prepared snapshot together with its backing bytes and optional outputs.
/// Internal to the fake; never leaked through the trait surface.
struct FakeGitEntry {
  id : String
  snapshot : @model.Snapshot
  files : Array[FakeFile]
  compare : ChangeCandidates?
  churn : ChurnData?
}

// ---------------------------------------------------------------------------
// FakeGitAccess
// ---------------------------------------------------------------------------

///|
/// An offline `GitAccess` double. Build one with `default` (a small fixture) or
/// `make` (a custom file set plus optional compare / churn outputs).
pub struct FakeGitAccess {
  template_files : Array[FakeFile]
  template_compare : ChangeCandidates?
  template_churn : ChurnData?
  entries : Array[FakeGitEntry]
  counter : Array[Int32]
}

///|
/// Default fixture: a README, a source file and a doc, with compare and churn
/// outputs pre-populated so downstream callers can exercise every method.
pub fn FakeGitAccess::default() -> Result[FakeGitAccess, SpiError] {
  let files = [
    FakeFile::{
      path: "README.md",
      content: str_bytes("# MoonWiki\n\nHello, world."),
    },
    FakeFile::{ path: "src/a.mbt", content: str_bytes("fn main() {\n  ()\n}"), },
    FakeFile::{ path: "docs/b.md", content: str_bytes("B"), },
  ]
  let compare = ChangeCandidates::{
    added: ["src/new.mbt"],
    removed: ["src/old.mbt"],
    modified: ["README.md"],
  }
  let churn = ChurnData::{
    window: "1w",
    changed_paths: ["README.md", "src/a.mbt"],
    change_count: 2,
  }
  FakeGitAccess::make(files, Some(compare), Some(churn))
}

///|
/// Build a fake from an explicit file set and optional compare / churn outputs.
pub fn FakeGitAccess::make(
  files : Array[FakeFile],
  compare : ChangeCandidates?,
  churn : ChurnData?,
) -> Result[FakeGitAccess, SpiError] {
  Ok(FakeGitAccess::{
    template_files: files,
    template_compare: compare,
    template_churn: churn,
    entries: [],
    counter: [0],
  })
}

///|
/// Number of snapshots prepared so far (test observability).
pub fn FakeGitAccess::entry_count(self : FakeGitAccess) -> Int32 {
  self.entries.length()
}

///|
/// The prepared snapshot at index `i` (test observability), or `None`.
pub fn FakeGitAccess::snapshot_at(
  self : FakeGitAccess,
  i : Int32,
) -> @model.Snapshot? {
  if i < 0 || i >= self.entries.length() {
    None
  } else {
    Some(self.entries[i].snapshot)
  }
}

///|
pub fn[T : CancellationToken] FakeGitAccess::prepare(
  self : FakeGitAccess,
  source : Source,
  policy : InventoryPolicy,
  cancel : T,
) -> Result[SnapshotHandle, SpiError] {
  if cancel.is_cancelled() {
    return Err(Cancelled)
  }
  self.counter[0] = self.counter[0] + 1
  let id = "snap-" + self.counter[0].to_string()
  let source_kind = if source.is_local() {
    @model.SourceKind::LocalDirectory
  } else {
    @model.SourceKind::Git
  }
  let commit = if source.is_local() { None } else { source.commit() }
  let snapshot = match
    build_snapshot(
      id,
      self.template_files,
      commit,
      source.subdir(),
      policy.policy_hash(),
      source_kind,
    ) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let entry = FakeGitEntry::{
    id,
    snapshot,
    files: self.template_files,
    compare: self.template_compare,
    churn: self.template_churn,
  }
  self.entries.push(entry)
  SnapshotHandle::make(id)
}

///|
pub impl GitAccess for FakeGitAccess with fn[T : CancellationToken] prepare(
  self : FakeGitAccess,
  source : Source,
  policy : InventoryPolicy,
  cancel : T,
) -> Result[SnapshotHandle, SpiError] {
  FakeGitAccess::prepare(self, source, policy, cancel)
}

///|
pub fn FakeGitAccess::manifest(
  self : FakeGitAccess,
  snapshot : SnapshotHandle,
) -> Result[ManifestStream, SpiError] {
  let entry = match find_entry(self, snapshot.snapshot_id()) {
    Some(e) => e
    None => return Err(SnapshotNotFound(snapshot.snapshot_id()))
  }
  let entries = entry.snapshot.entries()
  let pos : Array[Int32] = [0]
  let next = fn(limit : Int32) -> Result[Array[FileMetadata], SpiError] {
    let out : Array[FileMetadata] = []
    let mut n = 0
    while pos[0] < entries.length() && n < limit {
      out.push(FileMetadata::from_entry(entries.at(pos[0])))
      pos[0] = pos[0] + 1
      n = n + 1
    }
    Ok(out)
  }
  Ok(ManifestStream::make(next))
}

///|
pub impl GitAccess for FakeGitAccess with fn manifest(
  self : FakeGitAccess,
  snapshot : SnapshotHandle,
) -> Result[ManifestStream, SpiError] {
  FakeGitAccess::manifest(self, snapshot)
}

///|
pub fn FakeGitAccess::read(
  self : FakeGitAccess,
  snapshot : SnapshotHandle,
  path : String,
  byte_limit : Int32,
) -> Result[ReadOutput, SpiError] {
  if byte_limit < 0 {
    return Err(InvalidArgument("byte_limit must be >= 0"))
  }
  let entry = match find_entry(self, snapshot.snapshot_id()) {
    Some(e) => e
    None => return Err(SnapshotNotFound(snapshot.snapshot_id()))
  }
  let mut found : Array[Byte]? = None
  let mut i = 0
  while i < entry.files.length() {
    if entry.files[i].path == path {
      found = Some(entry.files[i].content)
      break
    }
    i = i + 1
  }
  let bytes = match found {
    Some(b) => b
    None => return Err(PathNotFound(path))
  }
  let total = bytes.length()
  let n = if total > byte_limit { byte_limit } else { total }
  let truncated = total > byte_limit
  let content = bytes.clamped_view(end=n).to_owned()
  Ok(ReadOutput::make(content, truncated))
}

///|
pub impl GitAccess for FakeGitAccess with fn read(
  self : FakeGitAccess,
  snapshot : SnapshotHandle,
  path : String,
  byte_limit : Int32,
) -> Result[ReadOutput, SpiError] {
  FakeGitAccess::read(self, snapshot, path, byte_limit)
}

///|
pub fn FakeGitAccess::compare(
  self : FakeGitAccess,
  previous : SnapshotHandle,
  current : SnapshotHandle,
) -> Result[ChangeCandidates?, SpiError] {
  match find_entry(self, previous.snapshot_id()) {
    Some(_) => ()
    None => return Err(SnapshotNotFound(previous.snapshot_id()))
  }
  match find_entry(self, current.snapshot_id()) {
    Some(e) => Ok(e.compare)
    None => Err(SnapshotNotFound(current.snapshot_id()))
  }
}

///|
pub impl GitAccess for FakeGitAccess with fn compare(
  self : FakeGitAccess,
  previous : SnapshotHandle,
  current : SnapshotHandle,
) -> Result[ChangeCandidates?, SpiError] {
  FakeGitAccess::compare(self, previous, current)
}

///|
pub fn FakeGitAccess::churn(
  self : FakeGitAccess,
  snapshot : SnapshotHandle,
  _window : String,
) -> Result[ChurnData?, SpiError] {
  match find_entry(self, snapshot.snapshot_id()) {
    Some(e) => Ok(e.churn)
    None => Err(SnapshotNotFound(snapshot.snapshot_id()))
  }
}

///|
pub impl GitAccess for FakeGitAccess with fn churn(
  self : FakeGitAccess,
  snapshot : SnapshotHandle,
  _window : String,
) -> Result[ChurnData?, SpiError] {
  FakeGitAccess::churn(self, snapshot, _window)
}

// ---------------------------------------------------------------------------
// helpers
// ---------------------------------------------------------------------------

///|
fn find_entry(self : FakeGitAccess, id : String) -> FakeGitEntry? {
  let mut i = 0
  while i < self.entries.length() {
    if self.entries[i].id == id {
      return Some(self.entries[i])
    }
    i = i + 1
  }
  None
}

///|
fn build_snapshot(
  id : String,
  files : Array[FakeFile],
  commit : String?,
  subdir : String,
  policy_hash : String,
  source_kind : @model.SourceKind,
) -> Result[@model.Snapshot, SpiError] {
  let entries : Array[@model.FileEntry] = []
  let mut i = 0
  while i < files.length() {
    let f = files[i]
    let rp = match @model.RepoPath::parse(f.path) {
      Ok(p) => p
      Err(e) => return Err(InvalidSource(e.message()))
    }
    let kind = fake_file_kind(f.path)
    let language = fake_language(f.path)
    let hash = fake_hash_bytes(f.content)
    let entry = match
      @model.FileEntry::make(
        rp,
        f.content.length(),
        language,
        kind,
        hash,
        true,
        None,
        @model.Sensitivity::Normal,
      ) {
      Ok(e) => e
      Err(e) => return Err(Provider(e.message()))
    }
    entries.push(entry)
    i = i + 1
  }
  let manifest_hash = "mfake-" + id
  match
    @model.Snapshot::make(
      id, commit, source_kind, subdir, policy_hash, manifest_hash, entries,
    ) {
    Ok(s) => Ok(s)
    Err(e) => Err(Provider(e.message()))
  }
}

///|
fn fake_file_kind(path : String) -> @model.FileKind {
  if path.has_suffix(".mbt") {
    @model.FileKind::Source
  } else if path.has_suffix(".md") {
    @model.FileKind::Documentation
  } else {
    @model.FileKind::Source
  }
}

///|
fn fake_language(path : String) -> String {
  // Mirror platform/git manifest language_of so fake snapshots exercise the
  // same symbol-graph language families and `text` fallback (ADR-019 C0).
  if path.has_suffix(".mbt") {
    "moonbit"
  } else if path.has_suffix(".md") || path.has_suffix(".markdown") {
    "markdown"
  } else if path.has_suffix(".json") {
    "json"
  } else if path.has_suffix(".toml") {
    "toml"
  } else if path.has_suffix(".yaml") || path.has_suffix(".yml") {
    "yaml"
  } else if path.has_suffix(".rs") {
    "rust"
  } else if path.has_suffix(".py") {
    "python"
  } else if path.has_suffix(".java") {
    "java"
  } else if path.has_suffix(".js") ||
    path.has_suffix(".jsx") ||
    path.has_suffix(".mjs") ||
    path.has_suffix(".cjs") {
    "javascript"
  } else if path.has_suffix(".ts") ||
    path.has_suffix(".tsx") ||
    path.has_suffix(".mts") ||
    path.has_suffix(".cts") {
    "typescript"
  } else if path.has_suffix(".vue") {
    "vue"
  } else if path.has_suffix(".go") {
    "go"
  } else if path.has_suffix(".c") {
    "c"
  } else if path.has_suffix(".h") {
    "c-header"
  } else {
    "text"
  }
}

///|
fn fake_hash_bytes(bytes : Array[Byte]) -> String {
  let mut h = 0
  let mut i = 0
  while i < bytes.length() {
    h = h * 31 + bytes[i].to_int()
    i = i + 1
  }
  "h" + h.to_string()
}

///|
fn str_bytes(s : String) -> Array[Byte] {
  @encoding/utf8.encode(s).to_array()
}
