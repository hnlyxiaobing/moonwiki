///|
#derive(Eq, Debug)
pub enum RetrievalError {
  EmptyText
  EmptyLanguage
  EmptyContentHash
  InvalidLineRange(String)
  InvalidChunkPolicy(String)
  InvalidTokenPolicy(String)
  InvalidBm25Params(String)
  InconsistentChunkText(String)
  InvalidBm25Store(String)
}

///|
pub fn RetrievalError::message(self : RetrievalError) -> String {
  match self {
    EmptyText => "chunk input text must not be empty"
    EmptyLanguage => "chunk input language must not be empty"
    EmptyContentHash => "chunk input content_hash must not be empty"
    InvalidLineRange(reason) => "chunk line range invalid: " + reason
    InvalidChunkPolicy(reason) => "chunk policy invalid: " + reason
    InvalidTokenPolicy(reason) => "token policy invalid: " + reason
    InvalidBm25Params(reason) => "bm25 params invalid: " + reason
    InconsistentChunkText(reason) => "chunk text inconsistent: " + reason
    InvalidBm25Store(reason) => "bm25 store invalid: " + reason
  }
}
