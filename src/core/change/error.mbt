///|
#derive(Eq, Debug)
pub enum ChangeError {
  EmptyPageId
  EmptyPageHash(String, String)
  DuplicatePageId(String)
}

///|
pub fn ChangeError::message(self : ChangeError) -> String {
  match self {
    EmptyPageId => "page id must not be empty"
    EmptyPageHash(page_id, field) =>
      "page `" + page_id + "` hash field must not be empty: " + field
    DuplicatePageId(page_id) => "duplicate page id: " + page_id
  }
}
