///|
/// `GitAccess` over the local `git` binary for local / bare repositories.
///
/// Snapshot preparation is plumbing-only: `rev-parse` resolves the revision and
/// `ls-tree` provides paths, sizes and git blob ids without a checkout, so no
/// smudge filter, hook or repository script is ever executed. Remote sources are
/// rejected explicitly; this adapter never touches the network.
///
/// Command execution is injected (`GitRunner`) so L0 tests are offline. The
/// adapter never retries: any failure is returned once as `Err`.

///|
/// One prepared snapshot plus the data `read` needs.
struct PreparedSnapshot {
  id : String
  repo_dir : String
  commit : String
  snapshot : @model.Snapshot
  blobs : Array[BlobRecord]
}

///|
/// The concrete `GitAccess` adapter.
///
/// Mutable state lives in array cells: MoonBit passes `self` by value, so a
/// scalar `mut` field would be mutated on the copy and lost, while array
/// contents are shared references (same approach as the frozen fake).
pub struct GitCliAccess {
  runner : GitRunner
  prepared : Array[PreparedSnapshot]
  counter : Array[Int32]
}

///|
/// Build an adapter from an injected command runner.
pub fn GitCliAccess::make(runner : GitRunner) -> GitCliAccess {
  GitCliAccess::{ runner, prepared: [], counter: [0], }
}

///|
/// Build an adapter backed by the system `git` binary (no shell).
pub fn GitCliAccess::system() -> GitCliAccess {
  GitCliAccess::make(GitRunner::system())
}

///|
/// Number of snapshots prepared so far (test / diagnostic observability).
pub fn GitCliAccess::prepared_count(self : GitCliAccess) -> Int32 {
  self.prepared.length().to_int()
}

///|
/// The validated snapshot behind a handle (observability for invariant tests).
pub fn GitCliAccess::snapshot_of(
  self : GitCliAccess,
  snapshot : @spi.SnapshotHandle,
) -> Result[@model.Snapshot, @spi.SpiError] {
  match lookup(self, snapshot.snapshot_id()) {
    Some(p) => Ok(p.snapshot)
    None => Err(@spi.SnapshotNotFound(snapshot.snapshot_id()))
  }
}

///|
/// The resolved commit id behind a handle (observability; never a credential).
pub fn GitCliAccess::resolved_commit(
  self : GitCliAccess,
  snapshot : @spi.SnapshotHandle,
) -> Result[String, @spi.SpiError] {
  match lookup(self, snapshot.snapshot_id()) {
    Some(p) => Ok(p.commit)
    None => Err(@spi.SnapshotNotFound(snapshot.snapshot_id()))
  }
}

// ---------------------------------------------------------------------------
// prepare
// ---------------------------------------------------------------------------

///|
/// Materialize a snapshot for a local / bare repository.
///
/// Rejected explicitly: remote sources (never networked), invalid revisions,
/// non-repositories, and snapshots that exceed the inventory policy caps.
/// Cancellation is checked before every plumbing call and after each one, so a
/// token cancelled during `rev-parse` / `ls-tree` surfaces as `Cancelled`.
pub fn[T : @spi.CancellationToken] GitCliAccess::prepare(
  self : GitCliAccess,
  source : @spi.Source,
  policy : @spi.InventoryPolicy,
  cancel : T,
) -> Result[@spi.SnapshotHandle, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  if source.is_remote() {
    return Err(
      @spi.InvalidSource(
        "remote sources are not supported by this adapter (network access is disabled)",
      ),
    )
  }
  let repo_dir = match source.local_path() {
    Some(path) => path
    None => return Err(@spi.InvalidSource("source has no local path"))
  }
  let subdir = source.subdir()
  if subdir.length() > 0 {
    match @model.RepoPath::parse(subdir) {
      Ok(_) => ()
      Err(e) => return Err(@spi.InvalidSource(e.message()))
    }
  }
  match validate_policy_patterns(policy) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let revision = "HEAD"
  let resolved = match
    run_git(self.runner, [
      "-C",
      repo_dir,
      "rev-parse",
      "--verify",
      revision + "^{commit}",
    ]) {
    Ok(out) => out
    Err(e) => return Err(e)
  }
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  if resolved.exit_code() != 0 {
    return Err(git_error("git rev-parse", resolved))
  }
  let commit = match trim_text(resolved) {
    Ok(text) => text
    Err(e) => return Err(e)
  }
  if commit.length() == 0 {
    return Err(@spi.Provider("git rev-parse returned no commit"))
  }
  let listing = match
    run_git(self.runner, [
      "-C", repo_dir, "ls-tree", "-r", "-l", "-z", "--full-tree", commit,
    ]) {
    Ok(out) => out
    Err(e) => return Err(e)
  }
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  if listing.exit_code() != 0 {
    return Err(git_error("git ls-tree", listing))
  }
  if listing.stdout_truncated() {
    return Err(@spi.Provider("git ls-tree output exceeded the capture limit"))
  }
  let text = match trim_listing_text(listing) {
    Ok(t) => t
    Err(e) => return Err(e)
  }
  let rows = match parse_ls_tree(text) {
    Ok(r) => r
    Err(e) => return Err(e)
  }
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  self.counter[0] = self.counter[0] + 1
  let snapshot_id = snapshot_identity(
    self.counter[0],
    commit,
    policy.policy_hash(),
    subdir,
  )
  let built = match build_snapshot(rows, subdir, policy, snapshot_id, commit) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  let (blobs, snapshot) = built
  self.prepared.push(PreparedSnapshot::{
    id: snapshot_id,
    repo_dir,
    commit,
    snapshot,
    blobs,
  })
  match @spi.SnapshotHandle::make(snapshot_id) {
    Ok(handle) => Ok(handle)
    Err(e) => Err(e)
  }
}

