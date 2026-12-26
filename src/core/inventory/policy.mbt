///|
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
pub fn SkipCategories::binary(self : SkipCategories) -> Bool {
  self.binary
}

///|
pub fn SkipCategories::build_artifacts(self : SkipCategories) -> Bool {
  self.build_artifacts
}

///|
pub fn SkipCategories::dependency_dirs(self : SkipCategories) -> Bool {
  self.dependency_dirs
}

///|
pub fn SkipCategories::lock_files(self : SkipCategories) -> Bool {
  self.lock_files
}

///|
pub fn SkipCategories::archives(self : SkipCategories) -> Bool {
  self.archives
}

///|
pub fn SkipCategories::media(self : SkipCategories) -> Bool {
  self.media
}

///|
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
pub fn InventoryPolicy::max_total_bytes(self : InventoryPolicy) -> Int32 {
  self.max_total_bytes
}

///|
pub fn InventoryPolicy::max_files(self : InventoryPolicy) -> Int32 {
  self.max_files
}

///|
pub fn InventoryPolicy::max_file_bytes(self : InventoryPolicy) -> Int32 {
  self.max_file_bytes
}

///|
pub fn InventoryPolicy::includes(self : InventoryPolicy) -> ArrayView[String] {
  self.includes.clamped_view()
}

///|
pub fn InventoryPolicy::excludes(self : InventoryPolicy) -> ArrayView[String] {
  self.excludes.clamped_view()
}

///|
pub fn InventoryPolicy::skip(self : InventoryPolicy) -> SkipCategories {
  self.skip
}

///|
pub fn InventoryPolicy::sensitive_paths(
  self : InventoryPolicy,
) -> ArrayView[String] {
  self.sensitive_paths.clamped_view()
}
