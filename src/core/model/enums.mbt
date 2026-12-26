///|
pub const LOCAL_DIRECTORY_NO_COMMIT : String = "local-directory-no-commit"

///|
#derive(Eq, Debug)
pub(all) enum SourceKind {
  Git
  LocalDirectory
}

///|
#derive(Eq, Debug)
pub(all) enum FileKind {
  Source
  Documentation
  Config
  Manifest
  Test
  Other
}

///|
#derive(Eq, Debug)
pub(all) enum Sensitivity {
  Unknown
  Normal
  Sensitive
}
