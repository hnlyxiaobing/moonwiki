///|
/// Errors returned by `core:inventory@v1`.
///
/// Every expected failure is expressed as `Result[T, InventoryError]`; no
/// function in this package panics or aborts. Variants are comparable and
/// render a stable diagnostic via `message`, so callers and L0 tests can assert
/// on observable outcomes without reaching into private representation.
#derive(Eq, Debug)
pub enum InventoryError {
  /// A policy limit was zero or negative. Carries the field name.
  InvalidLimit(String)
  /// A raw file entry reported a negative byte size. Carries the raw path.
  InvalidSize(String)
  /// A raw path failed `RepoPath` structural validation. Carries the raw path
  /// and the underlying model diagnostic.
  InvalidPath(String, String)
  /// A path segment uses a Windows reserved device name (CON, PRN, AUX, NUL,
  /// COM1-9, LPT1-9), including forms with an extension.
  ReservedName(String)
  /// A path segment ends with a space or a dot, which Windows silently strips.
  TrailingDotOrSpace(String)
  /// Two paths differ only by ASCII case and would collide on a
  /// case-insensitive filesystem.
  CaseInsensitiveCollision(String, String)
  /// The same case-sensitive path was reported twice with different metadata.
  DuplicatePath(String)
  /// The raw file count exceeds `max_files`. Carries actual and limit.
  TooManyFiles(Int32, Int32)
  /// The summed raw file bytes exceed `max_total_bytes`. Carries actual and
  /// limit (as `Int64` so the sum cannot overflow).
  RepositoryTooLarge(Int64, Int32)
  /// A single eligible file exceeds `max_file_bytes`. Carries path, actual
  /// size and limit. Skipped or excluded files are never read and never raise
  /// this error (ADR-025).
  FileTooLarge(String, Int32, Int32)
  /// A `core:model` invariant rejected the assembled value (for example an
  /// empty identity field or a negative size).
  Model(@model.ModelError)
}

///|
/// Render a stable, human-readable diagnostic for the error.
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
