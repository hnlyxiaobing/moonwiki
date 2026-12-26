///|
#derive(Eq, Debug)
pub enum GraphError {
  InvalidPackagePath(String)
  DuplicateManifestPath(String)
}

///|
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
