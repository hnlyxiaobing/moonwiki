///|
fn bq_test_chunk(
  path_text : String,
  start : Int32,
  end : Int32,
  text : String,
) -> @retrieval.Chunk {
  let path = match @model.RepoPath::parse(path_text) {
    Ok(p) => p
    Err(e) => abort("repo path fixture: " + e.message())
  }
  match
    @retrieval.Chunk::make(
      path,
      start,
      end,
      "moonbit",
      @model.FileKind::Source,
      [],
      "hash-fixture",
      text,
    ) {
    Ok(c) => c
    Err(e) => abort("chunk fixture: " + e.message())
  }
}

///|
test "parse_bm25_qrels validates schema, ids, types and spans" {
  let valid = "{\"schema_version\":1,\"content_digest\":\"fnv1a32:test\",\"queries\":[" +
    "{\"id\":\"q1\",\"query_type\":\"symbol\",\"query\":\"BudgetLedger\",\"relevant\":[{\"path\":\"src/a.mbt\",\"start_line\":3,\"end_line\":9}]}," +
    "{\"id\":\"q2\",\"query_type\":\"concept\",\"query\":\"budget\",\"relevant\":[{\"path\":\"src/b.mbt\"}]}" +
    "]}"
  match parse_bm25_qrels(valid) {
    Ok((digest, queries)) => {
      assert_eq(digest, "fnv1a32:test")
      assert_eq(queries.length(), 2)
      assert_eq(queries[0].targets[0].start_line(), Some(3))
      assert_eq(queries[0].targets[0].end_line(), Some(9))
      assert_eq(queries[1].targets[0].start_line(), None)
    }
    Err(e) => abort("valid qrels rejected: " + e)
  }
  let bad_cases = [
    "not json", "{\"schema_version\":2,\"content_digest\":\"d\",\"queries\":[]}",
    "{\"schema_version\":1,\"content_digest\":\"d\",\"queries\":[]}", "{\"schema_version\":1,\"content_digest\":\"d\",\"queries\":[{\"id\":\"q1\",\"query_type\":\"bogus\",\"query\":\"x\",\"relevant\":[{\"path\":\"a\"}]}]}",
    "{\"schema_version\":1,\"content_digest\":\"d\",\"queries\":[{\"id\":\"q1\",\"query_type\":\"symbol\",\"query\":\"x\",\"relevant\":[{\"path\":\"a\",\"start_line\":0}]}]}",
    "{\"schema_version\":1,\"content_digest\":\"d\",\"queries\":[{\"id\":\"q1\",\"query_type\":\"symbol\",\"query\":\"x\",\"relevant\":[]}]}",
  ]
  for bad in bad_cases {
    match parse_bm25_qrels(bad) {
      Err(_) => ()
      Ok(_) => abort("invalid qrels must be rejected: " + bad)
    }
  }
  let dup_id = "{\"schema_version\":1,\"content_digest\":\"d\",\"queries\":[" +
    "{\"id\":\"q1\",\"query_type\":\"symbol\",\"query\":\"x\",\"relevant\":[{\"path\":\"a\"}]}," +
    "{\"id\":\"q1\",\"query_type\":\"symbol\",\"query\":\"y\",\"relevant\":[{\"path\":\"b\"}]}" +
    "]}"
  match parse_bm25_qrels(dup_id) {
    Err(_) => ()
    Ok(_) => abort("duplicate qrels id must be rejected")
  }
}

///|
test "bm25-qrels runner computes file metrics and span hits deterministically" {
  let chunks = [
    bq_test_chunk(
      "src/auth/budget.mbt", 1, 20, "BudgetLedger reserve settle release_unknown token budget ledger reserve settle",
    ),
    bq_test_chunk(
      "src/wiki/render.mbt", 1, 15, "markdown citation render source link renderer deterministic citation audit",
    ),
    bq_test_chunk(
      "src/net/http.mbt", 1, 15, "http client timeout retry backoff connection pool proxy",
    ),
  ]
  let index = @retrieval.build_index(chunks, @retrieval.Bm25Params::default())
  let files = @retrieval.serialize_bm25_index(index)
  let qrels = "{\"schema_version\":1,\"content_digest\":\"expected-digest\",\"queries\":[" +
    "{\"id\":\"q-budget\",\"query_type\":\"symbol\",\"query\":\"BudgetLedger reserve settle\",\"relevant\":[{\"path\":\"src/auth/budget.mbt\",\"start_line\":1,\"end_line\":20}]}," +
    "{\"id\":\"q-cite\",\"query_type\":\"concept\",\"query\":\"markdown citation render\",\"relevant\":[{\"path\":\"src/wiki/render.mbt\",\"start_line\":1,\"end_line\":15}]}" +
    "]}"
  match run_bm25_qrels_files_with_profile(files, qrels, "baseline") {
    Ok(report) => {
      assert_eq(report.query_count, 2)
      assert_eq(report.index_chunk_count, 3)
      assert_eq(report.profile, "baseline")
      assert_true(report.index_content_digest != report.expected_content_digest)
      assert_true(report.overall.recall_at_1 > 0.99)
      assert_true(report.overall.mrr_at_10 > 0.99)
      assert_true(report.overall.span_hit_at_10 > 0.99)
      assert_eq(report.by_type.length(), 2)
      let j1 = report.to_json()
      let j2 = report.to_json()
      assert_eq(j1, j2)
      assert_true(j1.contains("\"kind\":\"bm25-qrels-baseline\""))
      assert_true(j1.contains("\"recall_at_1_bps\":10000"))
      let parsed = @json.parse(j1) catch {
        _ => abort("report JSON must parse")
      }
      match parsed {
        Object(m) =>
          match m.get("query_count") {
            Some(Number(n, ..)) => assert_eq(n, 2.0)
            _ => abort("query_count must be 2")
          }
        _ => abort("report root must be object")
      }
      let md = report.to_markdown()
      assert_eq(md, report.to_markdown())
      assert_true(md.contains("BM25 qrels"))
      assert_true(!md.contains("1970-"))
    }
    Err(e) => abort("run_bm25_qrels_files failed: " + e)
  }
}