///|
/// Deterministic snapshot id: instance counter plus a path / policy fingerprint.
fn snapshot_identity(
  counter : Int32,
  commit : String,
  policy_hash : String,
  subdir : String,
) -> String {
  let mut h : Int32 = 11
  h = fold_string(h, commit)
  h = fold_string(h, "|")
  h = fold_string(h, policy_hash)
  h = fold_string(h, "|")
  h = fold_string(h, subdir)
  "git-" + counter.to_string() + "-" + h.to_string()
}

// ---------------------------------------------------------------------------
// manifest
// ---------------------------------------------------------------------------

///|
/// Open a bounded pull stream over the snapshot manifest in sorted path order.
pub fn GitCliAccess::manifest(
  self : GitCliAccess,
  snapshot : @spi.SnapshotHandle,
) -> Result[@spi.ManifestStream, @spi.SpiError] {
  let prepared = match lookup(self, snapshot.snapshot_id()) {
    Some(p) => p
    None => return Err(@spi.SnapshotNotFound(snapshot.snapshot_id()))
  }
  let entries = prepared.snapshot.entries()
  let cursor : Array[Int32] = [0]
  let next = fn(
    limit : Int32,
  ) -> Result[Array[@spi.FileMetadata], @spi.SpiError] {
    let batch : Array[@spi.FileMetadata] = []
    let mut i : Int32 = 0
    while cursor[0] < entries.length() && i < limit {
      batch.push(@spi.FileMetadata::from_entry(entries[cursor[0]]))
      cursor[0] = cursor[0] + 1
      i = i + 1
    }
    Ok(batch)
  }
  Ok(@spi.ManifestStream::make(next))
}

// ---------------------------------------------------------------------------
// read
// ---------------------------------------------------------------------------

///|
/// Read at most `byte_limit` bytes of `path`.
///
/// Illegal paths (absolute, drive letter, UNC, backslash, `.` / `..` segments)
/// are `InvalidArgument`; paths absent from the snapshot (including ineligible
/// ones) are `PathNotFound`. The result never exceeds `byte_limit`, and
/// `truncated` is true exactly when the snapshot entry is larger.
pub fn GitCliAccess::read(
  self : GitCliAccess,
  snapshot : @spi.SnapshotHandle,
  path : String,
  byte_limit : Int32,
) -> Result[@spi.ReadOutput, @spi.SpiError] {
  if byte_limit < 0 {
    return Err(@spi.InvalidArgument("byte_limit must be >= 0"))
  }
  let prepared = match lookup(self, snapshot.snapshot_id()) {
    Some(p) => p
    None => return Err(@spi.SnapshotNotFound(snapshot.snapshot_id()))
  }
  match @model.RepoPath::parse(path) {
    Ok(_) => ()
    Err(e) => return Err(@spi.InvalidArgument(e.message()))
  }
  let blob = match find_blob(prepared.blobs, path) {
    Some(b) => if b.eligible { b } else { return Err(@spi.PathNotFound(path)) }
    None => return Err(@spi.PathNotFound(path))
  }
  let content = match
    run_git(self.runner, ["-C", prepared.repo_dir, "cat-file", "blob", blob.oid]) {
    Ok(out) => out
    Err(e) => return Err(e)
  }
  if content.exit_code() != 0 {
    return Err(git_error("git cat-file", content))
  }
  if content.stdout_truncated() && byte_limit >= CAPTURE_LIMIT {
    return Err(@spi.Provider("git cat-file output exceeded the capture limit"))
  }
  let bytes = content.stdout().to_array()
  let truncated = blob.size > byte_limit
  let content_out = if bytes.length() > byte_limit {
    bytes.clamped_view(end=byte_limit).to_owned()
  } else {
    bytes
  }
  Ok(@spi.ReadOutput::make(content_out, truncated))
}

