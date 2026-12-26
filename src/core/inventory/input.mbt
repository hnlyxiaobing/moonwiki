///|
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
#derive(Eq, Debug)
pub struct ManifestResult {
  snapshot : @model.Snapshot
  eligible_count : Int32
  skipped_count : Int32
}

///|
pub fn ManifestResult::snapshot(self : ManifestResult) -> @model.Snapshot {
  self.snapshot
}

///|
pub fn ManifestResult::eligible_count(self : ManifestResult) -> Int32 {
  self.eligible_count
}

///|
pub fn ManifestResult::skipped_count(self : ManifestResult) -> Int32 {
  self.skipped_count
}
