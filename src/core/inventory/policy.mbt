///|
/// Categories of files an inventory policy may skip.
///
/// These are explicit policy fields, not environment-derived defaults: a
/// caller either uses `SkipCategories::all()` / `SkipCategories::none()` or
/// builds the record directly. The classification itself is deterministic and
/// name-based (no content sniffing happens in this package).
#derive(Eq, Debug)
pub struct SkipCategories {
  binary : Bool
  build_artifacts : Bool
  dependency_dirs : Bool
  lock_files : Bool
  archives : Bool
  media : Bool
}

///|
/// Enable every skip category (the product-spec default: binaries, build
/// artifacts, dependency directories, lock files, archives and media are all
/// excluded from indexing).
pub fn SkipCategories::all() -> SkipCategories {
  SkipCategories::{
    binary: true,
    build_artifacts: true,
    dependency_dirs: true,
    lock_files: true,
    archives: true,
    media: true,
  }
}

///|
/// Disable every skip category. File-level skips are then driven only by the
/// include/exclude patterns and the sensitive-path rules.
pub fn SkipCategories::none() -> SkipCategories {
  SkipCategories::{
    binary: false,
    build_artifacts: false,
    dependency_dirs: false,
    lock_files: false,
    archives: false,
    media: false,
  }
}

///|
/// Whether upstream-declared binary files are skipped.
pub fn SkipCategories::binary(self : SkipCategories) -> Bool {
  self.binary
}

///|
/// Whether build artifacts (output directories, object files, ...) are skipped.
pub fn SkipCategories::build_artifacts(self : SkipCategories) -> Bool {
  self.build_artifacts
}

///|
/// Whether dependency directories (node_modules, vendor, ...) are skipped.
pub fn SkipCategories::dependency_dirs(self : SkipCategories) -> Bool {
  self.dependency_dirs
}

///|
/// Whether dependency lock files are skipped.
pub fn SkipCategories::lock_files(self : SkipCategories) -> Bool {
  self.lock_files
}

///|
/// Whether archive files are skipped.
pub fn SkipCategories::archives(self : SkipCategories) -> Bool {
  self.archives
}

///|
/// Whether media files are skipped.
pub fn SkipCategories::media(self : SkipCategories) -> Bool {
  self.media
}

///|
/// The single authoritative inventory policy for `core:inventory@v1`.
///
/// The policy is a fully explicit value: limits, include/exclude globs, skip
/// categories and sensitive-path globs are all fields. Nothing is read from
/// the environment, the clock or a random source, so the same policy always
/// yields the same manifest for the same input.
///
/// The limits are hard caps, not advisories: `max_total_bytes` and `max_files`
/// are repository-wide caps checked over all reported files before filtering,
/// while `max_file_bytes` is a per-file read cap enforced only on entries that
/// remain eligible after classification (skipped or excluded files are never
/// read, ADR-025). Exceeding any cap yields an `InventoryError` from
/// `build_manifest`; this package never decides on its own to "allow a large
/// repository" (that switch belongs to the CLI layer).
#derive(Eq, Debug)
pub struct InventoryPolicy {
  max_total_bytes : Int32
  max_files : Int32
  max_file_bytes : Int32
  includes : Array[String]
  excludes : Array[String]
  skip : SkipCategories
  sensitive_paths : Array[String]
}

///|
/// Construct a validated policy.
///
/// All three limits must be strictly positive; zero or negative values yield
/// `Err(InvalidLimit(field))`. The pattern arrays are copied, so later
/// mutation of the caller's arrays cannot change the policy.
pub fn InventoryPolicy::make(
  max_total_bytes : Int32,
  max_files : Int32,
  max_file_bytes : Int32,
  includes : Array[String],
  excludes : Array[String],
  skip : SkipCategories,
  sensitive_paths : Array[String],
) -> Result[InventoryPolicy, InventoryError] {
  if max_total_bytes <= 0 {
    return Err(InvalidLimit("max_total_bytes"))
  }
  if max_files <= 0 {
    return Err(InvalidLimit("max_files"))
  }
  if max_file_bytes <= 0 {
    return Err(InvalidLimit("max_file_bytes"))
  }
  Ok(InventoryPolicy::{
    max_total_bytes,
    max_files,
    max_file_bytes,
    includes: includes.copy(),
    excludes: excludes.copy(),
    skip,
    sensitive_paths: sensitive_paths.copy(),
  })
}

///|
/// The product-spec safe defaults (product-spec §5.1): 1 GiB total, 50,000
/// files, 2 MiB per file, all skip categories enabled, no include/exclude
/// narrowing, and a conservative sensitive-path list (dotenv and private-key
/// material).
///
/// This is the single source of those defaults; callers must not re-declare
/// them elsewhere. The returned value is always valid, so it is not a
/// `Result`.
pub fn InventoryPolicy::default_safe() -> InventoryPolicy {
  InventoryPolicy::{
    max_total_bytes: 1_073_741_824,
    max_files: 50_000,
    max_file_bytes: 2_097_152,
    includes: [],
    excludes: [],
    skip: SkipCategories::all(),
    sensitive_paths: [
      "**/.env*", "**/*.pem", "**/*.key", "**/*.p12", "**/*.pfx", "**/id_rsa", "**/id_ed25519",
    ],
  }
}

///|
/// The maximum summed size of all reported files, in bytes.
pub fn InventoryPolicy::max_total_bytes(self : InventoryPolicy) -> Int32 {
  self.max_total_bytes
}

///|
/// The maximum number of reported files.
pub fn InventoryPolicy::max_files(self : InventoryPolicy) -> Int32 {
  self.max_files
}

///|
/// The maximum size of any single eligible (readable) file, in bytes.
pub fn InventoryPolicy::max_file_bytes(self : InventoryPolicy) -> Int32 {
  self.max_file_bytes
}

///|
/// Include glob patterns. Empty means "include everything"; a non-empty list
/// is a whitelist that a path must match unless an exclude rule wins.
pub fn InventoryPolicy::includes(self : InventoryPolicy) -> ArrayView[String] {
  self.includes.clamped_view()
}

///|
/// Exclude glob patterns. A matching path is always skipped; exclude rules win
/// over include rules when both match.
pub fn InventoryPolicy::excludes(self : InventoryPolicy) -> ArrayView[String] {
  self.excludes.clamped_view()
}

///|
/// The enabled skip categories.
pub fn InventoryPolicy::skip(self : InventoryPolicy) -> SkipCategories {
  self.skip
}

///|
/// Sensitive-path glob patterns. A matching path is recorded as
/// `Sensitivity::Sensitive` and excluded from indexing with an explicit skip
/// reason.
pub fn InventoryPolicy::sensitive_paths(
  self : InventoryPolicy,
) -> ArrayView[String] {
  self.sensitive_paths.clamped_view()
}
