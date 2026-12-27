///|
pub const DEFAULT_BM25_K1 : Double = 1.2

///|
pub const DEFAULT_BM25_B : Double = 0.75

///|
pub const INDEX_SCHEMA_VERSION : Int32 = 1

///|
#derive(Eq, Debug)
pub struct Bm25Params {
  k1 : Double
  b : Double
}

///|
fn is_finite_double(value : Double) -> Bool {
  value == value && value != @double.infinity && value != @double.neg_infinity
}

///|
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
pub fn Bm25Params::default() -> Bm25Params {
  Bm25Params::{ k1: DEFAULT_BM25_K1, b: DEFAULT_BM25_B, }
}

///|
pub fn Bm25Params::k1(self : Bm25Params) -> Double {
  self.k1
}

///|
pub fn Bm25Params::b(self : Bm25Params) -> Double {
  self.b
}

///|
#derive(Eq, Debug)
pub struct Bm25SearchWeights {
  path_weight : Double
  test_penalty : Double
  heading_weight : Double
  exact_path_boost : Double
  exact_symbol_boost : Double
  exact_phrase_boost : Double
}

///|
pub fn Bm25SearchWeights::baseline() -> Bm25SearchWeights {
  Bm25SearchWeights::{
    path_weight: 0.0,
    test_penalty: 1.0,
    heading_weight: 0.0,
    exact_path_boost: 0.0,
    exact_symbol_boost: 0.0,
    exact_phrase_boost: 0.0,
  }
}

///|
pub fn Bm25SearchWeights::path_code() -> Bm25SearchWeights {
  Bm25SearchWeights::{
    path_weight: 1.0,
    test_penalty: 0.5,
    heading_weight: 0.0,
    exact_path_boost: 0.0,
    exact_symbol_boost: 0.0,
    exact_phrase_boost: 0.0,
  }
}

///|
pub fn Bm25SearchWeights::field_code() -> Bm25SearchWeights {
  Bm25SearchWeights::{
    path_weight: 1.0,
    test_penalty: 0.5,
    heading_weight: 0.5,
    exact_path_boost: 6.0,
    exact_symbol_boost: 4.0,
    exact_phrase_boost: 4.0,
  }
}

///|
pub fn Bm25SearchWeights::path_weight(self : Bm25SearchWeights) -> Double {
  self.path_weight
}

///|
pub fn Bm25SearchWeights::test_penalty(self : Bm25SearchWeights) -> Double {
  self.test_penalty
}

///|
pub fn Bm25SearchWeights::heading_weight(self : Bm25SearchWeights) -> Double {
  self.heading_weight
}

///|
pub fn Bm25SearchWeights::exact_path_boost(self : Bm25SearchWeights) -> Double {
  self.exact_path_boost
}

///|
pub fn Bm25SearchWeights::exact_symbol_boost(
  self : Bm25SearchWeights,
) -> Double {
  self.exact_symbol_boost
}

///|
pub fn Bm25SearchWeights::exact_phrase_boost(
  self : Bm25SearchWeights,
) -> Double {
  self.exact_phrase_boost
}

///|
#derive(Eq, Debug)
pub struct TermFrequency {
  term : String
  frequency : Int32
}

///|
pub fn TermFrequency::term(self : TermFrequency) -> String {
  self.term
}

///|
pub fn TermFrequency::frequency(self : TermFrequency) -> Int32 {
  self.frequency
}

///|
#derive(Eq, Debug)
pub struct ChunkEntry {
  chunk : Chunk
  token_count : Int32
  term_frequencies : Array[TermFrequency]
}

///|
pub fn ChunkEntry::chunk(self : ChunkEntry) -> Chunk {
  self.chunk
}

///|
pub fn ChunkEntry::token_count(self : ChunkEntry) -> Int32 {
  self.token_count
}

///|
pub fn ChunkEntry::term_frequencies(self : ChunkEntry) -> Array[TermFrequency] {
  self.term_frequencies.copy()
}

///|
pub fn ChunkEntry::term_frequency(self : ChunkEntry, term : String) -> Int32 {
  lookup_frequency(self.term_frequencies, term)
}

///|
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
pub fn Bm25Index::schema_version(self : Bm25Index) -> Int32 {
  self.schema_version
}

///|
pub fn Bm25Index::params(self : Bm25Index) -> Bm25Params {
  self.params
}

///|
pub fn Bm25Index::token_policy(self : Bm25Index) -> TokenPolicy {
  self.token_policy
}

///|
pub fn Bm25Index::entries(self : Bm25Index) -> Array[ChunkEntry] {
  self.entries.copy()
}

///|
pub fn Bm25Index::length(self : Bm25Index) -> Int32 {
  self.entries.length()
}

