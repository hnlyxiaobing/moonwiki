///|
/// Default BM25 term-frequency saturation parameter (`k1 = 1.2`), the
/// classical value from the Okapi BM25 literature.
pub const DEFAULT_BM25_K1 : Double = 1.2

///|
/// Default BM25 document-length normalisation parameter (`b = 0.75`).
pub const DEFAULT_BM25_B : Double = 0.75

///|
/// Schema version of the in-memory BM25 index.
///
/// The index never leaves memory in this package: it is a deterministic,
/// versioned representation whose per-chunk records follow product spec §8.4
/// (`schema_version = 1`). Persisting it to disk is a platform concern.
pub const INDEX_SCHEMA_VERSION : Int32 = 1

///|
/// Explicit BM25 scoring parameters.
///
/// Both values are supplied by the caller; the package never reads them from
/// the environment, a clock or any random source. `k1` controls term-frequency
/// saturation (`0` disables saturation) and `b` controls length normalisation
/// (`0` disables it, `1` applies it fully).
#derive(Eq, Debug)
pub struct Bm25Params {
  k1 : Double
  b : Double
}

///|
/// Check that a `Double` is neither NaN nor infinite.
fn is_finite_double(value : Double) -> Bool {
  value == value && value != @double.infinity && value != @double.neg_infinity
}

///|
/// Construct BM25 parameters, rejecting a non-finite or negative `k1` and a
/// `b` outside the closed unit interval `[0, 1]`.
///
/// `k1 = 0` is accepted and has a documented effect: every document containing
/// a query term receives the full inverse-document-frequency weight, so term
/// frequency no longer changes the score.
pub fn Bm25Params::make(
  k1 : Double,
  b : Double,
) -> Result[Bm25Params, RetrievalError] {
  if !is_finite_double(k1) || k1 < 0.0 {
    return Err(InvalidBm25Params("k1 must be finite and >= 0"))
  }
  if !is_finite_double(b) || b < 0.0 || b > 1.0 {
    return Err(InvalidBm25Params("b must be finite and within [0, 1]"))
  }
  Ok(Bm25Params::{ k1, b, })
}

///|
/// The documented default parameters: `k1 = DEFAULT_BM25_K1` and
/// `b = DEFAULT_BM25_B`.
pub fn Bm25Params::default() -> Bm25Params {
  Bm25Params::{ k1: DEFAULT_BM25_K1, b: DEFAULT_BM25_B, }
}

///|
/// The term-frequency saturation parameter (`>= 0`).
pub fn Bm25Params::k1(self : Bm25Params) -> Double {
  self.k1
}

///|
/// The document-length normalisation parameter (`0 <= b <= 1`).
pub fn Bm25Params::b(self : Bm25Params) -> Double {
  self.b
}

///|
/// One term and its count, used for both document term frequencies and global
/// document frequencies.
///
/// Arrays of this type held by [`ChunkEntry`] and [`Bm25Index`] are sorted by
/// `term` in ascending lexicographic order, so their representation is stable
/// across runs.
#derive(Eq, Debug)
pub struct TermFrequency {
  term : String
  frequency : Int32
}

///|
/// The term text.
pub fn TermFrequency::term(self : TermFrequency) -> String {
  self.term
}

///|
/// The number of occurrences (`>= 1`).
pub fn TermFrequency::frequency(self : TermFrequency) -> Int32 {
  self.frequency
}

///|
/// One indexed chunk with its deterministic token statistics.
///
/// `chunk` is the schema-v1 chunk record from product spec §8.4 (id, path,
/// line interval, language, kind, heading path, content hash and text).
/// `term_frequencies` is sorted by term and contains no zero counts.
#derive(Eq, Debug)
pub struct ChunkEntry {
  chunk : Chunk
  token_count : Int32
  term_frequencies : Array[TermFrequency]
}

///|
/// The indexed chunk record.
pub fn ChunkEntry::chunk(self : ChunkEntry) -> Chunk {
  self.chunk
}

///|
/// The chunk's token count as produced by `tokenize`.
pub fn ChunkEntry::token_count(self : ChunkEntry) -> Int32 {
  self.token_count
}

///|
/// The term frequencies of the chunk, sorted by term.
pub fn ChunkEntry::term_frequencies(self : ChunkEntry) -> Array[TermFrequency] {
  self.term_frequencies.copy()
}

///|
/// The frequency of `term` in this chunk, or `0` when absent.
pub fn ChunkEntry::term_frequency(self : ChunkEntry, term : String) -> Int32 {
  lookup_frequency(self.term_frequencies, term)
}

