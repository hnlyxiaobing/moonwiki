///|
test "bm25 params default values are explicit" {
  let params = @retrieval.Bm25Params::default()
  assert_true(params.k1() == 1.2, msg="default k1")
  assert_true(params.b() == 0.75, msg="default b")
}

///|
test "bm25 params reject a negative or non-finite k1" {
  match @retrieval.Bm25Params::make(-0.1, 0.5) {
    Ok(_) => assert_true(false, msg="negative k1 must be rejected")
    Err(e) => assert_true(e.message().contains("k1"), msg=e.message())
  }
  match @retrieval.Bm25Params::make(@double.not_a_number, 0.5) {
    Ok(_) => assert_true(false, msg="NaN k1 must be rejected")
    Err(e) => assert_true(e.message().contains("k1"), msg=e.message())
  }
  match @retrieval.Bm25Params::make(@double.infinity, 0.5) {
    Ok(_) => assert_true(false, msg="infinite k1 must be rejected")
    Err(e) => assert_true(e.message().contains("k1"), msg=e.message())
  }
}

///|
test "bm25 params reject b outside the unit interval" {
  match @retrieval.Bm25Params::make(1.2, -0.01) {
    Ok(_) => assert_true(false, msg="negative b must be rejected")
    Err(e) => assert_true(e.message().contains("b"), msg=e.message())
  }
  match @retrieval.Bm25Params::make(1.2, 1.01) {
    Ok(_) => assert_true(false, msg="b above one must be rejected")
    Err(e) => assert_true(e.message().contains("b"), msg=e.message())
  }
  match @retrieval.Bm25Params::make(1.2, @double.not_a_number) {
    Ok(_) => assert_true(false, msg="NaN b must be rejected")
    Err(e) => assert_true(e.message().contains("b"), msg=e.message())
  }
}

