///|
const SEARCH_SNIPPET_MAX_CHARS : Int32 = 160

///|
const PREBUILT_INDEX_FALLBACK_WARNING : String = "prebuilt index unavailable or incompatible; rebuilt from source"

///|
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
  if cancel.is_cancelled() {
    return Err(Cancelled)
  }
  emit_progress(
    services.progress,
    run_event("search.start", options.run_id, 0, "index"),
  )
  let limit = if options.limit <= 0 { 10 } else { options.limit }
  let mut fallback_warning : String? = None
  match options.prebuilt_index_files {
    Some(files) =>
      match @retrieval.parse_bm25_index(files) {
        Ok(index) => {
          let tokens = @retrieval.tokenize(options.query, index.token_policy())
          let scored = @retrieval.search_weighted_with_query(
            index,
            options.query,
            tokens,
            limit,
            @retrieval.Bm25SearchWeights::field_code(),
          )
          let hits = search_hits_from_scored(scored)
          emit_progress(
            services.progress,
            run_event(
              "search.done",
              options.run_id,
              1,
              hits.length().to_string(),
            ),
          )
          return Ok(SearchReport::{
            run_id: options.run_id,
            query: options.query,
            hits,
            index_chunk_count: index.length(),
            partial: false,
            index_source: "prebuilt",
            warnings: [],
          })
        }
        Err(_) => fallback_warning = Some(PREBUILT_INDEX_FALLBACK_WARNING)
      }
    None => ()
  }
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
    canonical_snapshot_for_services(
      services,
      handle,
      options.source,
      options.inventory_policy,
      raw,
    ) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let (chunks, skipped_records) = match
    read_chunks_tracked(services.git, handle, snapshot, cancel) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let skipped = skipped_records.length()
  let index = build_bm25_index(chunks)
  let partial = skipped > 0
  let tokens = @retrieval.tokenize(options.query, index.token_policy())
  let scored = @retrieval.search_weighted_with_query(
    index,
    options.query,
    tokens,
    limit,
    @retrieval.Bm25SearchWeights::field_code(),
  )
  let hits = search_hits_from_scored(scored)
  let warnings : Array[String] = []
  match fallback_warning {
    Some(warning) => warnings.push(warning)
    None => ()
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
    index_source: "memory",
    warnings,
  })
}

///|
fn search_hits_from_scored(
  scored : Array[@retrieval.ScoredChunk],
) -> Array[SearchHit] {
  let hits : Array[SearchHit] = []
  for s in scored {
    let ch = s.chunk()
    let text = ch.text()
    hits.push(SearchHit::{
      path: ch.path(),
      start_line: ch.start_line(),
      end_line: ch.end_line(),
      score: s.score(),
      text,
      id: ch.id(),
      heading_path: ch.heading_path(),
      content_hash: ch.content_hash(),
      snippet: search_snippet(text),
    })
  }
  hits
}

///|
fn search_normalize_single_line(text : String) -> String {
  let buf = StringBuilder()
  let mut pending_space = false
  let mut started = false
  for c in text {
    if c.is_whitespace() {
      if started {
        pending_space = true
      }
    } else {
      if pending_space {
        buf.write_char(' ')
        pending_space = false
      }
      buf.write_char(c)
      started = true
    }
  }
  buf.to_string()
}

///|
fn search_snippet(text : String) -> String {
  let normalized = search_normalize_single_line(text)
  if normalized.char_length() <= SEARCH_SNIPPET_MAX_CHARS {
    return normalized
  }
  let keep = SEARCH_SNIPPET_MAX_CHARS - 3
  let buf = StringBuilder()
  let mut count = 0
  for c in normalized {
    if count >= keep {
      break
    }
    buf.write_char(c)
    count = count + 1
  }
  buf.to_string() + "..."
}
