///|
/// Errors returned by `core:change@v1`.
///
/// Every expected failure is expressed as `Result[T, ChangeError]`; no function
/// in this package panics or aborts. Variants are comparable and render a
/// stable diagnostic via `message`, so callers and L0 tests can assert on
/// observable outcomes without reaching into private representation.
#derive(Eq, Debug)
pub enum ChangeError {
  /// A `PageState` was given an empty `page_id`.
  EmptyPageId
  /// A hash field supplied as `Some` was empty. Carries the page id and the
  /// field name.
  EmptyPageHash(String, String)
  /// `compute_changes` received two page states with the same `page_id`.
  DuplicatePageId(String)
}

///|
/// Render a stable, human-readable diagnostic for the error.
pub fn ChangeError::message(self : ChangeError) -> String {
  match self {
    EmptyPageId => "page id must not be empty"
    EmptyPageHash(page_id, field) =>
      "page `" + page_id + "` hash field must not be empty: " + field
    DuplicatePageId(page_id) => "duplicate page id: " + page_id
  }
}
