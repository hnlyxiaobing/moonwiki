// Blackbox L0 tests for the index manifest contract.

///|
fn bm25_manifest() -> @reporting.IndexManifest {
  match
    @reporting.IndexManifest::make(
      1,
      "https://example.com/acme/repo",
      Some("abc123"),
      "2026-01-01T00:00:00Z",
      3,
      10,
      ["rust", "moonbit", "rust"],
      @reporting.IndexMode::Bm25,
      None,
      true,
    ) {
    Ok(value) => value
    Err(e) => abort("fixture: index manifest rejected: " + e.message())
  }
}

///|
test "index manifest exposes the contract fields" {
  let manifest = bm25_manifest()
  assert_eq(manifest.schema_version(), 1)
  assert_eq(manifest.repo_url(), "https://example.com/acme/repo")
  match manifest.commit() {
    Some(value) => assert_eq(value, "abc123")
    None => abort("fixture: git index has a commit")
  }
  assert_eq(manifest.generated_at(), "2026-01-01T00:00:00Z")
  assert_eq(manifest.file_count(), 3)
  assert_eq(manifest.chunk_count(), 10)
  assert_eq(manifest.languages().length(), 2)
  assert_eq(manifest.languages()[0], "moonbit")
  assert_eq(manifest.languages()[1], "rust")
  assert_true(manifest.index_mode() == @reporting.IndexMode::Bm25, msg="mode")
  match manifest.embedding_model() {
    Some(_) => abort("fixture: bm25 has no embedding model")
    None => ()
  }
  assert_true(manifest.complete(), msg="complete")
}

///|
test "index manifest JSON is complete and deterministic" {
  let first = bm25_manifest().to_json()
  let second = bm25_manifest().to_json()
  assert_eq(first, second)
  let keys : Array[String] = [
    "\"schema_version\":1", "\"repo_url\":\"https://example.com/acme/repo\"", "\"commit\":\"abc123\"",
    "\"generated_at\":\"2026-01-01T00:00:00Z\"", "\"file_count\":3", "\"chunk_count\":10",
    "\"languages\":[\"moonbit\",\"rust\"]", "\"index_mode\":\"bm25\"", "\"embedding_model\":null",
    "\"complete\":true",
  ]
  for key in keys {
    assert_true(first.contains(key), msg="missing " + key)
  }
  // ADR-020/ADR-015/ADR-019: `bm25_index`, `commit_reason` and the C0 skip
  // summary are appended in this fixed additive order (`null` / zero / empty
  // when absent), so every pre-existing key keeps its offset.
  assert_true(
    first.has_suffix(
      ",\"complete\":true,\"bm25_index\":null,\"commit_reason\":null,\"skipped_files\":0,\"skipped_reasons\":[]}",
    ),
    msg="bm25_index, commit_reason and skip summary additive keys last: " +
      first,
  )
  match manifest_commit_reason(first) {
    Some(value) =>
      abort("fixture: git manifest must not carry commit_reason: " + value)
    None => ()
  }
}

///|
/// Extract the additive commit_reason string from an index manifest JSON blob
/// (`None` for JSON null).
fn manifest_commit_reason(json : String) -> String? {
  // ADR-019 C0 appended `skipped_files`/`skipped_reasons` after
  // `commit_reason`, so the null probe matches the key prefix rather than the
  // whole JSON suffix.
  if json.contains(",\"commit_reason\":null") {
    return None
  }
  let marker = ",\"commit_reason\":\""
  match json.find(marker) {
    Some(index) => {
      let rest = json[index + marker.length():].to_owned()
      match rest.find("\"") {
        Some(end) => Some(rest[:end].to_owned())
        None => None
      }
    }
    None => None
  }
}