///|
pub fn Bm25Index::is_empty(self : Bm25Index) -> Bool {
  self.entries.length() == 0
}

///|
pub fn Bm25Index::document_frequencies(
  self : Bm25Index,
) -> Array[TermFrequency] {
  self.document_frequencies.copy()
}

///|
pub fn Bm25Index::document_frequency(self : Bm25Index, term : String) -> Int32 {
  lookup_frequency(self.document_frequencies, term)
}

///|
pub fn Bm25Index::total_token_count(self : Bm25Index) -> Int32 {
  self.total_token_count
}

///|
pub fn Bm25Index::average_token_count(self : Bm25Index) -> Double {
  if self.entries.length() == 0 {
    0.0
  } else {
    self.total_token_count.to_double() / self.entries.length().to_double()
  }
}

///|
#derive(Eq, Debug)
pub struct ScoredChunk {
  chunk : Chunk
  score : Double
}

///|
pub fn ScoredChunk::chunk(self : ScoredChunk) -> Chunk {
  self.chunk
}

///|
pub fn ScoredChunk::score(self : ScoredChunk) -> Double {
  self.score
}

///|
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
pub fn build_index(chunks : Array[Chunk], params : Bm25Params) -> Bm25Index {
  build_index_with_policy(chunks, params, TokenPolicy::default())
}

///|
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
fn bm25_query_mentions_test_intent(query_tokens : Array[Token]) -> Bool {
  let intents : Array[String] = [
    "test", "tests", "testing", "spec", "specs", "fixture", "fixtures", "example",
    "examples", "benchmark", "benchmarks", "测试", "用例",
  ]
  for token in query_tokens {
    if intents.contains(token.text()) {
      return true
    }
  }
  false
}

///|
fn bm25_is_test_like_path(path : String) -> Bool {
  let lower = path.to_lower()
  lower.has_prefix("test/") ||
  lower.has_prefix("tests/") ||
  lower.has_prefix("testing/") ||
  lower.has_prefix("testdata/") ||
  lower.contains("/test/") ||
  lower.contains("/tests/") ||
  lower.contains("/testing/") ||
  lower.contains("/testdata/") ||
  lower.contains("/__tests__/") ||
  lower.contains("_test.") ||
  lower.contains("_wbtest.") ||
  lower.contains(".test.") ||
  lower.contains(".spec.")
}

///|
pub fn search_weighted(
  index : Bm25Index,
  query_tokens : Array[Token],
  limit : Int32,
  weights : Bm25SearchWeights,
) -> Array[ScoredChunk] {
  search_weighted_with_query(index, "", query_tokens, limit, weights)
}

///|
fn bm25_normalize_phrase(text : String) -> String {
  let buf = StringBuilder()
  let mut started = false
  let mut pending_space = false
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
  buf.to_string().to_lower()
}

///|
fn bm25_tokens_equal(
  left : Array[Token],
  right : Array[Token],
  left_start : Int32,
) -> Bool {
  let mut i = 0
  while i < right.length() {
    if left[left_start + i].text() != right[i].text() {
      return false
    }
    i = i + 1
  }
  true
}

