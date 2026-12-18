// Blackbox L0 tests for the private persisted BM25 store (ADR-020).

///|
fn store_test_get(files : Array[(String, String)], name : String) -> String {
  for entry in files {
    let (key, content) = entry
    if key == name {
      return content
    }
  }
  ""
}

///|
fn store_test_replace(
  files : Array[(String, String)],
  name : String,
  content : String,
) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  for entry in files {
    let (key, _) = entry
    if key == name {
      out.push((key, content))
    } else {
      out.push(entry)
    }
  }
  out
}

///|
fn store_test_without(
  files : Array[(String, String)],
  name : String,
) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  for entry in files {
    let (key, _value) = entry
    if key != name {
      out.push(entry)
    }
  }
  out
}

///|
/// Independent FNV-1a 32-bit digest over the concatenated ASCII test files;
/// mirrors the documented format so corrupted fixtures need no access to the
/// private implementation.
fn store_test_digest(docs : String, postings : String) -> String {
  let mut state : Int64 = 2166136261
  for c in docs {
    state = (state ^ c.to_int().to_int64()) * 16777619 % 4294967296
  }
  for c in postings {
    state = (state ^ c.to_int().to_int64()) * 16777619 % 4294967296
  }
  let mut hex = state.to_string(radix=16)
  while hex.length() < 8 {
    hex = "0" + hex
  }
  "fnv1a32:" + hex
}

///|
/// Minimal valid manifest for a default-policy ASCII store fixture.
fn store_test_manifest(
  docs : String,
  postings : String,
  chunk_count : Int32,
  term_count : Int32,
) -> String {
  "{\"format_version\":1,\"schema_version\":1,\"k1\":1.2,\"b\":0.75,\"token_policy\":{\"min_length\":1,\"split_identifiers\":true,\"lowercase\":true,\"cjk_bigrams\":true,\"stop_words\":[]},\"chunk_count\":" +
  chunk_count.to_string() +
  ",\"term_count\":" +
  term_count.to_string() +
  ",\"content_digest\":\"" +
  store_test_digest(docs, postings) +
  "\",\"complete\":true}\n"
}

///|
fn store_test_files_with(
  docs : String,
  postings : String,
  chunk_count : Int32,
  term_count : Int32,
) -> Array[(String, String)] {
  [
    (
      "manifest.json",
      store_test_manifest(docs, postings, chunk_count, term_count),
    ),
    ("docs.jsonl", docs),
    ("postings.jsonl", postings),
  ]
}

///|
fn store_test_doc_line(base_files : Array[(String, String)]) -> String {
  store_test_get(base_files, "docs.jsonl").replace_all(old="\n", new="")
}