///|
/// A deterministic BM25 inverted index over chunks.
///
/// Construction rules (see `build_index_with_policy`):
/// - chunks are de-duplicated by `id` (the first occurrence in input order
///   wins) and stored sorted by `id` ascending;
/// - each entry's term frequencies and the global document frequencies are
///   sorted by term, so equal inputs produce an equal index;
/// - the token policy used to build the index is recorded on the index
///   (ADR-020) so queries can be tokenized consistently and a persisted store
///   can restore it;
/// - no file system, network, clock, environment or random source is used.
#derive(Eq, Debug)
pub struct Bm25Index {
  schema_version : Int32
  params : Bm25Params
  entries : Array[ChunkEntry]
  document_frequencies : Array[TermFrequency]
  total_token_count : Int32
  token_policy : TokenPolicy
}

///|
/// The in-memory index schema version, always `INDEX_SCHEMA_VERSION` (`1`).
pub fn Bm25Index::schema_version(self : Bm25Index) -> Int32 {
  self.schema_version
}

///|
/// The BM25 parameters the index was built with.
pub fn Bm25Index::params(self : Bm25Index) -> Bm25Params {
  self.params
}

///|
/// The token policy the index was built with (ADR-020).
///
/// Query text must be tokenized with this policy so query terms match the
/// indexed terms. A store parsed by `parse_bm25_index` restores the policy
/// recorded in its manifest.
pub fn Bm25Index::token_policy(self : Bm25Index) -> TokenPolicy {
  self.token_policy
}

///|
/// The indexed chunks sorted by `id` ascending.
pub fn Bm25Index::entries(self : Bm25Index) -> Array[ChunkEntry] {
  self.entries.copy()
}

///|
/// The number of indexed chunks.
pub fn Bm25Index::length(self : Bm25Index) -> Int32 {
  self.entries.length()
}

///|
/// Whether the index contains no chunks.
pub fn Bm25Index::is_empty(self : Bm25Index) -> Bool {
  self.entries.length() == 0
}

///|
/// The global term frequencies (number of chunks containing each term), sorted
/// by term.
pub fn Bm25Index::document_frequencies(
  self : Bm25Index,
) -> Array[TermFrequency] {
  self.document_frequencies.copy()
}

///|
/// The number of chunks containing `term`, or `0` when absent.
pub fn Bm25Index::document_frequency(self : Bm25Index, term : String) -> Int32 {
  lookup_frequency(self.document_frequencies, term)
}

///|
/// The total number of tokens across all indexed chunks.
pub fn Bm25Index::total_token_count(self : Bm25Index) -> Int32 {
  self.total_token_count
}

///|
/// The average token count per chunk; `0.0` for an empty index.
pub fn Bm25Index::average_token_count(self : Bm25Index) -> Double {
  if self.entries.length() == 0 {
    0.0
  } else {
    self.total_token_count.to_double() / self.entries.length().to_double()
  }
}

///|
/// One chunk returned by `search`, with its BM25 score.
///
/// Results are sorted by descending score; equal scores are ordered by chunk
/// `id` in ascending lexicographic order, which makes the output
/// deterministic.
#derive(Eq, Debug)
pub struct ScoredChunk {
  chunk : Chunk
  score : Double
}

///|
/// The matched chunk; its fields are the schema-v1 chunk record.
pub fn ScoredChunk::chunk(self : ScoredChunk) -> Chunk {
  self.chunk
}

///|
/// The BM25 score (strictly positive for every returned chunk).
pub fn ScoredChunk::score(self : ScoredChunk) -> Double {
  self.score
}

///|
/// Binary-search a term-frequency array sorted by term.
fn lookup_frequency(frequencies : Array[TermFrequency], term : String) -> Int32 {
  let mut low = 0
  let mut high = frequencies.length()
  while low < high {
    let mid = (low + high) / 2
    let ordering = frequencies[mid].term().lexical_compare(term)
    if ordering == 0 {
      return frequencies[mid].frequency()
    }
    if ordering < 0 {
      low = mid + 1
    } else {
      high = mid
    }
  }
  0
}

///|
/// Count tokens and return the non-zero term frequencies sorted by term.
fn collect_term_frequencies(tokens : Array[Token]) -> Array[TermFrequency] {
  let counts : @hashmap.HashMap[String, Int32] = @hashmap.HashMap([])
  for token in tokens {
    let term = token.text()
    match counts.get(term) {
      Some(count) => counts.set(term, count + 1)
      None => counts.set(term, 1)
    }
  }
  let out : Array[TermFrequency] = []
  for (term, frequency) in counts.iter() {
    out.push(TermFrequency::{ term, frequency, })
  }
  out.sort_by(fn(a, b) { a.term().lexical_compare(b.term()) })
  out
}

