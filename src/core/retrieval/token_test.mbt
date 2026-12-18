// Blackbox L0 tests for deterministic tokenization (segment 1 of
// core:retrieval; the contract is frozen by M1-core-retrieval-002).

///|
test "tokenize returns nothing for empty text" {
  let tokens = @retrieval.tokenize("", @retrieval.TokenPolicy::default())
  assert_true(tokens.length() == 0, msg="empty text yields no tokens")
}

///|
test "tokenize folds ASCII uppercase only" {
  let tokens = @retrieval.tokenize("CAFÉ", @retrieval.TokenPolicy::default())
  assert_true(
    join_strings(token_texts(tokens), "|") == "cafÉ",
    msg=join_strings(token_texts(tokens), "|"),
  )
}

///|
test "tokenize splits camelCase identifiers" {
  let tokens = @retrieval.tokenize(
    "fooBarBaz",
    @retrieval.TokenPolicy::default(),
  )
  assert_true(
    join_strings(token_texts(tokens), "|") == "foo|bar|baz",
    msg=join_strings(token_texts(tokens), "|"),
  )
}

///|
test "tokenize splits an acronym followed by a word" {
  let tokens = @retrieval.tokenize(
    "HTTPServer",
    @retrieval.TokenPolicy::default(),
  )
  assert_true(
    join_strings(token_texts(tokens), "|") == "http|server",
    msg=join_strings(token_texts(tokens), "|"),
  )
}

///|
test "tokenize splits a mixed acronym identifier" {
  let tokens = @retrieval.tokenize(
    "parseHTTPResponse",
    @retrieval.TokenPolicy::default(),
  )
  assert_true(
    join_strings(token_texts(tokens), "|") == "parse|http|response",
    msg=join_strings(token_texts(tokens), "|"),
  )
}

///|
test "tokenize splits snake_case identifiers" {
  let tokens = @retrieval.tokenize(
    "foo_bar_baz",
    @retrieval.TokenPolicy::default(),
  )
  assert_true(
    join_strings(token_texts(tokens), "|") == "foo|bar|baz",
    msg=join_strings(token_texts(tokens), "|"),
  )
}

///|
test "tokenize folds ASCII uppercase to lowercase" {
  let tokens = @retrieval.tokenize("FooBar", @retrieval.TokenPolicy::default())
  assert_true(
    join_strings(token_texts(tokens), "|") == "foo|bar",
    msg=join_strings(token_texts(tokens), "|"),
  )
}

///|
test "tokenize keeps camelCase together when splitting is off" {
  let policy = fixture_token_policy(1, false, true, [])
  let tokens = @retrieval.tokenize("fooBar", policy)
  assert_true(
    join_strings(token_texts(tokens), "|") == "foobar",
    msg=join_strings(token_texts(tokens), "|"),
  )
}

///|
test "tokenize keeps underscores when splitting is off" {
  let policy = fixture_token_policy(1, false, true, [])
  let tokens = @retrieval.tokenize("foo_bar", policy)
  assert_true(
    join_strings(token_texts(tokens), "|") == "foo_bar",
    msg=join_strings(token_texts(tokens), "|"),
  )
}

///|
test "tokenize applies the minimum length threshold" {
  let policy = fixture_token_policy(3, true, true, [])
  let tokens = @retrieval.tokenize("ab abc a", policy)
  assert_true(
    join_strings(token_texts(tokens), "|") == "abc",
    msg=join_strings(token_texts(tokens), "|"),
  )
}

///|
test "tokenize measures the minimum length in unicode characters" {
  // ADR-020: with the default `cjk_bigrams = true`, CJK runs also emit
  // adjacent bigrams, so single characters below min_length are dropped while
  // the two-character bigrams remain.
  let policy = fixture_token_policy(2, true, true, [])
  let tokens = @retrieval.tokenize("你 你好 你好世界", policy)
  assert_true(
    join_strings(token_texts(tokens), "|") == "你好|你好|好世|世界",
    msg=join_strings(token_texts(tokens), "|"),
  )
  let legacy = policy.with_cjk_bigrams(false)
  let legacy_tokens = @retrieval.tokenize("你 你好 你好世界", legacy)
  assert_true(
    join_strings(token_texts(legacy_tokens), "|") == "你好|你好世界",
    msg=join_strings(token_texts(legacy_tokens), "|"),
  )
}