///|
test "bm25-qrels path-code profile is additive, selectable and deterministic" {
  let chunks = [
    bq_test_chunk("src/auth/budget.mbt", 1, 20, "ledger tokens only"),
    bq_test_chunk("src/wiki/render.mbt", 1, 15, "markdown render only"),
  ]
  let index = @retrieval.build_index(chunks, @retrieval.Bm25Params::default())
  let files = @retrieval.serialize_bm25_index(index)
  let qrels = "{\"schema_version\":1,\"content_digest\":\"expected-digest\",\"queries\":[" +
    "{\"id\":\"q-auth-path\",\"query_type\":\"path\",\"query\":\"src/auth\",\"relevant\":[{\"path\":\"src/auth/budget.mbt\"}]}" +
    "]}"
  match run_bm25_qrels_files_with_profile(files, qrels, "baseline") {
    Ok(report) => {
      assert_eq(report.profile, "baseline")
      assert_eq(report.overall.recall_at_1, 0.0)
    }
    Err(e) => abort("baseline profile failed: " + e)
  }
  match run_bm25_qrels_files_with_profile(files, qrels, "path-code") {
    Ok(report) => {
      assert_eq(report.profile, "path-code")
      assert_true(report.overall.recall_at_1 > 0.99, msg="path field matched")
      let json = report.to_json()
      assert_true(json.contains("\"search_profile\":\"path-code\""))
      assert_eq(json, report.to_json())
      let md = report.to_markdown()
      assert_true(md.contains("path-code"))
      assert_eq(md, report.to_markdown())
    }
    Err(e) => abort("path-code profile failed: " + e)
  }
  match run_bm25_qrels_files_with_profile(files, qrels, "field-code") {
    Ok(report) => {
      assert_eq(report.profile, "field-code")
      assert_true(report.overall.recall_at_1 > 0.99, msg="field-code path hit")
      let json = report.to_json()
      assert_true(json.contains("\"search_profile\":\"field-code\""))
      assert_eq(json, report.to_json())
      let md = report.to_markdown()
      assert_true(md.contains("field-code"))
      assert_eq(md, report.to_markdown())
    }
    Err(e) => abort("field-code profile failed: " + e)
  }
  match run_bm25_qrels_files_with_profile(files, qrels, "unknown") {
    Err(message) => assert_true(message.contains("unknown bm25 search profile"))
    Ok(_) => abort("unknown profile must be rejected")
  }
}

///|
test "bm25-qrels paraphrase subset selects only zero-lexical-overlap NL queries" {
  let chunks = [
    bq_test_chunk("src/auth/budget.mbt", 1, 20, "ledger tokens only"),
    bq_test_chunk("src/wiki/render.mbt", 1, 15, "markdown render only"),
  ]
  let index = @retrieval.build_index(chunks, @retrieval.Bm25Params::default())
  let files = @retrieval.serialize_bm25_index(index)
  let qrels = "{\"schema_version\":1,\"content_digest\":\"expected-digest\",\"queries\":[" +
    "{\"id\":\"q-pure\",\"query_type\":\"natural-language-zh\",\"query\":\"完全无关的词语\",\"relevant\":[{\"path\":\"src/auth/budget.mbt\"}]}," +
    "{\"id\":\"q-overlap\",\"query_type\":\"natural-language-en\",\"query\":\"budget ledger\",\"relevant\":[{\"path\":\"src/auth/budget.mbt\"}]}," +
    "{\"id\":\"q-symbol-pure\",\"query_type\":\"symbol\",\"query\":\"zzz\",\"relevant\":[{\"path\":\"src/wiki/render.mbt\"}]}" +
    "]}"
  for profile in ["baseline", "path-code", "field-code"] {
    match run_bm25_qrels_files_with_profile(files, qrels, profile) {
      Ok(report) => {
        assert_eq(report.paraphrase_query_count, 1)
        assert_eq(report.paraphrase_query_ids[0], "q-pure")
        assert_eq(report.paraphrase_overall.recall_at_10, 0.0)
        let json = report.to_json()
        assert_true(
          json.contains(
            "\"paraphrase_subset\":{\"query_count\":1,\"query_ids\":[\"q-pure\"]",
          ),
          msg=json,
        )
        let md = report.to_markdown()
        assert_true(md.contains("纯释义子集"))
        assert_true(md.contains("q-pure"))
      }
      Err(e) => abort("paraphrase report failed: " + e)
    }
  }
}

///|
test "parse_args: --strict-qrels is only accepted with bm25-qrels" {
  match parse_args(["eval", "--mode", "bm25-qrels", "--strict-qrels"]) {
    Ok(args) => assert_true(args.strict_qrels, msg="flag parsed")
    Err(e) => abort("bm25-qrels parse failed: " + e)
  }
  match parse_args(["eval", "--mode", "rubric", "--strict-qrels"]) {
    Ok(_) => abort("expected --strict-qrels to be rejected outside bm25-qrels")
    Err(e) =>
      assert_true(
        e.contains("--strict-qrels"),
        msg="error names the flag: " + e,
      )
  }
}