///|
test "index manifest records prebuilt bm25 store info additively (ADR-020)" {
  let info = match
    @reporting.Bm25IndexInfo::make(
      1,
      10,
      [
        "bm25/manifest.json", "bm25/docs.jsonl", "bm25/postings.jsonl", "bm25/docs.jsonl",
      ],
      true,
    ) {
    Ok(value) => value
    Err(e) => abort("fixture: bm25 info rejected: " + e.message())
  }
  assert_eq(info.format_version(), 1)
  assert_eq(info.chunk_count(), 10)
  assert_true(info.complete(), msg="store complete flag")
  // Duplicate file names are de-duplicated; caller order is preserved.
  assert_eq(info.files().length(), 3)
  assert_eq(info.files()[0], "bm25/manifest.json")
  assert_eq(info.files()[1], "bm25/docs.jsonl")
  assert_eq(info.files()[2], "bm25/postings.jsonl")
  let manifest = bm25_manifest().with_bm25_index(info)
  match manifest.bm25_index() {
    Some(recorded) => assert_eq(recorded.chunk_count(), 10)
    None => abort("fixture: with_bm25_index must record the info")
  }
  let json = manifest.to_json()
  assert_true(
    json.has_suffix(
      ",\"complete\":true,\"bm25_index\":{\"format_version\":1,\"chunk_count\":10,\"files\":[\"bm25/manifest.json\",\"bm25/docs.jsonl\",\"bm25/postings.jsonl\"],\"complete\":true},\"commit_reason\":null,\"skipped_files\":0,\"skipped_reasons\":[]}",
    ),
    msg="bm25_index serialized before commit_reason and the ADR-019 skip summary: " +
      json,
  )
  // The base `make` contract stays additive: no bm25_index summary by default.
  match bm25_manifest().bm25_index() {
    Some(_) => abort("fixture: base manifest has no bm25_index")
    None => ()
  }
}

///|
test "bm25 store info rejects negative counts and blank file names" {
  match @reporting.Bm25IndexInfo::make(0, 1, ["bm25/manifest.json"], true) {
    Ok(_) => abort("format_version 0 must be rejected")
    Err(e) =>
      assert_eq(
        e.message(),
        "value must not be negative: index.bm25_index.format_version",
      )
  }
  match @reporting.Bm25IndexInfo::make(1, -1, ["bm25/manifest.json"], true) {
    Ok(_) => abort("negative chunk_count must be rejected")
    Err(e) =>
      assert_eq(
        e.message(),
        "value must not be negative: index.bm25_index.chunk_count",
      )
  }
  match @reporting.Bm25IndexInfo::make(1, 1, [" "], true) {
    Ok(_) => abort("blank file name must be rejected")
    Err(e) =>
      assert_eq(e.message(), "field must not be empty: index.bm25_index.files")
  }
}

///|
test "hybrid index requires and serializes an embedding model" {
  let manifest = match
    @reporting.IndexManifest::make(
      1,
      "https://example.com/acme/repo",
      None,
      "2026-01-01T00:00:00Z",
      1,
      2,
      ["moonbit"],
      @reporting.IndexMode::Hybrid,
      Some("embed-v1"),
      false,
    ) {
    Ok(value) => value
    Err(e) => abort("fixture: hybrid manifest rejected: " + e.message())
  }
  let json = manifest.to_json()
  assert_true(json.contains("\"index_mode\":\"hybrid\""), msg="mode")
  assert_true(
    json.contains("\"embedding_model\":\"embed-v1\""),
    msg="embedding model",
  )
  assert_true(json.contains("\"commit\":null"), msg="local commit")
  assert_true(json.contains("\"complete\":false"), msg="incomplete flag")
  // ADR-015: attaching the derived missing-commit reason is additive and keeps
  // `commit: null` honest (no fabricated SHA).
  let local_manifest = manifest.with_commit_reason("local-directory-no-commit")
  match local_manifest.commit_reason() {
    Some(reason) =>
      assert_true(
        reason == "local-directory-no-commit",
        msg="local directory reason: " + reason,
      )
    None => abort("fixture: reason must be recorded")
  }
  let local_json = local_manifest.to_json()
  assert_true(
    local_json.contains("\"commit\":null"),
    msg="local index commit stays null: " + local_json,
  )
  assert_true(
    local_json.contains(",\"commit_reason\":\"local-directory-no-commit\""),
    msg="local index records the explicit commit_reason: " + local_json,
  )
  assert_true(
    local_json.has_suffix(
      ",\"commit_reason\":\"local-directory-no-commit\",\"skipped_files\":0,\"skipped_reasons\":[]}",
    ),
    msg="ADR-019 skip summary appended after commit_reason: " + local_json,
  )
}