///|
test "bm25 store round-trip preserves index, policy and search (ADR-020)" {
  let chunks : Array[@retrieval.Chunk] = [
    fixture_chunk("docs/指南.md", "中文检索测试"),
    fixture_chunk("b.mbt", "beta alpha beta"),
    fixture_chunk("a.mbt", "alpha gamma"),
  ]
  let policy = @retrieval.TokenPolicy::default()
  let params = fixture_params(1.2, 0.75)
  let index = @retrieval.build_index_with_policy(chunks, params, policy)
  let files = @retrieval.serialize_bm25_index(index)
  assert_true(files.length() == 3, msg="three store files")
  assert_true(
    files[0].0 == @retrieval.BM25_STORE_MANIFEST_FILE &&
    files[1].0 == @retrieval.BM25_STORE_DOCS_FILE &&
    files[2].0 == @retrieval.BM25_STORE_POSTINGS_FILE,
    msg=files[0].0 + "|" + files[1].0 + "|" + files[2].0,
  )
  match @retrieval.parse_bm25_index(files) {
    Ok(parsed) => {
      assert_true(parsed == index, msg="round-trip index equality")
      assert_true(parsed.token_policy() == policy, msg="token policy restored")
      assert_true(
        parsed.schema_version() == @retrieval.INDEX_SCHEMA_VERSION,
        msg="schema version",
      )
      let query = "alpha 检索"
      let tokens = @retrieval.tokenize(query, parsed.token_policy())
      let expected_tokens = @retrieval.tokenize(query, policy)
      assert_true(tokens == expected_tokens, msg="same query tokens")
      let expected = @retrieval.search(index, expected_tokens, 10)
      let actual = @retrieval.search(parsed, tokens, 10)
      assert_true(expected.length() > 0, msg="query has hits")
      assert_true(actual == expected, msg="search results identical")
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "bm25 store round-trip restores custom token policy" {
  let chunks = [fixture_chunk("a.mbt", "The 中文 Alpha")]
  let policy = fixture_token_policy(2, false, false, ["The"]).with_cjk_bigrams(
    false,
  )
  let index = @retrieval.build_index_with_policy(
    chunks,
    @retrieval.Bm25Params::default(),
    policy,
  )
  let files = @retrieval.serialize_bm25_index(index)
  let manifest = store_test_get(files, "manifest.json")
  assert_true(manifest.contains("\"stop_words\":[\"The\"]"), msg=manifest)
  assert_true(manifest.contains("\"cjk_bigrams\":false"), msg=manifest)
  match @retrieval.parse_bm25_index(files) {
    Ok(parsed) => {
      assert_true(parsed == index, msg="custom policy round-trip equality")
      assert_true(parsed.token_policy() == policy, msg="custom policy restored")
      assert_true(parsed.token_policy().cjk_bigrams() == false, msg="flag off")
      assert_true(parsed.token_policy().stop_words() == ["The"], msg="stops")
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "bm25 store serialization is byte-deterministic" {
  let chunks : Array[@retrieval.Chunk] = [
    fixture_chunk("b.mbt", "alpha beta"),
    fixture_chunk("a.mbt", "beta 中文"),
  ]
  let params = fixture_params(1.2, 0.75)
  let first_index = @retrieval.build_index(chunks, params)
  let second_index = @retrieval.build_index(chunks, params)
  let first = @retrieval.serialize_bm25_index(first_index)
  let second = @retrieval.serialize_bm25_index(second_index)
  assert_true(first == second, msg="equal indexes serialize byte-identically")
  let again = @retrieval.serialize_bm25_index(first_index)
  assert_true(first == again, msg="repeated serialization is stable")
  let manifest = store_test_get(first, "manifest.json")
  assert_true(
    manifest.has_prefix(
      "{\"format_version\":1,\"schema_version\":1,\"k1\":1.2,\"b\":0.75,\"token_policy\":{\"min_length\":1,\"split_identifiers\":true,\"lowercase\":true,\"cjk_bigrams\":true,\"stop_words\":[]},\"chunk_count\":2,\"term_count\":",
    ),
    msg=manifest,
  )
  assert_true(manifest.contains("\"complete\":true}\n"), msg=manifest)
}

///|
test "bm25 store round-trips an empty index" {
  let index = @retrieval.build_index([], @retrieval.Bm25Params::default())
  let files = @retrieval.serialize_bm25_index(index)
  assert_true(store_test_get(files, "docs.jsonl").length() == 0, msg="no docs")
  assert_true(
    store_test_get(files, "postings.jsonl").length() == 0,
    msg="no postings",
  )
  let manifest = store_test_get(files, "manifest.json")
  assert_true(manifest.contains("\"chunk_count\":0"), msg=manifest)
  assert_true(manifest.contains("\"term_count\":0"), msg=manifest)
  assert_true(
    manifest.contains("\"content_digest\":\"fnv1a32:811c9dc5\""),
    msg=manifest,
  )
  match @retrieval.parse_bm25_index(files) {
    Ok(parsed) => {
      assert_true(parsed == index, msg="empty index round-trips")
      assert_true(parsed.is_empty(), msg="still empty")
      assert_true(
        @retrieval.search(parsed, fixture_tokens("alpha"), 10).length() == 0,
        msg="empty search",
      )
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "bm25 store escapes Chinese, quotes, backslashes and control characters" {
  let text = "中文 \"引号\" \\ 反斜杠\n第二行\t制表\u{0}结束"
  let chunk = match @model.RepoPath::parse("docs/说明.md") {
    Ok(path) =>
      match
        @retrieval.Chunk::make(
          path,
          1,
          2,
          "markdown",
          @model.FileKind::Documentation,
          ["指南", "检索"],
          "sha256:abc",
          text,
        ) {
        Ok(chunk) => chunk
        Err(e) => abort("fixture chunk invalid: " + e.message())
      }
    Err(e) => abort("fixture path invalid: " + e.message())
  }
  let index = @retrieval.build_index([chunk], @retrieval.Bm25Params::default())
  let files = @retrieval.serialize_bm25_index(index)
  let docs = store_test_get(files, "docs.jsonl")
  assert_true(docs.contains("\"kind\":\"doc\""), msg="kind escaped")
  assert_true(
    docs.contains("\"heading_path\":[\"指南\",\"检索\"]"),
    msg=docs,
  )
  assert_true(docs.contains("中文"), msg="non-ASCII emitted verbatim")
  assert_true(docs.contains("\\\"引号\\\""), msg="quotes escaped")
  assert_true(docs.contains("\\\\ 反斜杠"), msg="backslash escaped")
  assert_true(docs.contains("\\u000a"), msg="newline escaped")
  assert_true(docs.contains("\\u0009"), msg="tab escaped")
  assert_true(docs.contains("\\u0000"), msg="NUL escaped")
  assert_true(!docs.contains("\u{0}"), msg="no raw NUL")
  assert_true(!docs.contains("\t"), msg="no raw tab")
  match @retrieval.parse_bm25_index(files) {
    Ok(parsed) => {
      assert_true(parsed == index, msg="escaped text round-trips")
      let restored = parsed.entries()[0].chunk()
      assert_true(restored.text() == text, msg="text exact")
      assert_true(restored.kind() == @retrieval.ChunkKind::Doc, msg="kind")
      assert_true(
        restored.heading_path() == ["指南", "检索"],
        msg="headings",
      )
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "bm25 store accepts the bm25/ prefixed file names" {
  let index = @retrieval.build_index(
    [fixture_chunk("a.mbt", "alpha")],
    @retrieval.Bm25Params::default(),
  )
  let files = @retrieval.serialize_bm25_index(index)
  let prefixed : Array[(String, String)] = [
    ("bm25/manifest.json", store_test_get(files, "manifest.json")),
    ("bm25/docs.jsonl", store_test_get(files, "docs.jsonl")),
    ("bm25/postings.jsonl", store_test_get(files, "postings.jsonl")),
  ]
  match @retrieval.parse_bm25_index(prefixed) {
    Ok(parsed) => assert_true(parsed == index, msg="prefixed names parsed")
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "bm25 store rejects missing and duplicate file entries" {
  let index = @retrieval.build_index(
    [fixture_chunk("a.mbt", "alpha")],
    @retrieval.Bm25Params::default(),
  )
  let files = @retrieval.serialize_bm25_index(index)
  let no_docs = store_test_without(files, "docs.jsonl")
  match @retrieval.parse_bm25_index(no_docs) {
    Ok(_) => assert_true(false, msg="missing docs must be rejected")
    Err(e) => assert_true(e.message().contains("missing"), msg=e.message())
  }
  let no_manifest = store_test_without(files, "manifest.json")
  match @retrieval.parse_bm25_index(no_manifest) {
    Ok(_) => assert_true(false, msg="missing manifest must be rejected")
    Err(e) => assert_true(e.message().contains("missing"), msg=e.message())
  }
  let duplicated = files.copy()
  duplicated.push(("bm25/docs.jsonl", store_test_get(files, "docs.jsonl")))
  match @retrieval.parse_bm25_index(duplicated) {
    Ok(_) => assert_true(false, msg="duplicate file entry must be rejected")
    Err(e) => assert_true(e.message().contains("duplicate"), msg=e.message())
  }
}

///|
test "bm25 store rejects malformed and truncated JSON" {
  let index = @retrieval.build_index(
    [fixture_chunk("a.mbt", "alpha")],
    @retrieval.Bm25Params::default(),
  )
  let files = @retrieval.serialize_bm25_index(index)
  let manifest = store_test_get(files, "manifest.json")
  let truncated_manifest = manifest.replace_all(old="}", new="")
  match
    @retrieval.parse_bm25_index(
      store_test_replace(files, "manifest.json", truncated_manifest),
    ) {
    Ok(_) => assert_true(false, msg="truncated manifest must be rejected")
    Err(e) => assert_true(e.message().contains("manifest"), msg=e.message())
  }
  let docs = store_test_get(files, "docs.jsonl")
  let truncated_docs = docs[0:docs.length() - 4].to_owned()
  let postings = store_test_get(files, "postings.jsonl")
  let truncated_files = store_test_files_with(truncated_docs, postings, 1, 1)
  match @retrieval.parse_bm25_index(truncated_files) {
    Ok(_) => assert_true(false, msg="truncated docs JSON must be rejected")
    Err(e) => assert_true(e.message().contains("docs.jsonl"), msg=e.message())
  }
}

///|
test "bm25 store rejects manifest format, schema and digest errors" {
  let index = @retrieval.build_index(
    [fixture_chunk("a.mbt", "alpha")],
    @retrieval.Bm25Params::default(),
  )
  let files = @retrieval.serialize_bm25_index(index)
  let manifest = store_test_get(files, "manifest.json")
  let bad_format = manifest.replace_all(
    old="\"format_version\":1",
    new="\"format_version\":2",
  )
  match
    @retrieval.parse_bm25_index(
      store_test_replace(files, "manifest.json", bad_format),
    ) {
    Ok(_) => assert_true(false, msg="wrong format_version must be rejected")
    Err(e) =>
      assert_true(e.message().contains("format_version"), msg=e.message())
  }
  let bad_schema = manifest.replace_all(
    old="\"schema_version\":1",
    new="\"schema_version\":99",
  )
  match
    @retrieval.parse_bm25_index(
      store_test_replace(files, "manifest.json", bad_schema),
    ) {
    Ok(_) => assert_true(false, msg="wrong schema_version must be rejected")
    Err(e) =>
      assert_true(e.message().contains("schema_version"), msg=e.message())
  }
  let incomplete = manifest.replace_all(
    old="\"complete\":true",
    new="\"complete\":false",
  )
  match
    @retrieval.parse_bm25_index(
      store_test_replace(files, "manifest.json", incomplete),
    ) {
    Ok(_) => assert_true(false, msg="incomplete store must be rejected")
    Err(e) => assert_true(e.message().contains("complete"), msg=e.message())
  }
  let bad_policy = manifest.replace_all(
    old="\"min_length\":1",
    new="\"min_length\":0",
  )
  match
    @retrieval.parse_bm25_index(
      store_test_replace(files, "manifest.json", bad_policy),
    ) {
    Ok(_) => assert_true(false, msg="invalid token_policy must be rejected")
    Err(e) => assert_true(e.message().contains("token_policy"), msg=e.message())
  }
  let docs = store_test_get(files, "docs.jsonl")
  let tampered_docs = docs.replace_all(old="alpha", new="alphx")
  match
    @retrieval.parse_bm25_index(
      store_test_replace(files, "docs.jsonl", tampered_docs),
    ) {
    Ok(_) => assert_true(false, msg="digest mismatch must be rejected")
    Err(e) =>
      assert_true(e.message().contains("content_digest"), msg=e.message())
  }
  let bad_count = manifest.replace_all(
    old="\"chunk_count\":1",
    new="\"chunk_count\":2",
  )
  match
    @retrieval.parse_bm25_index(
      store_test_replace(files, "manifest.json", bad_count),
    ) {
    Ok(_) => assert_true(false, msg="chunk_count mismatch must be rejected")
    Err(e) => assert_true(e.message().contains("chunk_count"), msg=e.message())
  }
  let bad_terms = manifest.replace_all(
    old="\"term_count\":1",
    new="\"term_count\":2",
  )
  match
    @retrieval.parse_bm25_index(
      store_test_replace(files, "manifest.json", bad_terms),
    ) {
    Ok(_) => assert_true(false, msg="term_count mismatch must be rejected")
    Err(e) => assert_true(e.message().contains("term_count"), msg=e.message())
  }
}

///|
test "bm25 store rejects duplicate chunk ids and out-of-order docs" {
  let base = @retrieval.build_index(
    [fixture_chunk("a.mbt", "alpha")],
    @retrieval.Bm25Params::default(),
  )
  let base_files = @retrieval.serialize_bm25_index(base)
  let line = store_test_doc_line(base_files)
  let postings = store_test_get(base_files, "postings.jsonl")
  let duplicate_docs = line + "\n" + line + "\n"
  let files = store_test_files_with(duplicate_docs, postings, 2, 1)
  match @retrieval.parse_bm25_index(files) {
    Ok(_) => assert_true(false, msg="duplicate chunk id must be rejected")
    Err(e) =>
      assert_true(e.message().contains("strictly increasing"), msg=e.message())
  }
}

///|
test "bm25 store rejects out-of-range and unordered postings" {
  let base = @retrieval.build_index(
    [fixture_chunk("a.mbt", "alpha")],
    @retrieval.Bm25Params::default(),
  )
  let base_files = @retrieval.serialize_bm25_index(base)
  let docs = store_test_get(base_files, "docs.jsonl")
  let out_of_range = "{\"term\":\"alpha\",\"df\":1,\"postings\":[[1,1]]}\n"
  let range_files = store_test_files_with(docs, out_of_range, 1, 1)
  match @retrieval.parse_bm25_index(range_files) {
    Ok(_) => assert_true(false, msg="out-of-range doc_index must be rejected")
    Err(e) => assert_true(e.message().contains("out of range"), msg=e.message())
  }
  let unordered = "{\"term\":\"alpha\",\"df\":2,\"postings\":[[0,1],[0,1]]}\n"
  let unordered_files = store_test_files_with(docs, unordered, 1, 1)
  match @retrieval.parse_bm25_index(unordered_files) {
    Ok(_) => assert_true(false, msg="duplicate doc_index must be rejected")
    Err(e) =>
      assert_true(e.message().contains("strictly ascending"), msg=e.message())
  }
  let negative_tf = "{\"term\":\"alpha\",\"df\":1,\"postings\":[[0,0]]}\n"
  let tf_files = store_test_files_with(docs, negative_tf, 1, 1)
  match @retrieval.parse_bm25_index(tf_files) {
    Ok(_) => assert_true(false, msg="zero tf must be rejected")
    Err(e) => assert_true(e.message().contains("tf"), msg=e.message())
  }
}

///|
test "bm25 store rejects duplicate terms and token count mismatches" {
  let base = @retrieval.build_index(
    [fixture_chunk("a.mbt", "alpha")],
    @retrieval.Bm25Params::default(),
  )
  let base_files = @retrieval.serialize_bm25_index(base)
  let docs = store_test_get(base_files, "docs.jsonl")
  let alpha_line = "{\"term\":\"alpha\",\"df\":1,\"postings\":[[0,1]]}\n"
  let duplicate_terms = alpha_line + alpha_line
  let term_files = store_test_files_with(docs, duplicate_terms, 1, 2)
  match @retrieval.parse_bm25_index(term_files) {
    Ok(_) => assert_true(false, msg="duplicate term must be rejected")
    Err(e) =>
      assert_true(e.message().contains("strictly increasing"), msg=e.message())
  }
  let line = store_test_doc_line(base_files)
  let bad_docs = (line + "\n").replace_all(
    old="\"token_count\":1",
    new="\"token_count\":2",
  )
  let postings = store_test_get(base_files, "postings.jsonl")
  let mismatch_files = store_test_files_with(bad_docs, postings, 1, 1)
  match @retrieval.parse_bm25_index(mismatch_files) {
    Ok(_) => assert_true(false, msg="token_count mismatch must be rejected")
    Err(e) => assert_true(e.message().contains("token_count"), msg=e.message())
  }
}

///|
test "invalid bm25 store error renders a stable message" {
  let index = @retrieval.build_index(
    [fixture_chunk("a.mbt", "alpha")],
    @retrieval.Bm25Params::default(),
  )
  let files = store_test_without(
    @retrieval.serialize_bm25_index(index),
    "manifest.json",
  )
  match @retrieval.parse_bm25_index(files) {
    Ok(_) => assert_true(false, msg="missing manifest must fail")
    Err(e) =>
      assert_true(
        e.message().has_prefix("bm25 store invalid: "),
        msg=e.message(),
      )
  }
}
