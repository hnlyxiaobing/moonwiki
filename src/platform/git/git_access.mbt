///|
/// `GitAccess` over the local `git` binary for local / bare repositories, with
/// an opt-in remote path.
///
/// Local snapshot preparation is plumbing-only: `rev-parse` resolves the
/// revision and `ls-tree` provides paths, sizes and git blob ids without a
/// checkout, so no smudge filter, hook or repository script is ever executed.
///
/// A remote `Source` is handled only by an adapter built with
/// [`GitCliAccess::with_remote`]: `clone --bare` / `fetch` materialize a
/// per-repository bare cache under the *user* OS cache directory and the same
/// plumbing then builds the snapshot. An adapter built with the classic
/// [`GitCliAccess::make`] / [`GitCliAccess::system`] constructors stays
/// offline and rejects remote sources explicitly.
///
/// Command execution is injected (`GitRunner`) so L0 tests are offline. The
/// adapter never retries: any failure is returned once as `Err`.

///|
/// One prepared snapshot plus the data `read` needs.
struct PreparedSnapshot {
  id : String
  repo_dir : String
  /// `None` for a local-directory snapshot (never a fabricated commit).
  commit : String?
  /// Set for a local-directory snapshot: the root `read` resolves files under
  /// (validated relative paths only).
  local_root : String?
  snapshot : @model.Snapshot
  blobs : Array[BlobRecord]
  /// ADR-019 G-BULK: per-snapshot blob content cache shared by every copy of
  /// this prepared snapshot (so a cached prepare reuses warmed content).
  cache : BlobCache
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
  /// `None` keeps the adapter offline (remote sources are rejected).
  remote : RemoteGitConfig?
  /// Accumulated remote warnings (e.g. plaintext-HTTP opt-in), for diagnostics.
  warnings : Array[String]
  /// Monotonic per-instance counter for private cache/askpass run directories.
  remote_counter : Array[Int32]
}

///|
/// Build an offline adapter from an injected command runner (no network).
pub fn GitCliAccess::make(runner : GitRunner) -> GitCliAccess {
  GitCliAccess::{
    runner,
    prepared: [],
    counter: [0],
    remote: None,
    warnings: [],
    remote_counter: [0],
  }
}

///|
/// Build an offline adapter backed by the system `git` binary (no shell, no
/// network).
pub fn GitCliAccess::system() -> GitCliAccess {
  GitCliAccess::make(GitRunner::system())
}

///|
/// Build a remote-capable adapter from an injected command runner and trusted
/// remote configuration (cache root, proxy, CA, credential, limits). Local
/// sources still use the same plumbing path.
pub fn GitCliAccess::with_remote(
  runner : GitRunner,
  config : RemoteGitConfig,
) -> GitCliAccess {
  GitCliAccess::{
    runner,
    prepared: [],
    counter: [0],
    remote: Some(config),
    warnings: [],
    remote_counter: [0],
  }
}

///|
/// Build a remote-capable adapter backed by the system `git` binary.
pub fn GitCliAccess::system_remote(config : RemoteGitConfig) -> GitCliAccess {
  GitCliAccess::with_remote(GitRunner::system(), config)
}

///|
/// Remote warnings observed so far (plaintext-HTTP opt-in, ...). Diagnostic
/// only; warnings never contain a credential or URL userinfo.
pub fn GitCliAccess::warnings(self : GitCliAccess) -> ArrayView[String] {
  self.warnings.clamped_view()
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
    Some(p) =>
      match p.commit {
        Some(commit) => Ok(commit)
        // ADR-015: a local directory snapshot has no commit; never fabricate
        // one for diagnostics either.
        None => Err(@spi.Provider("local directory snapshot has no commit"))
      }
    None => Err(@spi.SnapshotNotFound(snapshot.snapshot_id()))
  }
}

// ---------------------------------------------------------------------------
// prepare
// ---------------------------------------------------------------------------