///|
test "bm25 params accept boundary values" {
  match @retrieval.Bm25Params::make(0.0, 0.0) {
    Ok(params) => {
      assert_true(params.k1() == 0.0, msg="zero k1 kept")
      assert_true(params.b() == 0.0, msg="zero b kept")
    }
    Err(e) => assert_true(false, msg=e.message())
  }
  match @retrieval.Bm25Params::make(2.0, 1.0) {
    Ok(params) => assert_true(params.b() == 1.0, msg="full b kept")
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "build index of no chunks is empty and versioned" {
  let index = @retrieval.build_index([], @retrieval.Bm25Params::default())
  assert_true(index.schema_version() == 1, msg="schema version")
  assert_true(index.length() == 0, msg="no entries")
  assert_true(index.is_empty(), msg="empty")
  assert_true(index.average_token_count() == 0.0, msg="zero average")
  assert_true(index.total_token_count() == 0, msg="zero total")
  assert_true(index.document_frequencies().length() == 0, msg="no terms")
}

///|
test "build index stores schema v1 chunk records" {
  let chunk = fixture_chunk("src/a.mbt", "alpha beta")
  let index = @retrieval.build_index([chunk], @retrieval.Bm25Params::default())
  let entries = index.entries()
  assert_true(entries.length() == 1, msg="one entry")
  let stored = entries[0].chunk()
  assert_true(stored.schema_version() == 1, msg="chunk schema version")
  assert_true(stored.id() == "src/a.mbt#L1-L1", msg=stored.id())
  assert_true(stored.path() == "src/a.mbt", msg=stored.path())
  assert_true(stored.text() == "alpha beta", msg=stored.text())
  assert_true(stored.kind() == @retrieval.ChunkKind::Code, msg="code kind")
}

///|
test "build index records sorted term frequencies" {
  let index = @retrieval.build_index(
    [fixture_chunk("a.mbt", "beta alpha beta")],
    @retrieval.Bm25Params::default(),
  )
  let frequencies = index.entries()[0].term_frequencies()
  assert_true(frequencies.length() == 2, msg="two distinct terms")
  assert_true(
    frequencies[0].term() == "alpha",
    msg=frequencies[0].term() + "|" + frequencies[1].term(),
  )
  assert_true(frequencies[0].frequency() == 1, msg="alpha once")
  assert_true(frequencies[1].term() == "beta", msg="sorted second")
  assert_true(frequencies[1].frequency() == 2, msg="beta twice")
  assert_true(index.entries()[0].term_frequency("beta") == 2, msg="lookup beta")
  assert_true(
    index.entries()[0].term_frequency("missing") == 0,
    msg="missing term is zero",
  )
}

///|
test "build index document frequencies count chunks not occurrences" {
  let index = @retrieval.build_index(
    [
      fixture_chunk("a.mbt", "alpha alpha alpha"),
      fixture_chunk("b.mbt", "alpha beta"),
    ],
    @retrieval.Bm25Params::default(),
  )
  assert_true(index.document_frequency("alpha") == 2, msg="alpha in two")
  assert_true(index.document_frequency("beta") == 1, msg="beta in one")
  assert_true(index.document_frequency("missing") == 0, msg="missing term")
  let global = index.document_frequencies()
  assert_true(global.length() == 2, msg="two global terms")
  assert_true(
    global[0].term() == "alpha",
    msg=global[0].term() + "|" + global[1].term(),
  )
  assert_true(global[0].frequency() == 2, msg="alpha document frequency")
}

///|
test "build index total and average token counts" {
  let index = @retrieval.build_index(
    [fixture_chunk("a.mbt", "alpha beta"), fixture_chunk("b.mbt", "gamma")],
    @retrieval.Bm25Params::default(),
  )
  assert_true(index.total_token_count() == 3, msg="three tokens")
  assert_true(index.average_token_count() == 1.5, msg="average 1.5")
}

///|
test "build index de-duplicates ids keeping the first occurrence" {
  let index = @retrieval.build_index(
    [fixture_chunk("a.mbt", "first"), fixture_chunk("a.mbt", "second")],
    @retrieval.Bm25Params::default(),
  )
  assert_true(index.length() == 1, msg="duplicate id collapsed")
  assert_true(index.entries()[0].chunk().text() == "first", msg="first wins")
}

///|
test "build index sorts entries by id regardless of input order" {
  let index = @retrieval.build_index(
    [
      fixture_chunk("z.mbt", "alpha"),
      fixture_chunk("a.mbt", "alpha"),
      fixture_chunk("m.mbt", "alpha"),
    ],
    @retrieval.Bm25Params::default(),
  )
  let chunks : Array[@retrieval.Chunk] = []
  for entry in index.entries() {
    chunks.push(entry.chunk())
  }
  assert_true(
    join_chunk_ids(chunks) == "a.mbt#L1-L1|m.mbt#L1-L1|z.mbt#L1-L1",
    msg=join_chunk_ids(chunks),
  )
}

///|
test "build index is deterministic" {
  let chunks : Array[@retrieval.Chunk] = [
    fixture_chunk("b.mbt", "alpha beta"),
    fixture_chunk("a.mbt", "beta gamma"),
  ]
  let first = @retrieval.build_index(chunks, @retrieval.Bm25Params::default())
  let second = @retrieval.build_index(chunks, @retrieval.Bm25Params::default())
  assert_true(first == second, msg="same input yields an equal index")
}

///|
test "build index uses the documented default token policy" {
  let index = @retrieval.build_index(
    [fixture_chunk("a.mbt", "FooBar")],
    @retrieval.Bm25Params::default(),
  )
  assert_true(index.document_frequency("foo") == 1, msg="split and lower")
  assert_true(index.document_frequency("bar") == 1, msg="second segment")
  assert_true(index.document_frequency("Foo") == 0, msg="case folded")
}

///|
test "build index with an explicit token policy" {
  let policy = fixture_token_policy(1, true, false, [])
  let index = @retrieval.build_index_with_policy(
    [fixture_chunk("a.mbt", "FooBar")],
    @retrieval.Bm25Params::default(),
    policy,
  )
  assert_true(index.document_frequency("Foo") == 1, msg="case preserved")
  assert_true(index.document_frequency("foo") == 0, msg="no folding")
}

///|
test "search on an empty index returns nothing" {
  let index = @retrieval.build_index([], @retrieval.Bm25Params::default())
  let results = @retrieval.search(index, fixture_tokens("alpha"), 10)
  assert_true(results.length() == 0, msg="empty index")
}

///|
test "search with an empty query returns nothing" {
  let index = @retrieval.build_index(
    [fixture_chunk("a.mbt", "alpha")],
    @retrieval.Bm25Params::default(),
  )
  let results = @retrieval.search(index, [], 10)
  assert_true(results.length() == 0, msg="empty query")
}

///|
test "search with all query terms missing returns nothing" {
  let index = @retrieval.build_index(
    [fixture_chunk("a.mbt", "alpha")],
    @retrieval.Bm25Params::default(),
  )
  let results = @retrieval.search(index, fixture_tokens("zulu"), 10)
  assert_true(results.length() == 0, msg="all miss")
}

///|
test "search with a non-positive limit returns nothing" {
  let index = @retrieval.build_index(
    [fixture_chunk("a.mbt", "alpha")],
    @retrieval.Bm25Params::default(),
  )
  assert_true(
    @retrieval.search(index, fixture_tokens("alpha"), 0).length() == 0,
    msg="zero limit",
  )
  assert_true(
    @retrieval.search(index, fixture_tokens("alpha"), -5).length() == 0,
    msg="negative limit",
  )
}

///|
test "search returns only chunks containing the query term" {
  let index = @retrieval.build_index(
    [fixture_chunk("a.mbt", "alpha"), fixture_chunk("b.mbt", "beta")],
    @retrieval.Bm25Params::default(),
  )
  let results = @retrieval.search(index, fixture_tokens("alpha"), 10)
  assert_true(results.length() == 1, msg="one match")
  assert_true(results[0].chunk().id() == "a.mbt#L1-L1", msg="matched chunk")
  assert_true(results[0].score() > 0.0, msg="positive score")
}

///|
test "search ranks higher term frequency first" {
  let index = @retrieval.build_index(
    [
      fixture_chunk("a.mbt", "alpha"),
      fixture_chunk("b.mbt", "alpha alpha"),
      fixture_chunk("c.mbt", "alpha alpha alpha"),
    ],
    fixture_params(1.2, 0.0),
  )
  let results = @retrieval.search(index, fixture_tokens("alpha"), 10)
  assert_true(
    join_scored_ids(results) == "c.mbt#L1-L1|b.mbt#L1-L1|a.mbt#L1-L1",
    msg=join_scored_ids(results),
  )
  assert_true(
    results[0].score() > results[1].score() &&
    results[1].score() > results[2].score(),
    msg="scores decrease with term frequency",
  )
}

///|
test "search term frequency gains saturate" {
  let index = @retrieval.build_index(
    [
      fixture_chunk("a.mbt", "alpha"),
      fixture_chunk("b.mbt", "alpha alpha"),
      fixture_chunk("c.mbt", "alpha alpha alpha"),
    ],
    fixture_params(1.2, 0.0),
  )
  let results = @retrieval.search(index, fixture_tokens("alpha"), 10)
  let first_gain = results[1].score() - results[2].score()
  let second_gain = results[0].score() - results[1].score()
  assert_true(first_gain > second_gain, msg="BM25 term frequency saturates")
}

///|
test "search with k1 zero ignores term frequency" {
  let index = @retrieval.build_index(
    [
      fixture_chunk("a.mbt", "alpha"),
      fixture_chunk("b.mbt", "alpha alpha alpha"),
    ],
    fixture_params(0.0, 0.75),
  )
  let results = @retrieval.search(index, fixture_tokens("alpha"), 10)
  assert_true(results.length() == 2, msg="both match")
  assert_true(
    approx_equal(results[0].score(), results[1].score()),
    msg="k1=0 removes term-frequency differences",
  )
}

///|
test "search inverse document frequency is monotone in document frequency" {
  let index = @retrieval.build_index(
    [
      fixture_chunk("a.mbt", "rare common"),
      fixture_chunk("b.mbt", "common"),
      fixture_chunk("c.mbt", "common"),
    ],
    fixture_params(1.2, 0.0),
  )
  assert_true(index.document_frequency("rare") == 1, msg="rare df")
  assert_true(index.document_frequency("common") == 3, msg="common df")
  let rare = @retrieval.search(index, fixture_tokens("rare"), 10)
  let common = @retrieval.search(index, fixture_tokens("common"), 10)
  assert_true(rare.length() == 1, msg="one rare match")
  assert_true(common.length() == 3, msg="three common matches")
  assert_true(rare[0].score() > common[0].score(), msg="rarer term weighs more")
}

///|
test "search b zero disables document length normalisation" {
  let chunks : Array[@retrieval.Chunk] = [
    fixture_chunk("short.mbt", "alpha"),
    fixture_chunk("long.mbt", "alpha beta gamma delta"),
  ]
  let flat = @retrieval.build_index(chunks, fixture_params(1.2, 0.0))
  let flat_results = @retrieval.search(flat, fixture_tokens("alpha"), 10)
  assert_true(flat_results.length() == 2, msg="both match")
  assert_true(
    approx_equal(flat_results[0].score(), flat_results[1].score()),
    msg="b=0 removes length normalisation",
  )
}

///|
test "search b one favours shorter documents" {
  let chunks : Array[@retrieval.Chunk] = [
    fixture_chunk("short.mbt", "alpha"),
    fixture_chunk("long.mbt", "alpha beta gamma delta"),
  ]
  let normalised = @retrieval.build_index(chunks, fixture_params(1.2, 1.0))
  let results = @retrieval.search(normalised, fixture_tokens("alpha"), 10)
  assert_true(results.length() == 2, msg="both match")
  assert_true(
    results[0].chunk().id() == "short.mbt#L1-L1",
    msg="shorter document first",
  )
  assert_true(results[0].score() > results[1].score(), msg="length penalty")
}

///|
test "search breaks score ties by id ascending" {
  let index = @retrieval.build_index(
    [fixture_chunk("z.mbt", "alpha"), fixture_chunk("a.mbt", "alpha")],
    fixture_params(1.2, 0.0),
  )
  let results = @retrieval.search(index, fixture_tokens("alpha"), 10)
  assert_true(
    join_scored_ids(results) == "a.mbt#L1-L1|z.mbt#L1-L1",
    msg=join_scored_ids(results),
  )
  assert_true(
    approx_equal(results[0].score(), results[1].score()),
    msg="ties have equal scores",
  )
}

///|
test "search limit truncates after deterministic ordering" {
  let index = @retrieval.build_index(
    [
      fixture_chunk("a.mbt", "alpha alpha alpha"),
      fixture_chunk("b.mbt", "alpha alpha"),
      fixture_chunk("c.mbt", "alpha"),
    ],
    fixture_params(1.2, 0.0),
  )
  let results = @retrieval.search(index, fixture_tokens("alpha"), 2)
  assert_true(
    join_scored_ids(results) == "a.mbt#L1-L1|b.mbt#L1-L1",
    msg=join_scored_ids(results),
  )
}

///|
test "search repeated query tokens count once per occurrence" {
  let index = @retrieval.build_index(
    [fixture_chunk("a.mbt", "alpha")],
    @retrieval.Bm25Params::default(),
  )
  let once = @retrieval.search(index, fixture_tokens("alpha"), 10)
  let twice = @retrieval.search(index, fixture_tokens("alpha alpha"), 10)
  assert_true(once.length() == 1, msg="single match")
  assert_true(twice.length() == 1, msg="single match twice")
  assert_true(
    approx_equal(twice[0].score(), once[0].score() * 2.0),
    msg="two query occurrences double the score",
  )
}

///|
test "search is deterministic" {
  let index = @retrieval.build_index(
    [
      fixture_chunk("a.mbt", "alpha beta"),
      fixture_chunk("b.mbt", "beta gamma"),
      fixture_chunk("c.mbt", "alpha"),
    ],
    @retrieval.Bm25Params::default(),
  )
  let first = @retrieval.search(index, fixture_tokens("alpha beta"), 10)
  let second = @retrieval.search(index, fixture_tokens("alpha beta"), 10)
  assert_true(first == second, msg="same query yields equal results")
}

///|
test "search result chunks keep schema v1 identities" {
  let index = @retrieval.build_index(
    [fixture_chunk("a.mbt", "alpha")],
    @retrieval.Bm25Params::default(),
  )
  let results = @retrieval.search(index, fixture_tokens("alpha"), 1)
  let chunk = results[0].chunk()
  assert_true(chunk.schema_version() == 1, msg="schema version")
  assert_true(chunk.id() == "a.mbt#L1-L1", msg="id")
  assert_true(chunk.start_line() == 1, msg="start line")
  assert_true(chunk.end_line() == 1, msg="end line")
}

///|
test "search_allowed equals search restricted to the allow-list" {
  let index = @retrieval.build_index(
    [
      fixture_chunk("a.mbt", "alpha beta"),
      fixture_chunk("b.mbt", "beta gamma"),
      fixture_chunk("c.mbt", "alpha alpha"),
      fixture_chunk("d.mbt", "delta"),
    ],
    fixture_params(1.2, 0.75),
  )
  let tokens = fixture_tokens("alpha beta")
  let full = @retrieval.search(index, tokens, 10)
  let allowed : Array[String] = [
    "a.mbt#L1-L1", "c.mbt#L1-L1", "b.mbt#L1-L1", "a.mbt#L1-L1",
  ]
  let scoped = @retrieval.search_allowed(index, tokens, allowed, 10)
  let expected : Array[@retrieval.ScoredChunk] = []
  for hit in full {
    let id = hit.chunk().id()
    if id == "a.mbt#L1-L1" || id == "b.mbt#L1-L1" || id == "c.mbt#L1-L1" {
      expected.push(hit)
    }
  }
  assert_eq(scoped.length(), expected.length())
  let mut i = 0
  while i < scoped.length() {
    assert_eq(scoped[i].chunk().id(), expected[i].chunk().id())
    assert_true(
      scoped[i].score() == expected[i].score(),
      msg="score must be bit-identical: " +
        scoped[i].score().to_string() +
        " vs " +
        expected[i].score().to_string(),
    )
    i = i + 1
  }
  let limited = @retrieval.search_allowed(index, tokens, allowed, 1)
  assert_eq(limited.length(), 1)
  assert_eq(limited[0].chunk().id(), scoped[0].chunk().id())
  let ghosts = @retrieval.search_allowed(
    index,
    tokens,
    ["ghost#L1-L1", "ghost#L1-L1"],
    10,
  )
  assert_eq(ghosts.length(), 0)
  assert_eq(@retrieval.search_allowed(index, tokens, [], 10).length(), 0)
  assert_eq(@retrieval.search_allowed(index, [], allowed, 10).length(), 0)
  assert_eq(@retrieval.search_allowed(index, tokens, allowed, 0).length(), 0)
  assert_eq(@retrieval.search_allowed(index, tokens, allowed, -1).length(), 0)
  assert_eq(
    @retrieval.search_allowed(index, fixture_tokens("zulu"), allowed, 10).length(),
    0,
  )
  let again = @retrieval.search_allowed(index, tokens, allowed, 10)
  assert_true(again == scoped, msg="deterministic")
}

///|
test "search_weighted path profile matches a chunk path absent from its text" {
  let index = @retrieval.build_index(
    [
      fixture_chunk("src/core/parser.mbt", "alpha beta"),
      fixture_chunk("src/core/render.mbt", "delta gamma"),
    ],
    @retrieval.Bm25Params::default(),
  )
  let tokens = fixture_tokens("parser")
  assert_eq(@retrieval.search(index, tokens, 10).length(), 0)
  let weighted = @retrieval.search_weighted(
    index,
    tokens,
    10,
    @retrieval.Bm25SearchWeights::path_code(),
  )
  assert_eq(weighted.length(), 1)
  assert_eq(weighted[0].chunk().path(), "src/core/parser.mbt")
  assert_true(weighted[0].score() > 0.0, msg="path-only hit has positive score")
  let baseline = @retrieval.search_weighted(
    index,
    tokens,
    10,
    @retrieval.Bm25SearchWeights::baseline(),
  )
  assert_eq(baseline.length(), 0)
  assert_eq(@retrieval.Bm25SearchWeights::baseline().path_weight(), 0.0)
  assert_eq(@retrieval.Bm25SearchWeights::path_code().path_weight(), 1.0)
  assert_eq(@retrieval.Bm25SearchWeights::path_code().test_penalty(), 0.5)
}

///|
test "search_weighted discounts test paths unless the query asks for tests" {
  let index = @retrieval.build_index(
    [
      fixture_chunk("src/core/widget.mbt", "needle once"),
      fixture_chunk("src/core/widget_test.mbt", "needle needle needle needle"),
    ],
    @retrieval.Bm25Params::default(),
  )
  let plain = @retrieval.search(index, fixture_tokens("needle"), 10)
  assert_eq(plain[0].chunk().path(), "src/core/widget_test.mbt")
  let weighted = @retrieval.search_weighted(
    index,
    fixture_tokens("needle"),
    10,
    @retrieval.Bm25SearchWeights::path_code(),
  )
  assert_eq(weighted.length(), 2)
  assert_eq(weighted[0].chunk().path(), "src/core/widget.mbt")
  let test_intent = @retrieval.search_weighted(
    index,
    fixture_tokens("needle test"),
    10,
    @retrieval.Bm25SearchWeights::path_code(),
  )
  assert_eq(test_intent[0].chunk().path(), "src/core/widget_test.mbt")
}

///|
test "search_weighted baseline profile equals historical search scores" {
  let index = @retrieval.build_index(
    [
      fixture_chunk("src/core/parser.mbt", "shared alpha beta shared"),
      fixture_chunk("src/core/parser_test.mbt", "shared alpha shared alpha"),
      fixture_chunk("src/core/render.mbt", "beta only"),
    ],
    @retrieval.Bm25Params::default(),
  )
  let tokens = fixture_tokens("shared alpha")
  let plain = @retrieval.search(index, tokens, 10)
  let baseline = @retrieval.search_weighted(
    index,
    tokens,
    10,
    @retrieval.Bm25SearchWeights::baseline(),
  )
  assert_eq(plain.length(), baseline.length())
  let mut i = 0
  while i < plain.length() {
    assert_eq(plain[i].chunk().id(), baseline[i].chunk().id())
    assert_eq(plain[i].score(), baseline[i].score())
    i = i + 1
  }
  let path_code = @retrieval.Bm25SearchWeights::path_code()
  assert_eq(@retrieval.search_weighted(index, [], 10, path_code).length(), 0)
  assert_eq(@retrieval.search_weighted(index, tokens, 0, path_code).length(), 0)
  assert_eq(
    @retrieval.search_weighted(index, tokens, -1, path_code).length(),
    0,
  )
  assert_eq(
    @retrieval.search_weighted(
      @retrieval.build_index([], @retrieval.Bm25Params::default()),
      tokens,
      10,
      path_code,
    ).length(),
    0,
  )
}

///|
test "field_code weights expose deterministic field and exact boosts" {
  let field = @retrieval.Bm25SearchWeights::field_code()
  assert_eq(field.path_weight(), 1.0)
  assert_eq(field.test_penalty(), 0.5)
  assert_true(field.heading_weight() > 0.0, msg="heading boost")
  assert_true(field.exact_path_boost() > 0.0, msg="exact path boost")
  assert_true(field.exact_symbol_boost() > 0.0, msg="exact symbol boost")
  assert_true(field.exact_phrase_boost() > 0.0, msg="exact phrase boost")
  for
    profile in [
      @retrieval.Bm25SearchWeights::baseline(),
      @retrieval.Bm25SearchWeights::path_code(),
    ] {
    assert_eq(profile.heading_weight(), 0.0)
    assert_eq(profile.exact_path_boost(), 0.0)
    assert_eq(profile.exact_symbol_boost(), 0.0)
    assert_eq(profile.exact_phrase_boost(), 0.0)
  }
}

///|
test "field_code exact path boost ranks the named file first" {
  let index = @retrieval.build_index(
    [
      fixture_chunk("src/core/parser.mbt", "alpha beta"),
      fixture_chunk(
        "src/core/parser_extra.mbt", "alpha alpha alpha alpha alpha",
      ),
    ],
    @retrieval.Bm25Params::default(),
  )
  let query = "src/core/parser.mbt"
  let tokens = fixture_tokens(query)
  let field = @retrieval.search_weighted_with_query(
    index,
    query,
    tokens,
    10,
    @retrieval.Bm25SearchWeights::field_code(),
  )
  assert_eq(field.length(), 2)
  assert_eq(field[0].chunk().path(), "src/core/parser.mbt")
  assert_true(
    field[0].score() > field[1].score(),
    msg="exact path boost must outrank repeated text matches",
  )
  let backslash_tokens = fixture_tokens("src\\core\\parser.mbt")
  let backslash = @retrieval.search_weighted_with_query(
    index,
    "src\\core\\parser.mbt",
    backslash_tokens,
    10,
    @retrieval.Bm25SearchWeights::field_code(),
  )
  assert_eq(backslash[0].chunk().path(), "src/core/parser.mbt")
  let suffix_tokens = fixture_tokens("parser.mbt")
  let suffix = @retrieval.search_weighted_with_query(
    index,
    "parser.mbt",
    suffix_tokens,
    10,
    @retrieval.Bm25SearchWeights::field_code(),
  )
  assert_eq(suffix[0].chunk().path(), "src/core/parser.mbt")
}

///|
test "field_code exact symbol boost prefers the declaration chunk" {
  let index = @retrieval.build_index(
    [
      fixture_chunk(
        "src/core/decl.mbt", "pub fn tokenize(x : Int) -> Int { x }",
      ),
      fixture_chunk(
        "src/core/other.mbt", "tokenize tokenize tokenize tokenize tokenize",
      ),
    ],
    @retrieval.Bm25Params::default(),
  )
  let query = "tokenize"
  let tokens = fixture_tokens(query)
  let field = @retrieval.search_weighted_with_query(
    index,
    query,
    tokens,
    10,
    @retrieval.Bm25SearchWeights::field_code(),
  )
  assert_eq(field[0].chunk().path(), "src/core/decl.mbt")
  assert_true(
    field[0].score() > field[1].score(),
    msg="exact symbol boost must prefer the declaration",
  )
  let snake = @retrieval.build_index(
    [
      fixture_chunk(
        "src/core/a.mbt", "pub fn helper() -> Int { 0 }\npub fn parse_bm25_index() -> Int { 1 }",
      ),
      fixture_chunk(
        "src/core/b.mbt", "parse bm25 index parse bm25 index parse bm25 index",
      ),
    ],
    @retrieval.Bm25Params::default(),
  )
  let snake_query = "parse_bm25_index"
  let snake_tokens = fixture_tokens(snake_query)
  let snake_result = @retrieval.search_weighted_with_query(
    snake,
    snake_query,
    snake_tokens,
    10,
    @retrieval.Bm25SearchWeights::field_code(),
  )
  assert_eq(snake_result[0].chunk().path(), "src/core/a.mbt")
}

///|
test "field_code exact phrase boost prefers the exact error message" {
  let index = @retrieval.build_index(
    [
      fixture_chunk(
        "src/core/errors.mbt", "pub fn check() -> Unit { fail(\"retry base_delay_ms must be <= max_delay_ms\") }",
      ),
      fixture_chunk(
        "src/core/other.mbt", "retry base delay ms must be max delay ms retry base delay ms must be max delay ms",
      ),
    ],
    @retrieval.Bm25Params::default(),
  )
  let query = "retry base_delay_ms must be <= max_delay_ms"
  let tokens = fixture_tokens(query)
  let field = @retrieval.search_weighted_with_query(
    index,
    query,
    tokens,
    10,
    @retrieval.Bm25SearchWeights::field_code(),
  )
  assert_eq(field[0].chunk().path(), "src/core/errors.mbt")
  assert_true(
    field[0].score() > field[1].score(),
    msg="exact phrase boost must prefer the exact error text",
  )
}

///|
fn fixture_heading_chunk(
  path : String,
  headings : Array[String],
  text : String,
) -> @retrieval.Chunk {
  match
    @retrieval.Chunk::make_checked(
      fixture_path(path),
      1,
      1 + newline_count(text),
      "markdown",
      @model.FileKind::Documentation,
      headings,
      "sha256:fixture",
      text,
    ) {
    Ok(chunk) => chunk
    Err(e) => abort("fixture heading chunk invalid: " + e.message())
  }
}

///|
test "field_code heading boost prefers matching headings deterministically" {
  let index = @retrieval.build_index(
    [
      fixture_heading_chunk("docs/a.md", ["Retry Policy"], "body only"),
      fixture_heading_chunk("docs/b.md", ["Other"], "body only"),
    ],
    @retrieval.Bm25Params::default(),
  )
  let query = "retry policy"
  let tokens = fixture_tokens(query)
  let first = @retrieval.search_weighted_with_query(
    index,
    query,
    tokens,
    10,
    @retrieval.Bm25SearchWeights::field_code(),
  )
  assert_eq(first.length(), 1)
  assert_eq(first[0].chunk().path(), "docs/a.md")
  assert_true(first[0].score() > 0.0, msg="heading-only hit scores")
  let second = @retrieval.search_weighted_with_query(
    index,
    query,
    tokens,
    10,
    @retrieval.Bm25SearchWeights::field_code(),
  )
  assert_true(first == second, msg="field_code heading search is deterministic")
  assert_eq(
    @retrieval.search_weighted_with_query(
      index,
      query,
      tokens,
      10,
      @retrieval.Bm25SearchWeights::path_code(),
    ).length(),
    0,
  )
  assert_eq(
    @retrieval.search_weighted_with_query(
      index,
      query,
      tokens,
      10,
      @retrieval.Bm25SearchWeights::baseline(),
    ).length(),
    0,
  )
}
