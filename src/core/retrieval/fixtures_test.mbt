// Shared fixtures for the blackbox L0 tests. Every helper builds values
// through the public validated constructors; the `abort` arms are unreachable
// unless a literal fixture below is wrong, so they stay out of the assertions.

///|
fn fixture_path(path : String) -> @model.RepoPath {
  match @model.RepoPath::parse(path) {
    Ok(p) => p
    Err(e) => abort("fixture path invalid: " + e.message())
  }
}

///|
fn fixture_input(
  path : String,
  kind : @model.FileKind,
  text : String,
) -> @retrieval.ChunkInput {
  match
    @retrieval.ChunkInput::make(
      fixture_path(path),
      "moonbit",
      kind,
      "sha256:fixture",
      text,
    ) {
    Ok(input) => input
    Err(e) => abort("fixture input invalid: " + e.message())
  }
}

///|
fn fixture_policy(lines : Int32, bytes : Int32) -> @retrieval.ChunkPolicy {
  match @retrieval.ChunkPolicy::make(lines, bytes) {
    Ok(policy) => policy
    Err(e) => abort("fixture policy invalid: " + e.message())
  }
}

///|
fn fixture_token_policy(
  min_length : Int32,
  split_identifiers : Bool,
  lowercase : Bool,
  stop_words : Array[String],
) -> @retrieval.TokenPolicy {
  match
    @retrieval.TokenPolicy::make(
      min_length, split_identifiers, lowercase, stop_words,
    ) {
    Ok(policy) => policy
    Err(e) => abort("fixture token policy invalid: " + e.message())
  }
}

///|
fn join_strings(parts : Array[String], sep : String) -> String {
  let buf = StringBuilder()
  let mut i = 0
  while i < parts.length() {
    if i > 0 {
      buf.write_string(sep)
    }
    buf.write_string(parts[i])
    i = i + 1
  }
  buf.to_string()
}

///|
fn chunk_texts(chunks : Array[@retrieval.Chunk]) -> Array[String] {
  let out : Array[String] = []
  let mut i = 0
  while i < chunks.length() {
    out.push(chunks[i].text())
    i = i + 1
  }
  out
}

///|
fn token_texts(tokens : Array[@retrieval.Token]) -> Array[String] {
  let out : Array[String] = []
  let mut i = 0
  while i < tokens.length() {
    out.push(tokens[i].text())
    i = i + 1
  }
  out
}