///|
/// Materialize a snapshot for a local / bare repository, or for a remote URL
/// when this adapter was built with [`GitCliAccess::with_remote`].
///
/// Rejected explicitly when the adapter is offline: remote sources (never
/// networked). Invalid revisions, non-repositories and inventory over-limit
/// snapshots are explicit errors. Cancellation is checked before every git
/// invocation and after each one, so a token cancelled during `rev-parse` /
/// `ls-tree` / `clone` / `fetch` surfaces as `Cancelled` at the next boundary.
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
    return match self.remote {
      Some(config) => self.prepare_remote(source, policy, cancel, config)
      None => Err(offline_remote_error())
    }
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
  let commit = match resolve_commit_revision(self.runner, repo_dir, "HEAD") {
    Ok(commit) => commit
    Err(git_err) => {
      if cancel.is_cancelled() {
        return Err(@spi.Cancelled)
      }
      // ADR-015: a non-git local directory degrades to a content-addressed
      // local snapshot (no commit, SourceKind::LocalDirectory). A missing or
      // non-directory path and a directory with revision selectors are explicit
      // source errors, not misleading provider (exit 7) failures. A directory
      // with a `.git` entry is treated as a (possibly damaged) git repository
      // and keeps the original redacted git diagnostic; bare repositories
      // succeed in `rev-parse` above.
      match local_dir_status(repo_dir) {
        Some(LocalFsMissing) =>
          return Err(@spi.PathNotFound(local_diagnostic_path(repo_dir)))
        Some(LocalFsNotDirectory) =>
          return Err(
            @spi.InvalidSource(
              "local path is not a directory: " +
              local_diagnostic_path(repo_dir),
            ),
          )
        Some(LocalFsIo) =>
          return Err(
            @spi.InvalidSource(
              "local directory is not readable: " +
              local_diagnostic_path(repo_dir),
            ),
          )
        Some(LocalFsTooLarge | LocalFsMalformed) =>
          return Err(local_scan_error(repo_dir, LocalFsIo))
        None => ()
      }
      if local_git_marker_exists(repo_dir) {
        return Err(git_err)
      }
      if source.branch() != None ||
        source.tag() != None ||
        source.commit() != None {
        return Err(
          @spi.InvalidSource(
            "branch/tag/commit selection requires a git repository; the local path is a non-git directory",
          ),
        )
      }
      return prepare_local_directory(self, repo_dir, subdir, policy, cancel)
    }
  }
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  // ADR-019 G-HANDOFF: reuse an already-prepared local Git snapshot with the
  // same (repo_dir, resolved commit, subdir, policy_hash) key. This makes a
  // `mw generate`/`update` followed by `export_index` in the same session reuse
  // the snapshot instead of running `ls-tree` again, without adding a new
  // prepared entry or changing snapshot_id determinism.
  match
    find_cached_local_snapshot(
      self,
      repo_dir,
      commit,
      subdir,
      policy.policy_hash(),
    ) {
    Some(prepared) =>
      match @spi.SnapshotHandle::make(prepared.id) {
        Ok(handle) => return Ok(handle)
        Err(e) => return Err(e)
      }
    None => ()
  }
  snapshot_from_commit(self, repo_dir, commit, subdir, policy, cancel)
}

///|
/// Find a previously prepared local Git snapshot matching the full cache key
/// (repository directory, resolved commit, subdir, inventory policy hash).
/// Local-directory snapshots (`local_root != None`) are never matched.
fn find_cached_local_snapshot(
  self : GitCliAccess,
  repo_dir : String,
  commit : String,
  subdir : String,
  policy_hash : String,
) -> PreparedSnapshot? {
  let mut i = 0
  while i < self.prepared.length() {
    let prepared = self.prepared[i]
    if prepared.local_root == None &&
      prepared.repo_dir == repo_dir &&
      prepared.snapshot.subdir() == subdir &&
      prepared.snapshot.inventory_policy_hash() == policy_hash {
      match prepared.commit {
        Some(cached_commit) =>
          if cached_commit == commit {
            return Some(prepared)
          }
        None => ()
      }
    }
    i = i + 1
  }
  None
}

///|
/// `true` when `<root>/.git` exists (directory or worktree file). Used to keep
/// a damaged git repository on the git error path instead of treating it as a
/// plain local directory.
fn local_git_marker_exists(root : String) -> Bool {
  let marker = if root.has_suffix("/") || root.has_suffix("\\") {
    root + ".git"
  } else {
    root + "/.git"
  }
  fs_exists(marker)
}

