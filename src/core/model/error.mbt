///|
/// Errors returned by every validated constructor in `core:model@v1`.
///
/// All expected failures are expressed as `Result[T, ModelError]`; no
/// constructor in this package panics or aborts. Variants are comparable
/// (`Eq`) and render a stable, human-readable diagnostic via `message`, so
/// downstream code and L0 tests can assert on observable outcomes without
/// reaching into private representation.
#derive(Eq, Debug)
pub enum ModelError {
  /// `RepoPath`: the input string was empty.
  EmptyPath
  /// `RepoPath`: an absolute POSIX path (leading `/`) is not relative.
  AbsolutePath
  /// `RepoPath`: a Windows drive-letter prefix (`C:` etc.) is not allowed.
  DriveLetter
  /// `RepoPath`: a UNC path (`//server/share`) is not allowed.
  UNCPath
  /// `RepoPath`: a backslash separator is not allowed.
  Backslash
  /// `RepoPath`: a NUL byte is not allowed.
  NulChar
  /// `RepoPath`: a `.` segment is not allowed.
  DotSegment
  /// `RepoPath`: a `..` segment is not allowed.
  DotDotSegment
  /// `RepoPath`: an empty segment (leading, trailing, or consecutive `/`).
  EmptySegment
  /// A required identity or hash field was empty. Carries the field name.
  EmptyIdentity(String)
  /// `Snapshot`: two entries share the same case-sensitive path.
  DuplicatePath(String)
  /// `FileEntry`: the byte size is negative.
  NegativeSize
  /// `FileEntry`: an ineligible entry was given without a skip reason.
  MissingSkipReason
  /// `FileEntry`: an eligible entry must not carry a skip reason.
  UnexpectedSkipReason
  /// `Snapshot`: a `LocalDirectory` source must not carry a commit.
  LocalDirectoryCommit
  /// `Snapshot`: `subdir` is neither the root nor a valid `RepoPath`.
  InvalidSubdir
  /// `Evidence`: the line range is invalid (0, negative, or `end < start`).
  InvalidLineRange(String)
  /// Evidence association: the path is not present in the snapshot.
  EvidencePathNotFound(String)
  /// Evidence association: the referenced file entry is not eligible.
  EvidenceFileNotEligible(String)
  /// Evidence association: the evidence content hash does not match the entry.
  EvidenceContentHashMismatch(String)
}

///|
/// Render a stable, human-readable diagnostic for the error.
pub fn ModelError::message(self : ModelError) -> String {
  match self {
    EmptyPath => "repo path must not be empty"
    AbsolutePath => "repo path must be relative, not absolute"
    DriveLetter => "repo path must not contain a Windows drive letter"
    UNCPath => "repo path must not be a UNC path"
    Backslash => "repo path must not contain a backslash"
    NulChar => "repo path must not contain a NUL byte"
    DotSegment => "repo path must not contain a '.' segment"
    DotDotSegment => "repo path must not contain a '..' segment"
    EmptySegment => "repo path must not contain an empty segment"
    EmptyIdentity(name) => "identity/hash field must not be empty: " + name
    DuplicatePath(path) => "duplicate snapshot entry path: " + path
    NegativeSize => "file size must not be negative"
    MissingSkipReason =>
      "ineligible file entry must have a non-empty skip reason"
    UnexpectedSkipReason => "eligible file entry must not carry a skip reason"
    LocalDirectoryCommit => "LocalDirectory snapshot must not carry a commit"
    InvalidSubdir => "snapshot subdir must be the root or a valid RepoPath"
    InvalidLineRange(reason) => "evidence line range invalid: " + reason
    EvidencePathNotFound(path) => "evidence path not found in snapshot: " + path
    EvidenceFileNotEligible(path) => "evidence path is not eligible: " + path
    EvidenceContentHashMismatch(path) =>
      "evidence content hash does not match file entry: " + path
  }
}