///|
test "tokenize applies explicit stop words" {
  let policy = fixture_token_policy(1, true, true, ["the"])
  let tokens = @retrieval.tokenize("The the cat", policy)
  assert_true(
    join_strings(token_texts(tokens), "|") == "cat",
    msg=join_strings(token_texts(tokens), "|"),
  )
}

///|
test "tokenize has no implicit stop words" {
  let tokens = @retrieval.tokenize(
    "the and of",
    @retrieval.TokenPolicy::default(),
  )
  assert_true(
    join_strings(token_texts(tokens), "|") == "the|and|of",
    msg=join_strings(token_texts(tokens), "|"),
  )
}

///|
test "tokenize preserves unicode letters" {
  // ADR-020: each CJK run emits its single characters then adjacent bigrams.
  let tokens = @retrieval.tokenize(
    "你好 世界",
    @retrieval.TokenPolicy::default(),
  )
  assert_true(
    join_strings(token_texts(tokens), "|") == "你|好|你好|世|界|世界",
    msg=join_strings(token_texts(tokens), "|"),
  )
  let legacy = @retrieval.TokenPolicy::default().with_cjk_bigrams(false)
  let legacy_tokens = @retrieval.tokenize("你好 世界", legacy)
  assert_true(
    join_strings(token_texts(legacy_tokens), "|") == "你好|世界",
    msg=join_strings(token_texts(legacy_tokens), "|"),
  )
}

///|
test "tokenize preserves accented latin letters" {
  let tokens = @retrieval.tokenize("café", @retrieval.TokenPolicy::default())
  assert_true(
    join_strings(token_texts(tokens), "|") == "café",
    msg=join_strings(token_texts(tokens), "|"),
  )
}

///|
test "tokenize splits on full-width CJK punctuation" {
  // ADR-020: CJK runs expand to single characters plus adjacent bigrams;
  // non-CJK tokens are unchanged.
  let tokens = @retrieval.tokenize(
    "中文，English",
    @retrieval.TokenPolicy::default(),
  )
  assert_true(
    join_strings(token_texts(tokens), "|") == "中|文|中文|english",
    msg=join_strings(token_texts(tokens), "|"),
  )
  let legacy = @retrieval.TokenPolicy::default().with_cjk_bigrams(false)
  let legacy_tokens = @retrieval.tokenize("中文，English", legacy)
  assert_true(
    join_strings(token_texts(legacy_tokens), "|") == "中文|english",
    msg=join_strings(token_texts(legacy_tokens), "|"),
  )
}

///|
test "tokenize splits on the ideographic full stop" {
  // ADR-020: each side of the separator is a separate CJK run.
  let tokens = @retrieval.tokenize(
    "第一。第二",
    @retrieval.TokenPolicy::default(),
  )
  assert_true(
    join_strings(token_texts(tokens), "|") == "第|一|第一|第|二|第二",
    msg=join_strings(token_texts(tokens), "|"),
  )
  let legacy = @retrieval.TokenPolicy::default().with_cjk_bigrams(false)
  let legacy_tokens = @retrieval.tokenize("第一。第二", legacy)
  assert_true(
    join_strings(token_texts(legacy_tokens), "|") == "第一|第二",
    msg=join_strings(token_texts(legacy_tokens), "|"),
  )
}

///|
test "tokenize treats emoji as separators" {
  let tokens = @retrieval.tokenize(
    "hello😀world",
    @retrieval.TokenPolicy::default(),
  )
  assert_true(
    join_strings(token_texts(tokens), "|") == "hello|world",
    msg=join_strings(token_texts(tokens), "|"),
  )
}

///|
test "tokenize treats ASCII punctuation as separators" {
  let tokens = @retrieval.tokenize("a.b-c", @retrieval.TokenPolicy::default())
  assert_true(
    join_strings(token_texts(tokens), "|") == "a|b|c",
    msg=join_strings(token_texts(tokens), "|"),
  )
}

///|
test "tokenize keeps digits inside identifiers" {
  let tokens = @retrieval.tokenize("abc123", @retrieval.TokenPolicy::default())
  assert_true(
    join_strings(token_texts(tokens), "|") == "abc123",
    msg=join_strings(token_texts(tokens), "|"),
  )
}

///|
test "tokenize preserves occurrence order and frequency" {
  let tokens = @retrieval.tokenize("a b a", @retrieval.TokenPolicy::default())
  assert_true(
    join_strings(token_texts(tokens), "|") == "a|b|a",
    msg=join_strings(token_texts(tokens), "|"),
  )
  assert_true(tokens.length() == 3, msg="three occurrences")
}

