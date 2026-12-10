///|
/// Raw file metadata supplied by an upstream snapshot provider.
///
/// This package performs **no** content sniffing and **no** hashing: `is_binary`
/// and `content_hash` are decided upstream. `sensitive` is an upstream
/// sensitive-content signal; the policy's sensitive-path rules are applied on
/// top of it.
///
/// Construction is intentionally unchecked; all invariants (non-negative size,
/// structurally valid path, non-empty content hash) are enforced by
/// `build_manifest`, which reports failures as `InventoryError`.
#derive(Eq, Debug)
pub struct RawFileEntry {
  path : String
  size : Int32
  language : String
  kind : @model.FileKind
  content_hash : String
  is_binary : Bool
  sensitive : Bool
}

///|
/// Build a raw file entry from upstream metadata. No validation happens here;
/// see the type documentation for where invariants are enforced.
pub fn RawFileEntry::make(
  path : String,
  size : Int32,
  language : String,
  kind : @model.FileKind,
  content_hash : String,
  is_binary : Bool,
  sensitive : Bool,
) -> RawFileEntry {
  RawFileEntry::{
    path,
    size,
    language,
    kind,
    content_hash,
    is_binary,
    sensitive,
  }
}

///|
/// The full input of one inventory run: identity fields plus the raw file list.
///
/// Identity fields (`snapshot_id`, `policy_hash`, `manifest_hash`, `commit`,
/// `source_kind`, `subdir`) are produced upstream; this package validates their
/// non-emptiness and cross-field invariants through `@model.Snapshot::make` but
/// never computes them (no cryptographic hashing here).
///
/// Construction is intentionally unchecked; `build_manifest` is the validating
/// entry point.
#derive(Eq, Debug)
pub struct InventoryInput {
  snapshot_id : String
  commit : String?
  source_kind : @model.SourceKind
  subdir : String
  policy_hash : String
  manifest_hash : String
  files : Array[RawFileEntry]
}

///|
/// Build an inventory input. The file array is copied, so later mutation of the
/// caller's array cannot change the input.
pub fn InventoryInput::make(
  snapshot_id : String,
  commit : String?,
  source_kind : @model.SourceKind,
  subdir : String,
  policy_hash : String,
  manifest_hash : String,
  files : Array[RawFileEntry],
) -> InventoryInput {
  InventoryInput::{
    snapshot_id,
    commit,
    source_kind,
    subdir,
    policy_hash,
    manifest_hash,
    files: files.copy(),
  }
}

///|
/// The successful result of `build_manifest`: the assembled snapshot plus
/// counts of eligible and skipped entries.
#derive(Eq, Debug)
pub struct ManifestResult {
  snapshot : @model.Snapshot
  eligible_count : Int32
  skipped_count : Int32
}

///|
/// The assembled, validated snapshot.
pub fn ManifestResult::snapshot(self : ManifestResult) -> @model.Snapshot {
  self.snapshot
}

///|
/// Number of entries eligible for indexing.
pub fn ManifestResult::eligible_count(self : ManifestResult) -> Int32 {
  self.eligible_count
}

///|
/// Number of entries recorded but excluded, each with a non-empty skip reason.
pub fn ManifestResult::skipped_count(self : ManifestResult) -> Int32 {
  self.skipped_count
}