///|
pub fn search_weighted_with_query(
  index : Bm25Index,
  query_text : String,
  query_tokens : Array[Token],
  limit : Int32,
  weights : Bm25SearchWeights,
) -> Array[ScoredChunk] {
  let out : Array[ScoredChunk] = []
  if limit <= 0 || query_tokens.length() == 0 || index.entries.length() == 0 {
    return out
  }
  let entry_count = index.entries.length()
  let scores : Array[Double] = []
  let mut i = 0
  while i < entry_count {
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
    while position < entry_count {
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
  let need_path_field = weights.path_weight() > 0.0 ||
    weights.exact_path_boost() > 0.0
  let path_token_arrays : Array[Array[Token]] = []
  if need_path_field {
    let path_frequencies : Array[Array[TermFrequency]] = []
    let path_lengths : Array[Int32] = []
    let path_df : @hashmap.HashMap[String, Int32] = @hashmap.HashMap([])
    let mut total_path_tokens = 0
    for entry in index.entries {
      let path_tokens = tokenize(entry.chunk().path(), index.token_policy())
      path_token_arrays.push(path_tokens)
      let frequencies = collect_term_frequencies(path_tokens)
      for frequency in frequencies {
        let term = frequency.term()
        match path_df.get(term) {
          Some(count) => path_df.set(term, count + 1)
          None => path_df.set(term, 1)
        }
      }
      path_frequencies.push(frequencies)
      path_lengths.push(path_tokens.length())
      total_path_tokens = total_path_tokens + path_tokens.length()
    }
    if weights.path_weight() > 0.0 && total_path_tokens > 0 {
      let average_path_length = total_path_tokens.to_double() / chunk_count
      for token in query_tokens {
        let term = token.text()
        let path_document_frequency = match path_df.get(term) {
          Some(count) => count
          None => 0
        }
        if path_document_frequency == 0 {
          continue
        }
        let idf = @math.ln(
          1.0 +
          (chunk_count - path_document_frequency.to_double() + 0.5) /
          (path_document_frequency.to_double() + 0.5),
        )
        let mut position = 0
        while position < entry_count {
          let term_frequency = lookup_frequency(
            path_frequencies[position],
            term,
          )
          if term_frequency > 0 {
            let frequency = term_frequency.to_double()
            let length = path_lengths[position].to_double()
            let denominator = frequency +
              index.params.k1() *
              (
                1.0 -
                index.params.b() +
                index.params.b() * length / average_path_length
              )
            scores[position] = scores[position] +
              weights.path_weight() *
              idf *
              frequency *
              (index.params.k1() + 1.0) /
              denominator
          }
          position = position + 1
        }
      }
    }
  }
  if weights.heading_weight() > 0.0 {
    let mut position = 0
    while position < entry_count {
      let headings = index.entries[position].chunk().heading_path()
      if headings.length() > 0 {
        let heading_text = StringBuilder()
        let mut first_heading = true
        for heading in headings {
          if !first_heading {
            heading_text.write_char(' ')
          }
          first_heading = false
          heading_text.write_string(heading)
        }
        let heading_tokens = tokenize(
          heading_text.to_string(),
          index.token_policy(),
        )
        let heading_set : @hashmap.HashMap[String, Unit] = @hashmap.HashMap([])
        for token in heading_tokens {
          heading_set.set(token.text(), ())
        }
        let mut matches = 0
        for token in query_tokens {
          if heading_set.contains(token.text()) {
            matches = matches + 1
          }
        }
        if matches > 0 {
          scores[position] = scores[position] +
            weights.heading_weight() * matches.to_double()
        }
      }
      position = position + 1
    }
  }
  if weights.exact_path_boost() > 0.0 && query_tokens.length() >= 2 {
    let query_len = query_tokens.length()
    let mut position = 0
    while position < entry_count {
      let path_tokens = path_token_arrays[position]
      let path_len = path_tokens.length()
      if path_len >= query_len &&
        bm25_tokens_equal(path_tokens, query_tokens, path_len - query_len) {
        scores[position] = scores[position] + weights.exact_path_boost()
      }
      position = position + 1
    }
  }
  if weights.exact_symbol_boost() > 0.0 && query_tokens.length() > 0 {
    let mut position = 0
    while position < entry_count {
      let entry = index.entries[position]
      let mut matched = false
      let symbol = entry.chunk().symbol()
      if symbol.length() > 0 {
        let symbol_tokens = tokenize(symbol, index.token_policy())
        if symbol_tokens.length() == query_tokens.length() &&
          bm25_tokens_equal(symbol_tokens, query_tokens, 0) {
          matched = true
        }
      }
      if !matched {
        let mut all_present = true
        for token in query_tokens {
          if entry.term_frequency(token.text()) == 0 {
            all_present = false
            break
          }
        }
        if all_present {
          for declared in declared_symbols_from_text(entry.chunk().text()) {
            let declared_tokens = tokenize(declared, index.token_policy())
            if declared_tokens.length() == query_tokens.length() &&
              bm25_tokens_equal(declared_tokens, query_tokens, 0) {
              matched = true
              break
            }
          }
        }
      }
      if matched {
        scores[position] = scores[position] + weights.exact_symbol_boost()
      }
      position = position + 1
    }
  }
  if weights.exact_phrase_boost() > 0.0 &&
    query_tokens.length() >= 2 &&
    query_text.length() > 0 {
    let needle = bm25_normalize_phrase(query_text)
    if needle.length() >= 4 {
      let mut position = 0
      while position < entry_count {
        let entry = index.entries[position]
        let mut all_present = true
        for token in query_tokens {
          if entry.term_frequency(token.text()) == 0 {
            all_present = false
            break
          }
        }
        if all_present &&
          bm25_normalize_phrase(entry.chunk().text()).contains(needle) {
          scores[position] = scores[position] + weights.exact_phrase_boost()
        }
        position = position + 1
      }
    }
  }
  let penalise_tests = !bm25_query_mentions_test_intent(query_tokens) &&
    weights.test_penalty() != 1.0
  let mut j = 0
  while j < entry_count {
    if scores[j] > 0.0 {
      let chunk = index.entries[j].chunk()
      let score = if penalise_tests && bm25_is_test_like_path(chunk.path()) {
        scores[j] * weights.test_penalty()
      } else {
        scores[j]
      }
      if score > 0.0 {
        out.push(ScoredChunk::{ chunk, score, })
      }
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