///|
test "tokenize is deterministic for the same input" {
  let text = "FooBar foo_bar 你好，World"
  let first = @retrieval.tokenize(text, @retrieval.TokenPolicy::default())
  let second = @retrieval.tokenize(text, @retrieval.TokenPolicy::default())
  assert_true(first == second, msg="same input yields equal token arrays")
}

///|
test "tokenize preserves case when lowercasing is off" {
  let policy = fixture_token_policy(1, true, false, [])
  let tokens = @retrieval.tokenize("FooBar", policy)
  assert_true(
    join_strings(token_texts(tokens), "|") == "Foo|Bar",
    msg=join_strings(token_texts(tokens), "|"),
  )
}

///|
test "tokenize handles identifiers mixing words and digits" {
  let tokens = @retrieval.tokenize(
    "foo_2bar",
    @retrieval.TokenPolicy::default(),
  )
  assert_true(
    join_strings(token_texts(tokens), "|") == "foo|2bar",
    msg=join_strings(token_texts(tokens), "|"),
  )
}

///|
test "tokenize returns nothing for separator-only text" {
  let tokens = @retrieval.tokenize(
    " .,;\t\n",
    @retrieval.TokenPolicy::default(),
  )
  assert_true(tokens.length() == 0, msg="separators only")
}

///|
test "token policy default values are documented" {
  let policy = @retrieval.TokenPolicy::default()
  assert_true(
    policy.min_length() == @retrieval.DEFAULT_TOKEN_MIN_LENGTH,
    msg="min length",
  )
  assert_true(
    policy.split_identifiers() == @retrieval.DEFAULT_SPLIT_IDENTIFIERS,
    msg="split",
  )
  assert_true(
    policy.lowercase() == @retrieval.DEFAULT_LOWERCASE,
    msg="lowercase",
  )
  assert_true(
    policy.cjk_bigrams() == @retrieval.DEFAULT_CJK_BIGRAMS,
    msg="cjk bigrams (ADR-020)",
  )
  assert_true(policy.cjk_bigrams(), msg="cjk bigrams enabled by default")
  assert_true(policy.stop_words().length() == 0, msg="no stop words")
}

///|
test "token policy rejects a zero minimum length" {
  match @retrieval.TokenPolicy::make(0, true, true, []) {
    Ok(_) => assert_true(false, msg="zero minimum length must be rejected")
    Err(e) => assert_true(e.message().contains("min_length"), msg=e.message())
  }
}

///|
test "token policy exposes and copies its fields" {
  let stop = ["the"]
  let policy = fixture_token_policy(2, false, true, stop)
  stop.push("cat")
  assert_true(policy.min_length() == 2, msg="min length")
  assert_true(!policy.split_identifiers(), msg="split flag")
  assert_true(policy.lowercase(), msg="lowercase flag")
  assert_true(policy.stop_words().length() == 1, msg="stop list copied")
  assert_true(policy.stop_words()[0] == "the", msg="stop value kept")
}

///|
test "tokenize keeps unicode digits" {
  let tokens = @retrieval.tokenize("١٢٣", @retrieval.TokenPolicy::default())
  assert_true(
    join_strings(token_texts(tokens), "|") == "١٢٣",
    msg=join_strings(token_texts(tokens), "|"),
  )
}

///|
test "tokenize emits CJK single characters then adjacent bigrams (ADR-020)" {
  let policy = @retrieval.TokenPolicy::default()
  let tokens = @retrieval.tokenize("中文分词", policy)
  assert_true(
    join_strings(token_texts(tokens), "|") ==
    "中|文|分|词|中文|文分|分词",
    msg=join_strings(token_texts(tokens), "|"),
  )
  let single = @retrieval.tokenize("字", policy)
  assert_true(
    join_strings(token_texts(single), "|") == "字",
    msg="single character CJK run emits only the single character",
  )
}

///|
test "tokenize covers Hiragana, Katakana, Han and Hangul ranges (ADR-020)" {
  let policy = @retrieval.TokenPolicy::default()
  let hiragana = @retrieval.tokenize("ひら", policy)
  assert_true(
    join_strings(token_texts(hiragana), "|") == "ひ|ら|ひら",
    msg=join_strings(token_texts(hiragana), "|"),
  )
  let katakana = @retrieval.tokenize("カタ", policy)
  assert_true(
    join_strings(token_texts(katakana), "|") == "カ|タ|カタ",
    msg=join_strings(token_texts(katakana), "|"),
  )
  let han = @retrieval.tokenize("漢字", policy)
  assert_true(
    join_strings(token_texts(han), "|") == "漢|字|漢字",
    msg=join_strings(token_texts(han), "|"),
  )
  let hangul = @retrieval.tokenize("검색", policy)
  assert_true(
    join_strings(token_texts(hangul), "|") == "검|색|검색",
    msg=join_strings(token_texts(hangul), "|"),
  )
}

