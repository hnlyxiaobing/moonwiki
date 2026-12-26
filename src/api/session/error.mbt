///|
pub(all) enum SessionError {
  Closed(String)
  UseCase(@usecases.UseCaseError)
  InvalidInput(String)
}

///|
pub fn SessionError::message(self : SessionError) -> String {
  match self {
    Closed(s) => "session closed: " + s
    UseCase(e) => e.message()
    InvalidInput(s) => "invalid input: " + s
  }
}

///|
pub fn SessionError::kind(self : SessionError) -> String {
  match self {
    Closed(_) => "Closed"
    UseCase(e) => "UseCase:" + e.kind()
    InvalidInput(_) => "InvalidInput"
  }
}
