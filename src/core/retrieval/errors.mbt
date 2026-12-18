///|
/// Expected failures of the retrieval pipeline.
///
/// Every fallible public function returns `Result[_, RetrievalError]`; no
/// function in this package panics or aborts on invalid input. Variants are
/// comparable (`Eq`) and render a stable, human-readable diagnostic through
/// `message`, so L0 tests and downstream layers can assert on observable
/// outcomes without inspecting private state.
#derive(Eq, Debug)
pub enum RetrievalError {
  /// `ChunkInput`: the file text was empty (an empty input has no line to
  /// chunk, so callers should not index it).
  EmptyText
  /// `ChunkInput`: the language tag was empty.
  EmptyLanguage
  /// `ChunkInput` / `Chunk`: the content hash provided by the caller was empty.
  EmptyContentHash
  /// A chunk line range is invalid (0, negative, or `end < start`).
  InvalidLineRange(String)
  /// A `ChunkPolicy` limit is invalid (non-positive line or byte limit).
  InvalidChunkPolicy(String)
  /// A `TokenPolicy` field is invalid (negative/zero minimum length).
  InvalidTokenPolicy(String)
  /// A `Bm25Params` field is invalid (negative/NaN/infinite `k1`, or `b`
  /// outside `[0, 1]`).
  InvalidBm25Params(String)
  /// `Chunk::make_checked`: the chunk text does not contain exactly as many
  /// physical lines as the declared closed line interval.
  InconsistentChunkText(String)
  /// `parse_bm25_index`: the persisted BM25 store is missing a file, truncated,
  /// malformed, of an unsupported format/schema version, incomplete, has a
  /// digest or count mismatch, or contains duplicate/out-of-range entries
  /// (ADR-020).
  InvalidBm25Store(String)
}

///|
/// Render a stable, human-readable diagnostic for the error.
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