///|
test "tokenize handles mixed CJK and ASCII text (ADR-020)" {
  let policy = @retrieval.TokenPolicy::default()
  let tokens = @retrieval.tokenize("HTTPServer中文", policy)
  assert_true(
    join_strings(token_texts(tokens), "|") == "http|server|中|文|中文",
    msg=join_strings(token_texts(tokens), "|"),
  )
  let mixed = @retrieval.tokenize("中文English混合", policy)
  assert_true(
    join_strings(token_texts(mixed), "|") ==
    "中|文|中文|english|混|合|混合",
    msg=join_strings(token_texts(mixed), "|"),
  )
  let digits = @retrieval.tokenize("第1章", policy)
  assert_true(
    join_strings(token_texts(digits), "|") == "第|1|章",
    msg="non-CJK segments separate CJK runs",
  )
}

///|
test "tokenize applies stop words and min length to CJK candidates (ADR-020)" {
  let policy = fixture_token_policy(1, true, true, ["的"])
  let tokens = @retrieval.tokenize("我的书", policy)
  assert_true(
    join_strings(token_texts(tokens), "|") == "我|书|我的|的书",
    msg=join_strings(token_texts(tokens), "|"),
  )
  let bigram_stop = fixture_token_policy(1, true, true, ["我的"])
  let stopped = @retrieval.tokenize("我的书", bigram_stop)
  assert_true(
    join_strings(token_texts(stopped), "|") == "我|的|书|的书",
    msg=join_strings(token_texts(stopped), "|"),
  )
  let min_two = fixture_token_policy(2, true, true, [])
  let filtered = @retrieval.tokenize("字 中文", min_two)
  assert_true(
    join_strings(token_texts(filtered), "|") == "中文",
    msg=join_strings(token_texts(filtered), "|"),
  )
}

///|
test "token policy cjk_bigrams builder copies fields" {
  let stop = ["the"]
  let policy = fixture_token_policy(2, false, false, stop).with_cjk_bigrams(
    false,
  )
  stop.push("cat")
  assert_true(!policy.cjk_bigrams(), msg="bigrams disabled")
  assert_true(policy.min_length() == 2, msg="min length kept")
  assert_true(!policy.split_identifiers(), msg="split flag kept")
  assert_true(!policy.lowercase(), msg="lowercase flag kept")
  assert_true(policy.stop_words().length() == 1, msg="stop list copied")
  assert_true(policy.stop_words()[0] == "the", msg="stop value kept")
  let tokens = @retrieval.tokenize("OnTheRun", policy)
  assert_true(
    join_strings(token_texts(tokens), "|") == "OnTheRun",
    msg=join_strings(token_texts(tokens), "|"),
  )
}

///|
test "tokenize with CJK is deterministic (ADR-020)" {
  let text = "中文 ABC 検索 검색 カタカナ"
  let policy = @retrieval.TokenPolicy::default()
  let first = @retrieval.tokenize(text, policy)
  let second = @retrieval.tokenize(text, policy)
  assert_true(first == second, msg="same CJK input yields equal tokens")
  assert_true(first.length() > 0, msg="non-empty token stream")
  let legacy = policy.with_cjk_bigrams(false)
  assert_true(
    @retrieval.tokenize(text, legacy) == @retrieval.tokenize(text, legacy),
    msg="legacy mode is deterministic too",
  )
}

///|
test "cjk bigrams give CJK query recall in bm25 search (ADR-020)" {
  let index = @retrieval.build_index(
    [
      fixture_chunk("a.mbt", "后端认证服务"),
      fixture_chunk("b.mbt", "用户登录页面"),
    ],
    @retrieval.Bm25Params::default(),
  )
  assert_true(index.document_frequency("认证") == 1, msg="bigram indexed")
  let tokens = @retrieval.tokenize("认证", index.token_policy())
  let results = @retrieval.search(index, tokens, 10)
  assert_true(results.length() == 1, msg="one CJK match")
  assert_true(results[0].chunk().id() == "a.mbt#L1-L1", msg="matched chunk")
  assert_true(results[0].score() > 0.0, msg="positive score")
}