///|
/// Build and publish a local-directory snapshot (ADR-015) with cancellation
/// observed before and after the synchronous scan.
fn[T : @spi.CancellationToken] prepare_local_directory(
  self : GitCliAccess,
  repo_dir : String,
  subdir : String,
  policy : @spi.InventoryPolicy,
  cancel : T,
) -> Result[@spi.SnapshotHandle, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  let built = match build_local_snapshot(repo_dir, subdir, policy) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  let (blobs, snapshot, skipped) = built
  if skipped > 0 {
    self.warnings.push(
      "local directory scan skipped " +
      skipped.to_string() +
      " entries with unsupported names",
    )
  }
  let snapshot_id = snapshot.snapshot_id()
  self.prepared.push(PreparedSnapshot::{
    id: snapshot_id,
    repo_dir,
    commit: None,
    local_root: Some(repo_dir),
    snapshot,
    blobs,
    cache: blob_cache_new(),
  })
  match @spi.SnapshotHandle::make(snapshot_id) {
    Ok(handle) => Ok(handle)
    Err(e) => Err(e)
  }
}

///|
/// The offline-adapter error for a remote source. Kept as the exact legacy
/// message so the existing L0 contract (no git invocation, no URL echo) holds.
fn offline_remote_error() -> @spi.SpiError {
  @spi.InvalidSource(
    "remote sources are not supported by this adapter (network access is disabled)",
  )
}

///|
/// `git rev-parse --verify <revision>^{commit}` against an explicit repository.
fn resolve_commit_revision(
  runner : GitRunner,
  repo_dir : String,
  revision : String,
) -> Result[String, @spi.SpiError] {
  let resolved = match
    run_git(runner, [
      "-C",
      repo_dir,
      "rev-parse",
      "--verify",
      revision + "^{commit}",
    ]) {
    Ok(out) => out
    Err(e) => return Err(e)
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
  Ok(commit)
}

///|
/// Publish a snapshot for an already resolved commit via `ls-tree` plumbing.
///
/// Shared by the local and remote `prepare` paths, so a remote snapshot is
/// exactly the same data structure as a local one (same ordering, eligibility
/// and family of caps). Cancellation is observed after each git call.
fn[T : @spi.CancellationToken] snapshot_from_commit(
  self : GitCliAccess,
  repo_dir : String,
  commit : String,
  subdir : String,
  policy : @spi.InventoryPolicy,
  cancel : T,
) -> Result[@spi.SnapshotHandle, @spi.SpiError] {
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
    commit: Some(commit),
    local_root: None,
    snapshot,
    blobs,
    cache: blob_cache_new(),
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
  match prepared.local_root {
    Some(root) => {
      // ADR-015: local directory snapshots read from the scanned root with the
      // same bounded/truncated semantics as the git cat-file path; truncation
      // follows the snapshot entry size.
      let read = match local_read_bytes(root, path, byte_limit) {
        Ok(value) => value
        Err(failure) => return Err(local_read_error(path, failure))
      }
      let truncated = blob.size > byte_limit
      let content = if read.content.length() > byte_limit {
        read.content.clamped_view(end=byte_limit).to_owned()
      } else {
        read.content
      }
      return Ok(@spi.ReadOutput::make(content, truncated))
    }
    None => ()
  }
  // ADR-019 G-BULK: serve a cached blob without spawning git; on a miss
  // prefetch the snapshot's eligible blobs through one or more
  // `git cat-file --batch` calls. Any batch anomaly disables batching for this
  // snapshot and falls back to the legacy per-file `cat-file blob` path.
  match blob_cache_get(prepared.cache, blob.oid) {
    Some(cached) => return Ok(cached_read_output(blob, cached, byte_limit))
    None => ()
  }
  if !blob_cache_batch_disabled(prepared.cache) &&
    !blob_cache_is_full(prepared.cache) &&
    blob.size >= 0 &&
    blob.size <= BATCH_MAX_BLOB_BYTES {
    prefetch_blobs(self, prepared)
    match blob_cache_get(prepared.cache, blob.oid) {
      Some(cached) => return Ok(cached_read_output(blob, cached, byte_limit))
      None => ()
    }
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
  // Only a complete, untruncated capture is cached; a capture-truncated read
  // keeps the historical partial-output semantics and is never memoized.
  if !content.stdout_truncated() {
    let _ = blob_cache_store(prepared.cache, blob.oid, content.stdout())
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
