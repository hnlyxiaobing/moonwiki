///|
#derive(Eq, Debug)
pub enum ModelError {
  EmptyPath
  AbsolutePath
  DriveLetter
  UNCPath
  Backslash
  NulChar
  DotSegment
  DotDotSegment
  EmptySegment
  EmptyIdentity(String)
  DuplicatePath(String)
  NegativeSize
  MissingSkipReason
  UnexpectedSkipReason
  LocalDirectoryCommit
  InvalidSubdir
  InvalidLineRange(String)
  EvidencePathNotFound(String)
  EvidenceFileNotEligible(String)
  EvidenceContentHashMismatch(String)
}

///|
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
