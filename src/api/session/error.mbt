// Public error surface for api:session@v1.
//
// The Session facade wraps app:usecases@v1's `UseCaseError` and adds the
// lifecycle error `Closed` (an operation rejected on a closed Session) plus a
// boundary `InvalidInput` (path-safety / assembly validation). cli maps these
// to exit codes; the kind labels are stable for that mapping.

///|
/// Errors returned by the Session facade.
pub(all) enum SessionError {
  /// The operation was rejected because the Session is closed.
  Closed(String)
  /// An injected use case failed; wraps app:usecases@v1 UseCaseError.
  UseCase(@usecases.UseCaseError)
  /// Assembly-boundary input validation failed (path safety, empty values).
  InvalidInput(String)
}

///|
/// Human-readable diagnostic. Never contains secrets.
pub fn SessionError::message(self : SessionError) -> String {
  match self {
    Closed(s) => "session closed: " + s
    UseCase(e) => e.message()
    InvalidInput(s) => "invalid input: " + s
  }
}

///|
/// Stable machine-readable kind for exit-code mapping in cli.
pub fn SessionError::kind(self : SessionError) -> String {
  match self {
    Closed(_) => "Closed"
    UseCase(e) => "UseCase:" + e.kind()
    InvalidInput(_) => "InvalidInput"
  }
}
