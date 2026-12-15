// `search` use case: BM25 retrieval over the snapshot's chunk index
// (architecture §6.3). Zero model, zero network.
//
// The index is rebuilt from the current snapshot on every call (the use-case
// layer owns no persistent state). When any eligible file fails to read or
// chunk, the index is partial and `partial` is surfaced in the report — never
// hidden (§6.3).

///|
/// Build the chunk index from the current snapshot, tokenize `options.query`
/// with the default policy and return the top-scoring hits.
pub fn[
  G : @spi.GitAccess,
  M,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
] search(
  services : Services[G, M, E, P],
  options : SearchOptions,
  cancel : C,
) -> Result[SearchReport, UseCaseError] {
  if options.run_id.length() == 0 {
    return Err(InvalidInput("run_id must not be empty"))
  }
  if options.query.length() == 0 {
    return Err(InvalidInput("query must not be empty"))
  }
  emit_progress(
    services.progress,
    run_event("search.start", options.run_id, 0, "index"),
  )
  // 1. Current snapshot.
  let handle = match
    services.git.prepare(options.source, options.inventory_policy, cancel) {
    Ok(h) => h
    Err(e) => return Err(from_spi(e))
  }
  let raw = match collect_raw_files(services.git, handle, cancel) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let snapshot = match
    build_canonical_snapshot(
      handle,
      options.source,
      options.inventory_policy,
      raw,
    ) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  // 2. Chunk (tracked so partial status is visible), then build the BM25 index
  //    explicitly — search is the only consumer of the in-memory index.
  let (chunks, skipped_records) = match
    read_chunks_tracked(services.git, handle, snapshot, cancel) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let skipped = skipped_records.length()
  let index = build_bm25_index(chunks)
  let partial = skipped > 0
  // 3. Tokenize + search. Query is tokenized with the same default policy used
  //    to build the index (required for BM25 term matching).
  let tokens = @retrieval.tokenize(
    options.query,
    @retrieval.TokenPolicy::default(),
  )
  let limit = if options.limit <= 0 { 10 } else { options.limit }
  let scored = @retrieval.search(index, tokens, limit)
  let hits : Array[SearchHit] = []
  for s in scored {
    let ch = s.chunk()
    hits.push(SearchHit::{
      path: ch.path(),
      start_line: ch.start_line(),
      end_line: ch.end_line(),
      score: s.score(),
      text: ch.text(),
    })
  }
  emit_progress(
    services.progress,
    run_event("search.done", options.run_id, 1, hits.length().to_string()),
  )
  Ok(SearchReport::{
    run_id: options.run_id,
    query: options.query,
    hits,
    index_chunk_count: chunks.length(),
    partial,
  })
}
