///|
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
pub fn Evidence::evidence_id(self : Evidence) -> String {
  self.evidence_id
}

///|
pub fn Evidence::path(self : Evidence) -> RepoPath {
  self.path
}

///|
pub fn Evidence::start_line(self : Evidence) -> Int32 {
  self.start_line
}

///|
pub fn Evidence::end_line(self : Evidence) -> Int32 {
  self.end_line
}

///|
pub fn Evidence::content_hash(self : Evidence) -> String {
  self.content_hash
}

///|
pub fn Evidence::excerpt_hash(self : Evidence) -> String {
  self.excerpt_hash
}
