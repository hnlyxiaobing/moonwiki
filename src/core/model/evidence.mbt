///|
/// A piece of evidence extracted from a file inside a snapshot.
///
/// Line numbers are a **1-based closed interval**: `start_line >= 1` and
/// `end_line >= start_line`. The evidence must belong to a single snapshot
/// (validated by `Snapshot::check_evidence`); cross-page `evidence_id`
/// uniqueness is the responsibility of the context / document layer and is
/// deliberately not enforced here.
#derive(Eq, Debug)
pub struct Evidence {
  evidence_id : String
  path : RepoPath
  start_line : Int32
  end_line : Int32
  content_hash : String
  excerpt_hash : String
}

///|
/// Construct an `Evidence`, validating the line range and non-empty identity
/// fields. Never panics; invalid input yields `Err`.
pub fn Evidence::make(
  evidence_id : String,
  path : RepoPath,
  start_line : Int32,
  end_line : Int32,
  content_hash : String,
  excerpt_hash : String,
) -> Result[Evidence, ModelError] {
  if evidence_id.length() == 0 {
    return Err(EmptyIdentity("evidence_id"))
  }
  if start_line < 1 {
    return Err(InvalidLineRange("start_line must be >= 1"))
  }
  if end_line < start_line {
    return Err(InvalidLineRange("end_line must be >= start_line"))
  }
  if content_hash.length() == 0 {
    return Err(EmptyIdentity("content_hash"))
  }
  if excerpt_hash.length() == 0 {
    return Err(EmptyIdentity("excerpt_hash"))
  }
  Ok(Evidence::{
    evidence_id,
    path,
    start_line,
    end_line,
    content_hash,
    excerpt_hash,
  })
}

///|
/// The page-local evidence identifier.
pub fn Evidence::evidence_id(self : Evidence) -> String {
  self.evidence_id
}

///|
/// The file this evidence was extracted from.
pub fn Evidence::path(self : Evidence) -> RepoPath {
  self.path
}

///|
/// 1-based start line of the evidence (inclusive).
pub fn Evidence::start_line(self : Evidence) -> Int32 {
  self.start_line
}

///|
/// 1-based end line of the evidence (inclusive).
pub fn Evidence::end_line(self : Evidence) -> Int32 {
  self.end_line
}

///|
/// Hash of the evidence content; must match the referenced file entry.
pub fn Evidence::content_hash(self : Evidence) -> String {
  self.content_hash
}

///|
/// Hash of the excerpt shown to the model (opaque to this package).
pub fn Evidence::excerpt_hash(self : Evidence) -> String {
  self.excerpt_hash
}