// ---------------------------------------------------------------------------
// shared helpers
// ---------------------------------------------------------------------------

///|
fn lookup(self : GitCliAccess, id : String) -> PreparedSnapshot? {
  let mut i = 0
  while i < self.prepared.length() {
    if self.prepared[i].id == id {
      return Some(self.prepared[i])
    }
    i = i + 1
  }
  None
}

///|
fn find_blob(blobs : Array[BlobRecord], path : String) -> BlobRecord? {
  let mut i = 0
  while i < blobs.length() {
    if blobs[i].path == path {
      return Some(blobs[i])
    }
    i = i + 1
  }
  None
}

///|
/// Run one git plumbing command through the injected runner.
fn run_git(
  runner : GitRunner,
  args : Array[String],
) -> Result[GitCommandOutput, @spi.SpiError] {
  let command = match GitCommand::make("git", args, "") {
    Ok(c) => c
    Err(e) => return Err(e)
  }
  runner.run(command)
}

///|
/// Invalidate output is decoded and trimmed; invalid UTF-8 is an explicit error.
fn trim_text(output : GitCommandOutput) -> Result[String, @spi.SpiError] {
  match output.stdout_text() {
    Ok(text) => Ok(text.trim().to_owned())
    Err(e) => Err(e)
  }
}

///|
/// `ls-tree -z` output is NUL-terminated records, so trailing whitespace is
/// meaningful and only invalid UTF-8 is rejected.
fn trim_listing_text(
  output : GitCommandOutput,
) -> Result[String, @spi.SpiError] {
  output.stdout_text()
}

///|
/// Map a failed git invocation to a provider error with redacted diagnostics.
fn git_error(operation : String, output : GitCommandOutput) -> @spi.SpiError {
  let stderr = match output.stderr_text() {
    Ok(text) => sanitize_diagnostic(redact_userinfo(text))
    Err(_) => ""
  }
  if stderr.length() == 0 {
    @spi.Provider(
      operation + " failed with exit code " + output.exit_code().to_string(),
    )
  } else {
    @spi.Provider(operation + " failed: " + stderr)
  }
}

// ---------------------------------------------------------------------------
// GitAccess impl
// ---------------------------------------------------------------------------

///|
/// Frozen SPI implementation (`api:spi@v2`, traits are `pub(open)`).
/// Each method forwards to the inherent implementation; no behavior is added,
/// no retry is performed, and all failures stay `Result` values.
pub impl @spi.GitAccess for GitCliAccess with fn[T : @spi.CancellationToken] prepare(
  self : GitCliAccess,
  source : @spi.Source,
  policy : @spi.InventoryPolicy,
  cancel : T,
) -> Result[@spi.SnapshotHandle, @spi.SpiError] {
  GitCliAccess::prepare(self, source, policy, cancel)
}

///|
pub impl @spi.GitAccess for GitCliAccess with fn manifest(
  self : GitCliAccess,
  snapshot : @spi.SnapshotHandle,
) -> Result[@spi.ManifestStream, @spi.SpiError] {
  GitCliAccess::manifest(self, snapshot)
}

///|
pub impl @spi.GitAccess for GitCliAccess with fn read(
  self : GitCliAccess,
  snapshot : @spi.SnapshotHandle,
  path : String,
  byte_limit : Int32,
) -> Result[@spi.ReadOutput, @spi.SpiError] {
  GitCliAccess::read(self, snapshot, path, byte_limit)
}
