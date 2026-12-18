///|
/// Local-directory snapshot construction (ADR-015).
///
/// When a local source is not a git repository, the adapter scans the
/// directory synchronously (native stub, no shell), hashes every regular file
/// with the same FNV-1a 64-bit digest as `@local.content_digest_bytes`, and
/// builds the same `@model.Snapshot` shape as the git plumbing path. The
/// snapshot never carries a commit: `commit=None`, `SourceKind::LocalDirectory`
/// and a deterministic content identity `local-<manifest_fingerprint>` (no
/// counter, time or absolute path).

///|
/// Sanitized local path for diagnostics (redacts URL userinfo and control
/// characters; never a credential).
fn local_diagnostic_path(path : String) -> String {
  sanitize_diagnostic(redact_userinfo(path))
}

///|
/// Map a scan failure to an explicit SPI error. Missing directories are
/// `PathNotFound`, non-directories / unreadable roots are `InvalidSource`
/// (exit 3, not a misleading provider failure), and over-limit scans are
/// explicit provider errors.
fn local_scan_error(root : String, failure : LocalFsFailure) -> @spi.SpiError {
  let safe = local_diagnostic_path(root)
  match failure {
    LocalFsMissing => @spi.PathNotFound(safe)
    LocalFsNotDirectory =>
      @spi.InvalidSource("local path is not a directory: " + safe)
    LocalFsTooLarge =>
      @spi.Provider(
        "local directory scan exceeded the supported limits (entries, path bytes, depth or file size)",
      )
    LocalFsIo => @spi.InvalidSource("local directory is not readable: " + safe)
    LocalFsMalformed =>
      @spi.Provider("local directory scan returned a malformed frame")
  }
}

///|
/// Deterministic language label for a local file: the same extension rules as
/// the git manifest path (ADR-019 C0: [`language_of`] maps unknown extensions
/// to `text`, so the label is never empty on either path).
fn local_language_of(path : String) -> String {
  let language = language_of(path)
  if language.length() > 0 {
    language
  } else {
    "text"
  }
}

///|
/// Inventory classification for a scanned local regular file. Symlinks and
/// reparse points never enter the scan, so only the include/exclude policy can
/// make an entry ineligible here.
fn classify_local_path(path : String, policy : @spi.InventoryPolicy) -> String? {
  if !policy_includes(policy, path) {
    return Some("not matched by inventory policy")
  }
  if policy_excludes(policy, path) {
    return Some("excluded by inventory policy")
  }
  None
}

///|
/// Build the local-directory snapshot plus its blob records and the count of
/// safely skipped unrepresentable names.
fn build_local_snapshot(
  root : String,
  subdir : String,
  policy : @spi.InventoryPolicy,
) -> Result[(Array[BlobRecord], @model.Snapshot, Int32), @spi.SpiError] {
  let scan = match local_scan_dir(root) {
    Ok(result) => result
    Err(failure) => return Err(local_scan_error(root, failure))
  }
  let blobs : Array[BlobRecord] = []
  let entries : Array[@model.FileEntry] = []
  let mut eligible_count : Int32 = 0
  let mut eligible_bytes : Int64 = 0
  for item in scan.entries {
    if !under_subdir(item.path, subdir) {
      continue
    }
    let repo_path = match @model.RepoPath::parse(item.path) {
      Ok(p) => p
      Err(e) =>
        return Err(
          @spi.Provider(
            "local directory contains an invalid repository path: " +
            e.message(),
          ),
        )
    }
    let reason = classify_local_path(item.path, policy)
    let eligible = match reason {
      None => true
      Some(_) => false
    }
    if eligible {
      eligible_count = eligible_count + 1
      if eligible_count > policy.max_files() {
        return Err(
          @spi.Provider(
            "snapshot exceeds max_files=" + policy.max_files().to_string(),
          ),
        )
      }
      eligible_bytes = eligible_bytes + item.size.to_int64()
      if eligible_bytes > policy.max_bytes().to_int64() {
        return Err(
          @spi.Provider(
            "snapshot exceeds max_bytes=" + policy.max_bytes().to_string(),
          ),
        )
      }
    }
    let entry = match
      @model.FileEntry::make(
        repo_path,
        item.size,
        local_language_of(item.path),
        file_kind_of(item.path),
        item.digest,
        eligible,
        reason,
        @model.Sensitivity::Normal,
      ) {
      Ok(e) => e
      Err(e) => return Err(@spi.Provider(e.message()))
    }
    entries.push(entry)
    blobs.push(BlobRecord::{
      path: item.path,
      oid: item.digest,
      size: item.size,
      eligible,
    })
  }
  let manifest_hash = manifest_fingerprint(entries)
  let snapshot_id = "local-" + manifest_hash
  let snapshot = match
    @model.Snapshot::make(
      snapshot_id,
      None,
      @model.SourceKind::LocalDirectory,
      subdir,
      policy.policy_hash(),
      manifest_hash,
      entries,
    ) {
    Ok(s) => s
    Err(e) => return Err(@spi.Provider(e.message()))
  }
  Ok((blobs, snapshot, scan.skipped))
}

///|
/// Map a local read failure to an explicit SPI error.
fn local_read_error(path : String, failure : LocalFsFailure) -> @spi.SpiError {
  let safe = sanitize_diagnostic(path)
  match failure {
    LocalFsMissing =>
      @spi.Provider(
        "local file is missing from the snapshot directory: " + safe,
      )
    LocalFsNotDirectory =>
      @spi.Provider("local snapshot path is not a regular file: " + safe)
    LocalFsTooLarge =>
      @spi.Provider("local file exceeds the supported size limit: " + safe)
    LocalFsIo => @spi.Provider("failed to read local file: " + safe)
    LocalFsMalformed =>
      @spi.Provider("local file read returned a malformed frame")
  }
}
