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
  let policy = fixture_token_policy(2, true, true, [])
  let tokens = @retrieval.tokenize("你 你好 你好世界", policy)
  assert_true(
    join_strings(token_texts(tokens), "|") == "你好|你好世界",
    msg=join_strings(token_texts(tokens), "|"),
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
  let tokens = @retrieval.tokenize(
    "你好 世界",
    @retrieval.TokenPolicy::default(),
  )
  assert_true(
    join_strings(token_texts(tokens), "|") == "你好|世界",
    msg=join_strings(token_texts(tokens), "|"),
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
  let tokens = @retrieval.tokenize(
    "中文，English",
    @retrieval.TokenPolicy::default(),
  )
  assert_true(
    join_strings(token_texts(tokens), "|") == "中文|english",
    msg=join_strings(token_texts(tokens), "|"),
  )
}

///|
test "tokenize splits on the ideographic full stop" {
  let tokens = @retrieval.tokenize(
    "第一。第二",
    @retrieval.TokenPolicy::default(),
  )
  assert_true(
    join_strings(token_texts(tokens), "|") == "第一|第二",
    msg=join_strings(token_texts(tokens), "|"),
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