///|
/// ADR-019 C0: skipped eligible files are recorded explicitly in the manifest
/// (total count plus sorted per-reason counts), never silently dropped.
test "index manifest records skipped files and reason counts additively" {
  let manifest = match
    bm25_manifest().with_skipped_summary(3, [
      ("read-failed", 1),
      ("empty-text", 2),
    ]) {
    Ok(value) => value
    Err(e) => abort("fixture: skipped summary rejected: " + e.message())
  }
  assert_eq(manifest.skipped_files(), 3)
  let reasons = manifest.skipped_reasons()
  assert_eq(reasons.length(), 2)
  assert_eq(reasons[0].0, "empty-text")
  assert_eq(reasons[0].1, 2)
  assert_eq(reasons[1].0, "read-failed")
  assert_eq(reasons[1].1, 1)
  let json = manifest.to_json()
  assert_true(
    json.has_suffix(
      ",\"skipped_files\":3,\"skipped_reasons\":[{\"reason\":\"empty-text\",\"count\":2},{\"reason\":\"read-failed\",\"count\":1}]}",
    ),
    msg="skip summary serialized deterministically: " + json,
  )
  // The existing complete/file_count semantics are unchanged.
  assert_true(manifest.complete(), msg="complete flag unchanged")
  assert_eq(manifest.file_count(), 3)
  // A mismatched total or duplicate reason is rejected, never silently absorbed.
  match bm25_manifest().with_skipped_summary(2, [("empty-text", 1)]) {
    Ok(_) => abort("mismatched skipped total must be rejected")
    Err(e) => assert_true(e.message().contains("sum"), msg=e.message())
  }
  match
    bm25_manifest().with_skipped_summary(2, [
      ("empty-text", 1),
      ("empty-text", 1),
    ]) {
    Ok(_) => abort("duplicate skip reason must be rejected")
    Err(e) => assert_true(e.message().contains("duplicate"), msg=e.message())
  }
}

///|
test "hybrid index without an embedding model is rejected" {
  match
    @reporting.IndexManifest::make(
      1,
      "https://example.com/acme/repo",
      Some("abc"),
      "2026-01-01T00:00:00Z",
      1,
      1,
      ["moonbit"],
      @reporting.IndexMode::Hybrid,
      None,
      true,
    ) {
    Ok(_) => abort("fixture: hybrid without embedding must be rejected")
    Err(e) =>
      assert_eq(
        e.message(),
        "embedding_model does not match index_mode: hybrid",
      )
  }
}

///|
test "bm25 index with an embedding model is rejected" {
  match
    @reporting.IndexManifest::make(
      1,
      "https://example.com/acme/repo",
      Some("abc"),
      "2026-01-01T00:00:00Z",
      1,
      1,
      ["moonbit"],
      @reporting.IndexMode::Bm25,
      Some("embed-v1"),
      true,
    ) {
    Ok(_) => abort("fixture: bm25 with embedding must be rejected")
    Err(e) =>
      assert_eq(e.message(), "embedding_model does not match index_mode: bm25")
  }
}

///|
test "index manifest rejects unsupported schema versions" {
  match
    @reporting.IndexManifest::make(
      2,
      "https://example.com/acme/repo",
      Some("abc"),
      "2026-01-01T00:00:00Z",
      1,
      1,
      ["moonbit"],
      @reporting.IndexMode::Bm25,
      None,
      true,
    ) {
    Ok(_) => abort("fixture: version 2 must be rejected")
    Err(e) => assert_eq(e.message(), "unsupported schema_version: 2")
  }
}

///|
test "index manifest rejects negative statistics" {
  match
    @reporting.IndexManifest::make(
      1,
      "https://example.com/acme/repo",
      Some("abc"),
      "2026-01-01T00:00:00Z",
      -1,
      1,
      ["moonbit"],
      @reporting.IndexMode::Bm25,
      None,
      true,
    ) {
    Ok(_) => abort("fixture: negative file count must be rejected")
    Err(e) =>
      assert_eq(e.message(), "value must not be negative: index.file_count")
  }
  match
    @reporting.IndexManifest::make(
      1,
      "https://example.com/acme/repo",
      Some("abc"),
      "2026-01-01T00:00:00Z",
      1,
      -1,
      ["moonbit"],
      @reporting.IndexMode::Bm25,
      None,
      true,
    ) {
    Ok(_) => abort("fixture: negative chunk count must be rejected")
    Err(e) =>
      assert_eq(e.message(), "value must not be negative: index.chunk_count")
  }
}

///|
test "index manifest rejects credential-bearing repository URLs" {
  match
    @reporting.IndexManifest::make(
      1,
      "https://user:token@example.com/acme/repo",
      Some("abc"),
      "2026-01-01T00:00:00Z",
      1,
      1,
      ["moonbit"],
      @reporting.IndexMode::Bm25,
      None,
      true,
    ) {
    Ok(_) => abort("fixture: credentialed URL must be rejected")
    Err(e) => {
      assert_eq(e.message(), "repo_url must not contain credentials")
      assert_true(!e.message().contains("token"), msg="must not echo secret")
      assert_true(!e.message().contains("user:"), msg="must not echo userinfo")
    }
  }
}

///|
fn manifest_with_url(
  url : String,
) -> Result[@reporting.IndexManifest, @reporting.ReportingError] {
  @reporting.IndexManifest::make(
    1,
    url,
    Some("abc"),
    "2026-01-01T00:00:00Z",
    1,
    1,
    ["moonbit"],
    @reporting.IndexMode::Bm25,
    None,
    true,
  )
}

