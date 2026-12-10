///|
/// Errors raised while building graph inputs.
///
/// Analysis itself is total and never fails: anomalies inside manifests are
/// reported as `GraphWarning` entries instead of errors.
#derive(Eq, Debug)
pub enum GraphError {
  /// A package root is neither the repository root nor a valid `RepoPath`.
  InvalidPackagePath(String)
  /// The caller supplied two manifest texts for the same path.
  DuplicateManifestPath(String)
}

///|
/// Render a stable, human-readable message for a graph error.
pub fn GraphError::message(self : GraphError) -> String {
  match self {
    InvalidPackagePath(path) =>
      "invalid package path `" +
      path +
      "`: must be empty or a relative RepoPath"
    DuplicateManifestPath(path) =>
      "duplicate manifest text for path `" + path + "`"
  }
}
