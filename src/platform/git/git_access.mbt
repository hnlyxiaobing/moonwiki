///|
struct PreparedSnapshot {
  id : String
  repo_dir : String
  commit : String?
  local_root : String?
  snapshot : @model.Snapshot
  blobs : Array[BlobRecord]
  cache : BlobCache
}

///|
pub struct GitCliAccess {
  runner : GitRunner
  prepared : Array[PreparedSnapshot]
  counter : Array[Int32]
  remote : RemoteGitConfig?
  warnings : Array[String]
}

///|
pub fn GitCliAccess::make(runner : GitRunner) -> GitCliAccess {
  GitCliAccess::{
    runner,
    prepared: [],
    counter: [0],
    remote: None,
    warnings: [],
  }
}

///|
pub fn GitCliAccess::system() -> GitCliAccess {
  GitCliAccess::make(GitRunner::system())
}

///|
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
  }
}

///|
pub fn GitCliAccess::system_remote(config : RemoteGitConfig) -> GitCliAccess {
  GitCliAccess::with_remote(GitRunner::system(), config)
}

///|
pub fn GitCliAccess::warnings(self : GitCliAccess) -> ArrayView[String] {
  self.warnings.clamped_view()
}

///|
pub fn GitCliAccess::prepared_count(self : GitCliAccess) -> Int32 {
  self.prepared.length().to_int()
}

///|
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
pub fn GitCliAccess::resolved_commit(
  self : GitCliAccess,
  snapshot : @spi.SnapshotHandle,
) -> Result[String, @spi.SpiError] {
  match lookup(self, snapshot.snapshot_id()) {
    Some(p) =>
      match p.commit {
        Some(commit) => Ok(commit)
        None =>
          Err(@spi.InvalidSource("local directory snapshot has no commit"))
      }
    None => Err(@spi.SnapshotNotFound(snapshot.snapshot_id()))
  }
}

///|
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
        let detail = git_err.message()
        if detail.contains("Needed a single revision") ||
          detail.contains("unknown revision") ||
          detail.contains("ambiguous argument") ||
          detail.contains("bad revision") ||
          detail.contains("not a valid object name") {
          return Err(
            @spi.InvalidSource(
              "git repository has no commits yet; commit once or point mw at a non-git directory",
            ),
          )
        }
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
fn local_git_marker_exists(root : String) -> Bool {
  let marker = if root.has_suffix("/") || root.has_suffix("\\") {
    root + ".git"
  } else {
    root + "/.git"
  }
  fs_exists(marker)
}

///|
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
fn offline_remote_error() -> @spi.SpiError {
  @spi.InvalidSource(
    "remote sources are not supported by this adapter (network access is disabled)",
  )
}

///|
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
    return Err(@spi.InvalidSource("git rev-parse returned no commit"))
  }
  Ok(commit)
}

///|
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
    return Err(
      @spi.InvalidSource("git ls-tree output exceeded the capture limit"),
    )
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

///|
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

///|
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
    return Err(
      @spi.InvalidSource("git cat-file output exceeded the capture limit"),
    )
  }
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
fn trim_text(output : GitCommandOutput) -> Result[String, @spi.SpiError] {
  match output.stdout_text() {
    Ok(text) => Ok(text.trim().to_owned())
    Err(e) => Err(e)
  }
}

///|
fn trim_listing_text(
  output : GitCommandOutput,
) -> Result[String, @spi.SpiError] {
  output.stdout_text()
}

///|
fn git_error(operation : String, output : GitCommandOutput) -> @spi.SpiError {
  let stderr = match output.stderr_text() {
    Ok(text) => sanitize_diagnostic(redact_userinfo(text))
    Err(_) => ""
  }
  if stderr.length() == 0 {
    @spi.InvalidSource(
      operation + " failed with exit code " + output.exit_code().to_string(),
    )
  } else {
    @spi.InvalidSource(operation + " failed: " + stderr)
  }
}

///|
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
