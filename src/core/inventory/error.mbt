///|
#derive(Eq, Debug)
pub enum InventoryError {
  InvalidLimit(String)
  InvalidSize(String)
  InvalidPath(String, String)
  ReservedName(String)
  TrailingDotOrSpace(String)
  CaseInsensitiveCollision(String, String)
  DuplicatePath(String)
  TooManyFiles(Int32, Int32)
  RepositoryTooLarge(Int64, Int32)
  FileTooLarge(String, Int32, Int32)
  Model(@model.ModelError)
}

///|
pub fn InventoryError::message(self : InventoryError) -> String {
  match self {
    InvalidLimit(field) =>
      "inventory policy limit must be greater than zero: " + field
    InvalidSize(path) => "file size must not be negative: " + path
    InvalidPath(path, reason) =>
      "invalid repository path \"" + path + "\": " + reason
    ReservedName(path) => "path uses a Windows reserved device name: " + path
    TrailingDotOrSpace(path) =>
      "path segment must not end with a space or dot: " + path
    CaseInsensitiveCollision(a, b) =>
      "paths differ only by case and would collide: " + a + " vs " + b
    DuplicatePath(path) =>
      "duplicate path reported with conflicting metadata: " + path
    TooManyFiles(actual, limit) =>
      "file count " +
      actual.to_string() +
      " exceeds inventory limit " +
      limit.to_string()
    RepositoryTooLarge(actual, limit) =>
      "repository size " +
      actual.to_string() +
      " bytes exceeds inventory limit " +
      limit.to_string() +
      " bytes"
    FileTooLarge(path, size, limit) =>
      "file \"" +
      path +
      "\" is " +
      size.to_string() +
      " bytes, exceeding the per-file limit " +
      limit.to_string() +
      " bytes"
    Model(error) => error.message()
  }
}