///|
test "index manifest rejects scheme-less user-info credentials" {
  match manifest_with_url("user:token@example.com/acme/repo") {
    Ok(_) => abort("fixture: scheme-less userinfo must be rejected")
    Err(e) => {
      assert_eq(e.message(), "repo_url must not contain credentials")
      assert_true(!e.message().contains("token"), msg="must not echo secret")
    }
  }
}

///|
test "index manifest rejects credential query and fragment parameters" {
  match manifest_with_url("https://example.com/acme/repo?access_token=secret") {
    Ok(_) => abort("fixture: access_token query must be rejected")
    Err(e) => assert_eq(e.message(), "repo_url must not contain credentials")
  }
  match
    manifest_with_url("https://example.com/acme/repo?ref=main&api_key=secret") {
    Ok(_) => abort("fixture: api_key query must be rejected")
    Err(e) => assert_eq(e.message(), "repo_url must not contain credentials")
  }
  match manifest_with_url("https://example.com/acme/repo#access_token=secret") {
    Ok(_) => abort("fixture: access_token fragment must be rejected")
    Err(e) => assert_eq(e.message(), "repo_url must not contain credentials")
  }
  match manifest_with_url("https://example.com/acme/repo?accessToken=secret") {
    Ok(_) => abort("fixture: camelCase accessToken must be rejected")
    Err(e) => assert_eq(e.message(), "repo_url must not contain credentials")
  }
}

///|
test "index manifest accepts benign query parameters" {
  match manifest_with_url("https://example.com/acme/repo?ref=main&depth=1") {
    Ok(value) =>
      assert_eq(
        value.repo_url(),
        "https://example.com/acme/repo?ref=main&depth=1",
      )
    Err(e) => abort("fixture: benign query rejected: " + e.message())
  }
}

///|
test "index manifest accepts a scp-style repository location" {
  let manifest = @reporting.IndexManifest::make(
    1,
    "git@example.com:acme/repo.git",
    Some("abc"),
    "2026-01-01T00:00:00Z",
    0,
    0,
    [],
    @reporting.IndexMode::Bm25,
    None,
    true,
  )
  match manifest {
    Ok(value) => assert_eq(value.repo_url(), "git@example.com:acme/repo.git")
    Err(e) => abort("fixture: scp-style URL rejected: " + e.message())
  }
}

///|
test "index manifest requires a generation timestamp" {
  match
    @reporting.IndexManifest::make(
      1,
      "https://example.com/acme/repo",
      Some("abc"),
      "",
      1,
      1,
      ["moonbit"],
      @reporting.IndexMode::Bm25,
      None,
      true,
    ) {
    Ok(_) => abort("fixture: empty generated_at must be rejected")
    Err(e) =>
      assert_eq(e.message(), "field must not be empty: index.generated_at")
  }
}

///|
test "index manifest rejects an empty optional commit and embedding model" {
  match
    @reporting.IndexManifest::make(
      1,
      "https://example.com/acme/repo",
      Some(" "),
      "2026-01-01T00:00:00Z",
      1,
      1,
      ["moonbit"],
      @reporting.IndexMode::Bm25,
      None,
      true,
    ) {
    Ok(_) => abort("fixture: blank commit must be rejected")
    Err(e) => assert_eq(e.message(), "field must not be empty: index.commit")
  }
  match
    @reporting.IndexManifest::make(
      1,
      "https://example.com/acme/repo",
      Some("abc"),
      "2026-01-01T00:00:00Z",
      1,
      1,
      ["moonbit"],
      @reporting.IndexMode::Hybrid,
      Some(""),
      true,
    ) {
    Ok(_) => abort("fixture: blank embedding model must be rejected")
    Err(e) =>
      assert_eq(e.message(), "field must not be empty: index.embedding_model")
  }
}

///|
test "index languages reject blank entries" {
  match
    @reporting.IndexManifest::make(
      1,
      "https://example.com/acme/repo",
      Some("abc"),
      "2026-01-01T00:00:00Z",
      1,
      1,
      ["moonbit", " "],
      @reporting.IndexMode::Bm25,
      None,
      true,
    ) {
    Ok(_) => abort("fixture: blank language must be rejected")
    Err(e) => assert_eq(e.message(), "field must not be empty: index.languages")
  }
}

///|
test "index mode spellings are canonical" {
  assert_eq(@reporting.IndexMode::Bm25.to_string(), "bm25")
  assert_eq(@reporting.IndexMode::Hybrid.to_string(), "hybrid")
}