///|
/// Build a deterministic BM25 index using the documented default token policy
/// (`TokenPolicy::default()`).
///
/// Callers that tokenize queries themselves should use the same policy; for an
/// explicit policy use `build_index_with_policy`. The function is pure and
/// total: duplicate chunk ids keep their first occurrence, an empty input
/// yields an empty index, and no failure is possible at this stage.
pub fn build_index(chunks : Array[Chunk], params : Bm25Params) -> Bm25Index {
  build_index_with_policy(chunks, params, TokenPolicy::default())
}

///|
/// Build a deterministic BM25 index with an explicit token policy.
///
/// Chunks are de-duplicated by `id` (first occurrence in input order wins) and
/// then sorted by `id` ascending. Each chunk is tokenized by `tokenize` with
/// `policy`; term frequencies and document frequencies are sorted by term.
/// Document frequencies count chunks, not occurrences, and every count is
/// `>= 1`. The index carries `INDEX_SCHEMA_VERSION`.
pub fn build_index_with_policy(
  chunks : Array[Chunk],
  params : Bm25Params,
  policy : TokenPolicy,
) -> Bm25Index {
  let seen : @hashmap.HashMap[String, Unit] = @hashmap.HashMap([])
  let unique : Array[Chunk] = []
  for chunk in chunks {
    let id = chunk.id()
    if !seen.contains(id) {
      seen.set(id, ())
      unique.push(chunk)
    }
  }
  unique.sort_by(fn(a, b) { a.id().lexical_compare(b.id()) })
  let entries : Array[ChunkEntry] = []
  let document_frequencies : @hashmap.HashMap[String, Int32] = @hashmap.HashMap([],
  )
  let mut total_token_count : Int32 = 0
  for chunk in unique {
    let tokens = tokenize(chunk.text(), policy)
    let frequencies = collect_term_frequencies(tokens)
    for frequency in frequencies {
      let term = frequency.term()
      match document_frequencies.get(term) {
        Some(count) => document_frequencies.set(term, count + 1)
        None => document_frequencies.set(term, 1)
      }
    }
    entries.push(ChunkEntry::{
      chunk,
      token_count: tokens.length(),
      term_frequencies: frequencies,
    })
    total_token_count = total_token_count + tokens.length()
  }
  let global : Array[TermFrequency] = []
  for (term, frequency) in document_frequencies.iter() {
    global.push(TermFrequency::{ term, frequency, })
  }
  global.sort_by(fn(a, b) { a.term().lexical_compare(b.term()) })
  Bm25Index::{
    schema_version: INDEX_SCHEMA_VERSION,
    params,
    entries,
    document_frequencies: global,
    total_token_count,
    token_policy: policy,
  }
}

///|
/// Rank chunks against pre-tokenized query terms with standard Okapi BM25.
///
/// Scoring per query term occurrence:
///
/// `idf = ln(1 + (N - df + 0.5) / (df + 0.5))`
/// `score += idf * tf * (k1 + 1) / (tf + k1 * (1 - b + b * len / avg_len))`
///
/// where `N` is the number of indexed chunks, `df` the number of chunks
/// containing the term, `tf` the term's frequency in the chunk, `len` the
/// chunk's token count and `avg_len` the average token count. Repeated query
/// tokens contribute once per occurrence.
///
/// Results are sorted by descending score, ties by chunk `id` ascending in
/// lexicographic order.
/// Empty index, empty query, all-miss queries and `limit <= 0` yield an empty
/// array; the function never panics. Query terms must be tokenized with the
/// same policy used for `build_index` (default: `TokenPolicy::default()`).
pub fn search(
  index : Bm25Index,
  query_tokens : Array[Token],
  limit : Int32,
) -> Array[ScoredChunk] {
  let out : Array[ScoredChunk] = []
  if limit <= 0 || query_tokens.length() == 0 || index.entries.length() == 0 {
    return out
  }
  let scores : Array[Double] = []
  let mut i = 0
  while i < index.entries.length() {
    scores.push(0.0)
    i = i + 1
  }
  let chunk_count = index.entries.length().to_double()
  let average_length = index.average_token_count()
  for token in query_tokens {
    let term = token.text()
    let document_frequency = index.document_frequency(term)
    if document_frequency == 0 {
      continue
    }
    let idf = @math.ln(
      1.0 +
      (chunk_count - document_frequency.to_double() + 0.5) /
      (document_frequency.to_double() + 0.5),
    )
    let mut position = 0
    while position < index.entries.length() {
      let entry = index.entries[position]
      let term_frequency = entry.term_frequency(term)
      if term_frequency > 0 {
        let frequency = term_frequency.to_double()
        let length = entry.token_count().to_double()
        let denominator = frequency +
          index.params.k1() *
          (1.0 - index.params.b() + index.params.b() * length / average_length)
        scores[position] = scores[position] +
          idf * frequency * (index.params.k1() + 1.0) / denominator
      }
      position = position + 1
    }
  }
  let mut j = 0
  while j < index.entries.length() {
    if scores[j] > 0.0 {
      out.push(ScoredChunk::{
        chunk: index.entries[j].chunk(),
        score: scores[j],
      })
    }
    j = j + 1
  }
  out.sort_by(fn(a, b) {
    if a.score() > b.score() {
      -1
    } else if a.score() < b.score() {
      1
    } else {
      a.chunk().id().lexical_compare(b.chunk().id())
    }
  })
  if out.length() > limit {
    out.truncate(limit)
  }
  out
}

