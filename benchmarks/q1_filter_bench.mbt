///|
fn q1_fixture_index() -> @retrieval.Bm25Index {
  let chunks : Array[@retrieval.Chunk] = []
  let mut i = 0
  while i < 5000 {
    let path = match
      @model.RepoPath::parse("src/file_" + i.to_string() + ".mbt") {
      Ok(p) => p
      Err(_) => abort("invalid bench fixture path")
    }
    let text = if i % 25 == 0 {
      "target alpha beta common shared " + i.to_string()
    } else {
      "common shared filler content line " + i.to_string()
    }
    let chunk = match
      @retrieval.Chunk::make(
        path,
        1,
        1,
        "moonbit",
        @model.FileKind::Source,
        [],
        "sha256:q1",
        text,
      ) {
      Ok(c) => c
      Err(_) => abort("invalid bench fixture chunk")
    }
    chunks.push(chunk)
    i = i + 1
  }
  @retrieval.build_index(chunks, @retrieval.Bm25Params::default())
}

///|
fn q1_allowed_ids(index : @retrieval.Bm25Index) -> Array[String] {
  let allowed : Array[String] = []
  let mut i = 0
  while i < 20 {
    let entry = index.entries()[i * 25]
    allowed.push(entry.chunk().id())
    i = i + 1
  }
  allowed
}

///|
test "bench: q1 full search (5000 chunks, query target alpha)" (b : @bench.T) {
  let index = q1_fixture_index()
  let tokens = @retrieval.tokenize(
    "target alpha",
    @retrieval.TokenPolicy::default(),
  )
  let limit = index.length()
  b.bench(fn() { b.keep(@retrieval.search(index, tokens, limit)) })
}

///|
test "bench: q1 allowed-scoped search (5000 chunks, 20 allowed ids)" (
  b : @bench.T,
) {
  let index = q1_fixture_index()
  let allowed = q1_allowed_ids(index)
  let tokens = @retrieval.tokenize(
    "target alpha",
    @retrieval.TokenPolicy::default(),
  )
  let limit = index.length()
  let full = @retrieval.search(index, tokens, limit)
  let scoped = @retrieval.search_allowed(index, tokens, allowed, limit)
  let expected : Array[@retrieval.ScoredChunk] = []
  for hit in full {
    if allowed.contains(hit.chunk().id()) {
      expected.push(hit)
    }
  }
  if scoped != expected {
    abort("q1 benchmark fixture: scoped search diverged from full search")
  }
  b.bench(fn() {
    b.keep(@retrieval.search_allowed(index, tokens, allowed, limit))
  })
}
