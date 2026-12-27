///|
fn retrieval_contract_fields(
  label : String,
  text : String,
  required : Array[String],
) -> Unit {
  if text.contains("\r") {
    abort(label + " must use LF only")
  }
  let parsed = @json.parse(text) catch {
    _ => abort(label + " must parse as JSON: " + text)
  }
  let fields = match parsed {
    @json.Json::Object(map) => map
    _ => abort(label + " must be a JSON object")
  }
  for key in required {
    if fields.get(key) is None {
      abort(label + " missing required field " + key + ": " + text)
    }
  }
}

///|
test "artifact contract: bm25 private deterministic store fields and digest are stable" {
  let chunks : Array[@retrieval.Chunk] = [
    fixture_chunk("b.mbt", "alpha beta"),
    fixture_chunk("a.mbt", "beta 中文"),
  ]
  let index = @retrieval.build_index(chunks, fixture_params(1.2, 0.75))
  let files = @retrieval.serialize_bm25_index(index)
  let again = @retrieval.serialize_bm25_index(index)
  assert_eq(files, again)
  let manifest = store_test_get(files, "manifest.json")
  retrieval_contract_fields("bm25/manifest.json", manifest, [
    "format_version", "schema_version", "k1", "b", "token_policy", "chunk_count",
    "term_count", "content_digest", "complete",
  ])
  assert_true(manifest.contains("\"format_version\":1"), msg=manifest)
  assert_true(manifest.contains("\"content_digest\":\"fnv1a32:"), msg=manifest)
  let docs = store_test_get(files, "docs.jsonl")
  let doc_lines : Array[StringView] = docs.split("\n").collect()
  assert_true(doc_lines.length() > 0, msg="docs lines")
  for line in doc_lines {
    let text = line.to_owned()
    if text.length() == 0 {
      continue
    }
    retrieval_contract_fields("bm25/docs.jsonl", text, [
      "schema_version", "id", "path", "start_line", "end_line", "language", "kind",
      "heading_path", "content_hash", "text", "token_count",
    ])
  }
  let postings = store_test_get(files, "postings.jsonl")
  let posting_lines : Array[StringView] = postings.split("\n").collect()
  assert_true(posting_lines.length() > 0, msg="posting lines")
  for line in posting_lines {
    let text = line.to_owned()
    if text.length() == 0 {
      continue
    }
    retrieval_contract_fields("bm25/postings.jsonl", text, [
      "term", "df", "postings",
    ])
  }
  match @retrieval.parse_bm25_index(files) {
    Ok(parsed) => assert_true(parsed == index, msg="round-trip remains exact")
    Err(e) => abort("parse failed: " + e.message())
  }
}