///|
/// Binary-search an index's id-sorted entries for `id`; `None` when absent.
fn find_entry_by_id(entries : Array[ChunkEntry], id : String) -> ChunkEntry? {
  let mut low = 0
  let mut high = entries.length()
  while low < high {
    let mid = (low + high) / 2
    let ordering = entries[mid].chunk().id().lexical_compare(id)
    if ordering == 0 {
      return Some(entries[mid])
    }
    if ordering < 0 {
      low = mid + 1
    } else {
      high = mid
    }
  }
  None
}

///|
/// Ranking restricted to a caller-supplied allow-list of chunk ids (ADR-019
/// Q1: page-scoped evidence selection).
///
/// Scores only chunks whose id is present in `allowed_ids`, while every BM25
/// statistic stays the full-index one (`N`, global document frequency and
/// `avg_len` from `index`), so a chunk receives the exact same score, in the
/// exact same sort order (descending score, ties by id ascending) and under the
/// same `limit` truncation as [`search`] would give that chunk over the whole
/// index. Duplicate or unknown allowed ids are ignored (a hash set is used);
/// an empty allow-list, empty query, empty index or `limit <= 0` yields an
/// empty array. Total and deterministic; never panics.
pub fn search_allowed(
  index : Bm25Index,
  query_tokens : Array[Token],
  allowed_ids : Array[String],
  limit : Int32,
) -> Array[ScoredChunk] {
  let out : Array[ScoredChunk] = []
  if limit <= 0 ||
    query_tokens.length() == 0 ||
    index.entries.length() == 0 ||
    allowed_ids.length() == 0 {
    return out
  }
  let seen : @hashmap.HashMap[String, Unit] = @hashmap.HashMap([])
  let entries : Array[ChunkEntry] = []
  for id in allowed_ids {
    if seen.contains(id) {
      continue
    }
    seen.set(id, ())
    // `entries` is sorted by chunk id ascending, so a binary search locates
    // each allowed chunk without scanning the whole index (ADR-019 Q1).
    match find_entry_by_id(index.entries, id) {
      Some(entry) => entries.push(entry)
      None => ()
    }
  }
  if entries.length() == 0 {
    return out
  }
  let scores : Array[Double] = []
  let mut seed = 0
  while seed < entries.length() {
    scores.push(0.0)
    seed = seed + 1
  }
  let chunk_count = index.entries.length().to_double()
  let average_length = index.average_token_count()
  for token in query_tokens {
    let term = token.text()
    let document_frequency = index.document_frequency(term)
    if document_frequency == 0 {
      continue
    }
    let idf = @math.ln(
      1.0 +
      (chunk_count - document_frequency.to_double() + 0.5) /
      (document_frequency.to_double() + 0.5),
    )
    let mut position = 0
    while position < entries.length() {
      let entry = entries[position]
      let term_frequency = entry.term_frequency(term)
      if term_frequency > 0 {
        let frequency = term_frequency.to_double()
        let length = entry.token_count().to_double()
        let denominator = frequency +
          index.params.k1() *
          (1.0 - index.params.b() + index.params.b() * length / average_length)
        scores[position] = scores[position] +
          idf * frequency * (index.params.k1() + 1.0) / denominator
      }
      position = position + 1
    }
  }
  let mut j = 0
  while j < entries.length() {
    if scores[j] > 0.0 {
      out.push(ScoredChunk::{ chunk: entries[j].chunk(), score: scores[j], })
    }
    j = j + 1
  }
  out.sort_by(fn(a, b) {
    if a.score() > b.score() {
      -1
    } else if a.score() < b.score() {
      1
    } else {
      a.chunk().id().lexical_compare(b.chunk().id())
    }
  })
  if out.length() > limit {
    out.truncate(limit)
  }
  out
}
