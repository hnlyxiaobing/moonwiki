// Blackbox L0 tests for the M2 facades: validate / search / rebuild_index /
// validate_config / doctor (app:usecases@v1). All zero-model, zero-network,
// using the spi Recording/Replay fakes. Shared helpers (must, must_spi,
// make_services, base_options, must_change, fingerprint_changed_page,
// prev_via_dry_run) live in generate_test.mbt / update_test.mbt in the same
// blackbox test package.

// ---------------------------------------------------------------------------
// validate
// ---------------------------------------------------------------------------

///|
test "validate flags unsafe markdown and degrades without a snapshot" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let token = @spi.FakeCancellationToken::make()
  let clean = @usecases.ValidatePageInput::{
    page_id: "p1",
    markdown: "# Clean page\n\nBody text here.",
    ir_json: None,
  }
  let dirty = @usecases.ValidatePageInput::{
    page_id: "p2",
    markdown: "# Bad page\n\n<script>alert(1)</script>",
    ir_json: None,
  }
  let opts = @usecases.ValidateOptions::{
    run_id: "run-val",
    pages: [clean, dirty],
    snapshot: None,
    evidence: [],
    allowed_paths: ["README.md"],
  }
  let report = must(@usecases.validate(services, opts, token), "validate ok")
  assert_true(report.unverified, msg="no snapshot => every result unverified")
  assert_true(!report.is_ok, msg="unsafe markdown => merged not ok")
  assert_true(report.page_results.length() == 2, msg="both pages validated")
  assert_true(report.page_results[0].is_ok, msg="clean page is ok")
  assert_true(
    report.page_results[0].unverified,
    msg="clean page marked unverified without snapshot",
  )
  assert_true(!report.page_results[1].is_ok, msg="dirty page flagged")
  assert_true(
    report.page_results[1].error_count >= 1,
    msg="dirty page has at least one error",
  )
}

///|
/// One eligible source file for the validate reference fixtures.
fn val_entry(name : String) -> @model.FileEntry {
  let path = match @model.RepoPath::parse("src/" + name) {
    Ok(p) => p
    Err(e) => abort("validate fixture path: " + e.message())
  }
  match
    @model.FileEntry::make(
      path,
      10,
      "moonbit",
      @model.FileKind::Source,
      "h-" + name,
      true,
      None,
      @model.Sensitivity::Normal,
    ) {
    Ok(e) => e
    Err(e) => abort("validate fixture entry: " + e.message())
  }
}

///|
/// A Git snapshot with one eligible file per supplied name.
fn val_snapshot(names : Array[String]) -> @model.Snapshot {
  let entries : Array[@model.FileEntry] = []
  for name in names {
    entries.push(val_entry(name))
  }
  match
    @model.Snapshot::make(
      "snap",
      Some("commit1"),
      @model.SourceKind::Git,
      "",
      "pol",
      "man",
      entries,
    ) {
    Ok(s) => s
    Err(e) => abort("validate fixture snapshot: " + e.message())
  }
}

///|
/// Evidence anchored on `src/<name>` with the matching content hash.
fn val_evidence(id : String, name : String) -> @model.Evidence {
  let path = match @model.RepoPath::parse("src/" + name) {
    Ok(p) => p
    Err(e) => abort("validate fixture evidence path: " + e.message())
  }
  match @model.Evidence::make(id, path, 1, 2, "h-" + name, "ex-" + id) {
    Ok(e) => e
    Err(e) => abort("validate fixture evidence: " + e.message())
  }
}

///|
/// PageIr JSON whose single fact claim carries the supplied evidence id.
fn val_ir_json(evidence_id : String) -> String {
  "{\"schema_version\":1,\"page_id\":\"p1\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"fact text\",\"evidence_ids\":[\"" +
  evidence_id +
  "\"]}]}"
}

///|
/// P0-2: a snapshot without an evidence pool cannot run reference checks, so
/// every page must be reported `unverified` instead of silently passing.
test "validate marks pages unverified when the evidence pool is empty" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let token = @spi.FakeCancellationToken::make()
  let opts = @usecases.ValidateOptions::{
    run_id: "run-val-empty-evidence",
    pages: [
      @usecases.ValidatePageInput::{
        page_id: "p1",
        markdown: "# Clean page\n\nBody.",
        ir_json: Some(val_ir_json("ghost")),
      },
    ],
    snapshot: Some(val_snapshot(["a"])),
    evidence: [],
    allowed_paths: [],
  }
  let report = must(@usecases.validate(services, opts, token), "validate ok")
  assert_true(
    report.unverified,
    msg="empty evidence => references cannot run => report unverified",
  )
  assert_true(
    report.page_results[0].unverified,
    msg="page marked unverified when references could not run",
  )
}

///|
/// P0-2: with a snapshot + evidence + parseable IR, reference validation runs
/// for real: a fact citing an unknown id is caught, and the result is NOT
/// unverified.
test "validate actually runs reference checks with snapshot + evidence + IR" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let token = @spi.FakeCancellationToken::make()
  let opts = @usecases.ValidateOptions::{
    run_id: "run-val-refs",
    pages: [
      @usecases.ValidatePageInput::{
        page_id: "p1",
        markdown: "# Clean page\n\nBody.",
        ir_json: Some(val_ir_json("ghost")),
      },
    ],
    snapshot: Some(val_snapshot(["a"])),
    evidence: [val_evidence("ev-a", "a")],
    allowed_paths: [],
  }
  let report = must(@usecases.validate(services, opts, token), "validate ok")
  assert_true(!report.unverified, msg="references ran => not unverified")
  assert_true(
    !report.page_results[0].is_ok,
    msg="fabricated evidence id caught",
  )
  assert_true(
    report.page_results[0].error_count >= 1,
    msg="unknown evidence id is an error",
  )
}

///|
test "validate accepts a fact whose evidence id is in the pool" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let token = @spi.FakeCancellationToken::make()
  let opts = @usecases.ValidateOptions::{
    run_id: "run-val-refs-ok",
    pages: [
      @usecases.ValidatePageInput::{
        page_id: "p1",
        markdown: "# Clean page\n\nBody.",
        ir_json: Some(val_ir_json("ev-a")),
      },
    ],
    snapshot: Some(val_snapshot(["a"])),
    evidence: [val_evidence("ev-a", "a")],
    allowed_paths: [],
  }
  let report = must(@usecases.validate(services, opts, token), "validate ok")
  assert_true(!report.unverified, msg="references ran => not unverified")
  assert_true(report.page_results[0].is_ok, msg="whitelisted evidence accepted")
}

///|
test "validate propagates cancellation" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let token = @spi.FakeCancellationToken::make()
  token.cancel()
  let opts = @usecases.ValidateOptions::{
    run_id: "run-val-cancel",
    pages: [],
    snapshot: None,
    evidence: [],
    allowed_paths: [],
  }
  match @usecases.validate(services, opts, token) {
    Err(@usecases.UseCaseError::Cancelled) => ()
    Ok(_) => abort("expected Err(Cancelled)")
    Err(other) => abort("expected Cancelled, got " + other.kind())
  }
}

///|
test "validate checks Mermaid blocks and rendered frontmatter shape" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let token = @spi.FakeCancellationToken::make()
  let pages : Array[@usecases.ValidatePageInput] = [
    @usecases.ValidatePageInput::{
      page_id: "bad-mermaid",
      markdown: "# Bad chart\n\n```mermaid\npie\n  \"a\": 1\n```\n",
      ir_json: None,
    },
    @usecases.ValidatePageInput::{
      page_id: "open-mermaid",
      markdown: "# Open chart\n\n```mermaid\nflowchart TD\n  A --> B\n",
      ir_json: None,
    },
    @usecases.ValidatePageInput::{
      page_id: "malformed-frontmatter",
      markdown: "---\ntitle: \"T\"\n---\n# Body\n",
      ir_json: None,
    },
    @usecases.ValidatePageInput::{
      page_id: "plain",
      markdown: "# Plain\n\nNo frontmatter and no diagrams.\n",
      ir_json: None,
    },
  ]
  let opts = @usecases.ValidateOptions::{
    run_id: "run-val-mermaid-frontmatter",
    pages,
    snapshot: None,
    evidence: [],
    allowed_paths: [],
  }
  let report = must(@usecases.validate(services, opts, token), "validate ok")
  assert_true(!report.is_ok, msg="invalid Mermaid / frontmatter blocks")
  assert_true(!report.page_results[0].is_ok, msg="bad Mermaid page flagged")
  assert_true(!report.page_results[1].is_ok, msg="unterminated Mermaid flagged")
  assert_true(
    !report.page_results[2].is_ok,
    msg="malformed frontmatter shape flagged",
  )
  assert_true(
    report.page_results[3].is_ok,
    msg="plain page without frontmatter stays valid in normal mode",
  )
  let mut saw_invalid_mermaid = false
  let mut saw_unterminated = false
  let mut saw_frontmatter = false
  for issue in report.merged.errors() {
    if issue.code() == @document.MermaidInvalid {
      saw_invalid_mermaid = true
    }
    if issue.code() == @document.MermaidUnterminated {
      saw_unterminated = true
    }
    if issue.code() == @document.FrontmatterMissingField {
      saw_frontmatter = true
    }
  }
  assert_true(saw_invalid_mermaid, msg="MermaidInvalid merged into report")
  assert_true(saw_unterminated, msg="MermaidUnterminated merged into report")
  assert_true(saw_frontmatter, msg="FrontmatterMissingField merged into report")
}

// ---------------------------------------------------------------------------
// search
// ---------------------------------------------------------------------------

///|
test "search builds an index and returns matching hits" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let base = base_options()
  let token = @spi.FakeCancellationToken::make()
  let opts = @usecases.SearchOptions::{
    run_id: "run-search",
    source: base.source,
    inventory_policy: base.inventory_policy,
    query: "world",
    limit: 5,
    prebuilt_index_files: None,
  }
  let report = must(@usecases.search(services, opts, token), "search ok")
  assert_true(report.index_chunk_count > 0, msg="index built over the snapshot")
  assert_true(!report.partial, msg="default fixture indexes fully")
  assert_true(
    report.hits.length() >= 1,
    msg="query 'world' matches the README chunk",
  )
  assert_true(model.recorded_count() == 0, msg="search never calls the model")
}

///|
test "search rejects an empty query and propagates cancellation" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let base = base_options()
  // Empty query -> InvalidInput (before any snapshot work).
  let empty = @usecases.SearchOptions::{
    run_id: "run-search-e",
    source: base.source,
    inventory_policy: base.inventory_policy,
    query: "",
    limit: 5,
    prebuilt_index_files: None,
  }
  match @usecases.search(services, empty, @spi.FakeCancellationToken::make()) {
    Err(@usecases.UseCaseError::InvalidInput(_)) => ()
    Ok(_) => abort("expected InvalidInput for empty query")
    Err(other) => abort("expected InvalidInput, got " + other.kind())
  }
  // Pre-cancelled token -> Cancelled (fake prepare honors the token).
  let token = @spi.FakeCancellationToken::make()
  token.cancel()
  let ok = @usecases.SearchOptions::{
    run_id: "run-search-c",
    source: base.source,
    inventory_policy: base.inventory_policy,
    query: "world",
    limit: 5,
    prebuilt_index_files: None,
  }
  match @usecases.search(services, ok, token) {
    Err(@usecases.UseCaseError::Cancelled) => ()
    Ok(_) => abort("expected Cancelled")
    Err(other) => abort("expected Cancelled, got " + other.kind())
  }
  assert_true(model.recorded_count() == 0, msg="no model call on error/cancel")
}

///|
/// Re-chunk all eligible fixture files through the same public retrieval input
/// used by the search pipeline and serialize them as a prebuilt BM25 store
/// (`manifest.json`/`docs.jsonl`/`postings.jsonl`, ADR-020).
fn search_prebuilt_files_for(
  git : @spi.FakeGitAccess,
  source : @spi.Source,
  policy : @spi.InventoryPolicy,
) -> Array[(String, String)] {
  let token = @spi.FakeCancellationToken::make()
  let handle = must_spi(git.prepare(source, policy, token), "prepare fixture")
  let stream = must_spi(git.manifest(handle), "manifest fixture")
  let chunks : Array[@retrieval.Chunk] = []
  let mut more = true
  while more {
    let batch = must_spi(stream.next_batch(64), "manifest batch")
    if batch.length() == 0 {
      more = false
    } else {
      for meta in batch {
        let entry = meta.entry()
        if !entry.eligible() {
          continue
        }
        match git.read(handle, entry.path().to_string(), 1048576) {
          Ok(view) => {
            let text = @encoding/utf8.decode_lossy(
              Bytes::from_array(view.content()),
            )
            match
              @retrieval.ChunkInput::make(
                entry.path(),
                entry.language(),
                entry.kind(),
                entry.content_hash(),
                text,
              ) {
              Ok(input) =>
                match
                  @retrieval.chunk_file(
                    input,
                    @retrieval.ChunkPolicy::default(),
                  ) {
                  Ok(more_chunks) =>
                    for chunk in more_chunks {
                      chunks.push(chunk)
                    }
                  Err(_) => ()
                }
              Err(_) => ()
            }
          }
          Err(_) => ()
        }
      }
    }
  }
  @retrieval.serialize_bm25_index(
    @retrieval.build_index(chunks, @retrieval.Bm25Params::default()),
  )
}

///|
/// Replace the first occurrence of `needle` in `text` with `replacement`; used
/// only to corrupt a prebuilt store fixture deterministically.
fn search_replace_once(
  text : String,
  needle : String,
  replacement : String,
) -> String {
  match text.find(needle) {
    None => text
    Some(pos) =>
      text[:pos].to_owned() +
      replacement +
      text[pos + needle.length():].to_owned()
  }
}

///|
test "search with prebuilt index matches memory rebuild without source reads" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let base = base_options()
  let token = @spi.FakeCancellationToken::make()
  let memory_opts = @usecases.SearchOptions::{
    run_id: "run-search-memory",
    source: base.source,
    inventory_policy: base.inventory_policy,
    query: "world",
    limit: 5,
    prebuilt_index_files: None,
  }
  let memory = must(
    @usecases.search(services, memory_opts, token),
    "memory search ok",
  )
  assert_eq(memory.index_source, "memory")
  assert_eq(memory.warnings.length(), 0)
  assert_true(memory.hits.length() >= 1, msg="memory search hits")
  let prebuilt_files = search_prebuilt_files_for(
    git,
    base.source,
    base.inventory_policy,
  )
  let entries_before = git.entry_count()
  let prebuilt_opts = @usecases.SearchOptions::{
    run_id: "run-search-prebuilt",
    source: base.source,
    inventory_policy: base.inventory_policy,
    query: "world",
    limit: 5,
    prebuilt_index_files: Some(prebuilt_files),
  }
  let prebuilt = must(
    @usecases.search(services, prebuilt_opts, token),
    "prebuilt search ok",
  )
  assert_eq(prebuilt.index_source, "prebuilt")
  assert_eq(prebuilt.warnings.length(), 0)
  assert_true(!prebuilt.partial, msg="prebuilt store is complete")
  assert_true(
    git.entry_count() == entries_before,
    msg="prebuilt search must not prepare a snapshot or read source",
  )
  assert_eq(prebuilt.index_chunk_count, memory.index_chunk_count)
  assert_eq(prebuilt.hits.length(), memory.hits.length())
  let mut i = 0
  while i < memory.hits.length() {
    let m = memory.hits[i]
    let p = prebuilt.hits[i]
    assert_eq(p.id, m.id)
    assert_eq(p.path, m.path)
    assert_eq(p.start_line, m.start_line)
    assert_eq(p.end_line, m.end_line)
    assert_eq(p.score, m.score)
    assert_eq(p.heading_path, m.heading_path)
    assert_eq(p.content_hash, m.content_hash)
    assert_eq(p.snippet, m.snippet)
    i = i + 1
  }
  // Additive hit fields are populated and the snippet is single-line bounded.
  let hit = memory.hits[0]
  assert_true(hit.id.length() > 0, msg="hit id present")
  assert_true(hit.content_hash.length() > 0, msg="hit content_hash present")
  assert_true(!hit.snippet.contains("\n"), msg="snippet stays single line")
  assert_true(
    hit.snippet.char_length() <= 160,
    msg="snippet bounded to 160 chars",
  )
  assert_true(model.recorded_count() == 0, msg="search never calls model")
}

///|
test "search falls back to memory with a fixed warning on corrupt or missing prebuilt index" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let base = base_options()
  let token = @spi.FakeCancellationToken::make()
  let memory_opts = @usecases.SearchOptions::{
    run_id: "run-search-mem2",
    source: base.source,
    inventory_policy: base.inventory_policy,
    query: "world",
    limit: 5,
    prebuilt_index_files: None,
  }
  let memory = must(
    @usecases.search(services, memory_opts, token),
    "memory search ok",
  )
  let files = search_prebuilt_files_for(git, base.source, base.inventory_policy)
  assert_eq(files.length(), 3)
  let bad_manifest = search_replace_once(
    files[0].1,
    "\"format_version\":1",
    "\"format_version\":999",
  )
  let corrupt : Array[(String, String)] = [
    (files[0].0, bad_manifest),
    files[1],
    files[2],
  ]
  let corrupt_opts = @usecases.SearchOptions::{
    run_id: "run-search-corrupt",
    source: base.source,
    inventory_policy: base.inventory_policy,
    query: "world",
    limit: 5,
    prebuilt_index_files: Some(corrupt),
  }
  let report = must(
    @usecases.search(services, corrupt_opts, token),
    "corrupt prebuilt falls back",
  )
  assert_eq(report.index_source, "memory")
  assert_eq(report.warnings.length(), 1)
  assert_eq(
    report.warnings[0],
    "prebuilt index unavailable or incompatible; rebuilt from source",
  )
  assert_eq(report.hits.length(), memory.hits.length())
  // Missing files (empty list) take the same fallback path with a warning.
  let missing_opts = @usecases.SearchOptions::{
    run_id: "run-search-missing",
    source: base.source,
    inventory_policy: base.inventory_policy,
    query: "world",
    limit: 5,
    prebuilt_index_files: Some([]),
  }
  let missing = must(
    @usecases.search(services, missing_opts, token),
    "missing prebuilt falls back",
  )
  assert_eq(missing.index_source, "memory")
  assert_eq(missing.warnings.length(), 1)
  assert_eq(missing.warnings[0], report.warnings[0])
  assert_true(model.recorded_count() == 0, msg="fallback never calls model")
}

///|
test "search matches CJK queries with the default token policy (ADR-020)" {
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "docs/zh.md",
      content: @encoding/utf8.encode(
        "# 中文文档\n\n搜索索引与中文分词测试。",
      ).to_array(),
    },
    @spi.FakeFile::{
      path: "docs/en.md",
      content: @encoding/utf8.encode("# English\n\nunrelated english text").to_array(),
    },
  ]
  let git = must_spi(@spi.FakeGitAccess::make(files, None, None), "fake git")
  let model = CompatModel::make(model_caps(), [])
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let base = base_options()
  let token = @spi.FakeCancellationToken::make()
  let opts = @usecases.SearchOptions::{
    run_id: "run-search-cjk",
    source: base.source,
    inventory_policy: base.inventory_policy,
    query: "中文",
    limit: 5,
    prebuilt_index_files: None,
  }
  let report = must(@usecases.search(services, opts, token), "cjk search ok")
  assert_eq(report.index_source, "memory")
  assert_true(report.hits.length() >= 1, msg="CJK query hits the Chinese doc")
  assert_eq(report.hits[0].path, "docs/zh.md")
  // The same query against the prebuilt store yields the same top hit.
  let prebuilt_files = search_prebuilt_files_for(
    git,
    base.source,
    base.inventory_policy,
  )
  let prebuilt_opts = @usecases.SearchOptions::{
    run_id: "run-search-cjk-prebuilt",
    source: base.source,
    inventory_policy: base.inventory_policy,
    query: "中文",
    limit: 5,
    prebuilt_index_files: Some(prebuilt_files),
  }
  let prebuilt = must(
    @usecases.search(services, prebuilt_opts, token),
    "cjk prebuilt search ok",
  )
  assert_eq(prebuilt.index_source, "prebuilt")
  assert_true(prebuilt.hits.length() >= 1, msg="prebuilt CJK hit")
  assert_eq(prebuilt.hits[0].path, report.hits[0].path)
  assert_eq(prebuilt.hits[0].score, report.hits[0].score)
}

///|
test "search hit snippet is deterministically truncated without splitting surrogate pairs" {
  let mut long_line = ""
  let mut i = 0
  while i < 30 {
    long_line = long_line + "alpha "
    i = i + 1
  }
  // Emoji (non-BMP surrogate pairs) straddle the 157-code-point cut point.
  let mut j = 0
  while j < 12 {
    long_line = long_line + "😀"
    j = j + 1
  }
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "docs/long.md",
      content: @encoding/utf8.encode(long_line).to_array(),
    },
  ]
  let git = must_spi(@spi.FakeGitAccess::make(files, None, None), "fake git")
  let model = CompatModel::make(model_caps(), [])
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let base = base_options()
  let token = @spi.FakeCancellationToken::make()
  let opts = @usecases.SearchOptions::{
    run_id: "run-search-snippet",
    source: base.source,
    inventory_policy: base.inventory_policy,
    query: "alpha",
    limit: 3,
    prebuilt_index_files: None,
  }
  let first = must(@usecases.search(services, opts, token), "snippet search")
  let second = must(@usecases.search(services, opts, token), "snippet repeat")
  assert_true(first.hits.length() >= 1, msg="long doc matched")
  let snippet = first.hits[0].snippet
  assert_eq(snippet.char_length(), 160)
  assert_true(snippet.has_suffix("..."), msg="truncated with ellipsis")
  assert_eq(snippet, second.hits[0].snippet)
  assert_true(!snippet.contains("\n"), msg="single-line snippet")
  assert_true(first.hits[0].text.length() > 160, msg="raw text stays complete")
}

// ---------------------------------------------------------------------------
// rebuild_index
// ---------------------------------------------------------------------------

///|
test "rebuild_index chunks the snapshot and surfaces completeness" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let base = base_options()
  let token = @spi.FakeCancellationToken::make()
  let opts = @usecases.IndexOptions::{
    run_id: "run-index",
    source: base.source,
    inventory_policy: base.inventory_policy,
  }
  let report = must(@usecases.rebuild_index(services, opts, token), "index ok")
  assert_true(report.chunk_count > 0, msg="index rebuild produces chunks")
  assert_true(
    report.files_eligible == 3,
    msg="default fixture has 3 eligible files",
  )
  assert_true(
    report.files_indexed == report.files_eligible,
    msg="all eligible files indexed (no skips)",
  )
  assert_true(!report.partial, msg="complete index is not partial")
  assert_true(
    model.recorded_count() == 0,
    msg="index rebuild never calls model",
  )
}

// ---------------------------------------------------------------------------
// validate_config
// ---------------------------------------------------------------------------

///|
test "validate_config rejects forbidden keys in repo config and allows user" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let token = @spi.FakeCancellationToken::make()

  // Clean repo -> ok.
  let clean_repo = @usecases.RepoConfigView::{
    source: "repo",
    present_keys: ["model", "language"],
  }
  let clean_opts = @usecases.ConfigOptions::{
    run_id: "run-cfg-ok",
    repo_config: clean_repo,
    user_config: None,
  }
  let clean_report = must(
    @usecases.validate_config(services, clean_opts, token),
    "clean config ok",
  )
  assert_true(clean_report.is_ok, msg="clean repo config is ok")
  assert_true(
    clean_report.violations.length() == 0,
    msg="no violations for clean repo",
  )

  // Repo with base_url -> violation; user may carry it.
  let bad_repo = @usecases.RepoConfigView::{
    source: "repo",
    present_keys: ["model", "base_url"],
  }
  let user = @usecases.RepoConfigView::{
    source: "user",
    present_keys: ["base_url", "api_key_env"],
  }
  let bad_opts = @usecases.ConfigOptions::{
    run_id: "run-cfg-bad",
    repo_config: bad_repo,
    user_config: Some(user),
  }
  let bad_report = must(
    @usecases.validate_config(services, bad_opts, token),
    "bad config evaluated",
  )
  assert_true(!bad_report.is_ok, msg="repo base_url is a violation")
  assert_true(
    bad_report.violations.length() == 1,
    msg="exactly one violation (only repo base_url)",
  )
  assert_true(
    bad_report.violations[0].key == "base_url",
    msg="violation names base_url",
  )
}

// ---------------------------------------------------------------------------
// doctor
// ---------------------------------------------------------------------------

///|
test "doctor reports consistent when previous matches current" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let (prev_snapshot, _roots) = prev_via_dry_run(services)
  let base = base_options()
  let token = @spi.FakeCancellationToken::make()
  let opts = @usecases.DoctorOptions::{
    run_id: "run-doc-ok",
    source: base.source,
    inventory_policy: base.inventory_policy,
    previous_snapshot: prev_snapshot,
    previous_pages: [],
  }
  let report = must(@usecases.doctor(services, opts, token), "doctor ok")
  assert_true(report.is_consistent, msg="matching previous => consistent")
  assert_true(
    report.drifted_pages.length() == 0,
    msg="no drift when nothing changed",
  )
  assert_true(
    report.missing_pages.length() == 0,
    msg="no missing pages with empty previous_pages",
  )
  assert_true(model.recorded_count() == 0, msg="doctor never calls the model")
}

///|
test "doctor surfaces drift and missing pages" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let (prev_snapshot, roots) = prev_via_dry_run(services)
  if roots.length() < 1 {
    abort("fixture must plan at least 1 page")
  }
  let target = roots[0]
  let base = base_options()
  let token = @spi.FakeCancellationToken::make()
  // One drifted page (fingerprint changed) + one missing page (package not in
  // the current graph).
  let previous_pages = [
    fingerprint_changed_page(target),
    fingerprint_changed_page("definitely-missing-package"),
  ]
  let opts = @usecases.DoctorOptions::{
    run_id: "run-doc-drift",
    source: base.source,
    inventory_policy: base.inventory_policy,
    previous_snapshot: prev_snapshot,
    previous_pages,
  }
  let report = must(@usecases.doctor(services, opts, token), "doctor ok")
  assert_true(!report.is_consistent, msg="drift => not consistent")
  assert_true(
    report.drifted_pages.length() >= 1,
    msg="fingerprint change surfaces drift",
  )
  let mut found_target = false
  for d in report.drifted_pages {
    if d == target {
      found_target = true
    }
  }
  assert_true(found_target, msg="drifted list contains the changed page")
  assert_true(
    report.missing_pages.length() >= 1,
    msg="unknown package surfaces as missing",
  )
  let mut found_missing = false
  for m in report.missing_pages {
    if m == "definitely-missing-package" {
      found_missing = true
    }
  }
  assert_true(found_missing, msg="missing list contains the unknown package")
}

// ---------------------------------------------------------------------------
// task-7: repository config trust-domain scan / value domain / narrowing
// ---------------------------------------------------------------------------

///|
fn config_has(items : Array[String], value : String) -> Bool {
  for item in items {
    if item == value {
      return true
    }
  }
  false
}

///|
test "scan_repo_config_keys honours safe keys and drops 5 trust-domain classes" {
  // The five malicious classes from architecture §9.1 / §9.3:
  //   1. base_url redirect   2. api_key_env (credential)   3. proxy
  //   4. pricing     5. hiding a model/provider in a forbidden section; plus an
  //   unknown key that a repository might try to smuggle in.
  let keys : Array[String] = [
    "project.language", "model.base_url", "model.api_key_env", "network.proxy", "project.pricing",
    "model.provider", "index.mode", "repository.include", "repository.exclude",
  ]
  let scan = @usecases.scan_repo_config_keys(keys)
  assert_true(
    config_has(scan.applied, "project.language"),
    msg="safe key applied",
  )
  assert_true(
    config_has(scan.applied, "repository.include"),
    msg="narrowing key applied",
  )
  assert_true(
    config_has(scan.applied, "repository.exclude"),
    msg="narrowing key applied",
  )
  let forbidden : Array[String] = [
    "model.base_url", "model.api_key_env", "network.proxy", "project.pricing", "model.provider",
  ]
  for key in forbidden {
    assert_true(config_has(scan.ignored, key), msg="forbidden ignored: " + key)
  }
  assert_true(config_has(scan.ignored, "index.mode"), msg="unknown ignored")
  assert_true(
    scan.warnings.length() >= 6,
    msg="every dropped key produces a warning",
  )
}

///|
test "classify_config_key separates safe / narrow / forbidden / unknown" {
  assert_true(
    @usecases.classify_config_key("project.language").kind == "safe",
    msg="language safe",
  )
  assert_true(
    @usecases.classify_config_key("repository.include").kind == "narrow",
    msg="include narrow",
  )
  assert_true(
    @usecases.classify_config_key("model.base_url").kind == "forbidden",
    msg="model section forbidden",
  )
  assert_true(
    @usecases.classify_config_key("project.api_key_env").kind == "forbidden",
    msg="credential key forbidden",
  )
  assert_true(
    @usecases.classify_config_key("pricing.models").kind == "forbidden",
    msg="pricing section forbidden",
  )
  assert_true(
    @usecases.classify_config_key("quality.unknown_thing").kind == "unknown",
    msg="unknown key",
  )
}

///|
test "validate_config_value enforces safe value domains" {
  // Accepted values.
  let accepted : Array[(String, String)] = [
    ("project.language", "en"),
    ("project.output", "docs/wiki"),
    ("project.max_pages", "auto"),
    ("project.max_pages", "12"),
    ("repository.include", "src/**,packages/a/**"),
    ("repository.exclude", "vendor/**"),
    ("repository.max_files", "1000"),
    ("repository.max_size_mib", "512"),
    ("monorepo.scope", "auto"),
    ("monorepo.scope", "packages:packages/a"),
    ("monorepo.allow_partial", "true"),
    ("monorepo.max_deep_packages", "4"),
    ("quality.require_citations", "true"),
    ("quality.require_mermaid_check", "false"),
    ("quality.coverage_warn_below", "0.85"),
  ]
  for (key, value) in accepted {
    match @usecases.validate_config_value(key, value) {
      Ok(_) => ()
      Err(e) => abort("valid value rejected: " + key + "=" + value + ": " + e)
    }
  }
  // Rejected values (untrusted repository could otherwise escape the envelope).
  let rejected : Array[(String, String)] = [
    ("project.language", ""),
    ("project.output", "/absolute"),
    ("project.output", "../escape"),
    ("project.max_pages", "lots"),
    ("repository.include", "../escape/**"),
    ("repository.include", "/etc/**"),
    ("repository.max_files", "abc"),
    ("repository.max_size_mib", "-1"),
    ("monorepo.scope", "everything"),
    ("monorepo.allow_partial", "yes"),
    ("quality.coverage_warn_below", "abc"),
    ("quality.coverage_warn_below", "1.2.3"),
  ]
  for (key, value) in rejected {
    match @usecases.validate_config_value(key, value) {
      Err(_) => ()
      Ok(_) => abort("invalid value accepted: " + key + "=" + value)
    }
  }
}

///|
test "ADR-014 P-27 safe whitelist admits the three filter switches only" {
  // The fixed safe whitelist is 13 keys: the 10 pre-existing safe keys plus
  // the three P-27 filter switches. Every one classifies as "safe" and is
  // applied by the trust-domain scan; forbidden keys are unchanged.
  let safe : Array[String] = [
    "project.language", "project.output", "project.max_pages", "monorepo.scope",
    "monorepo.allow_partial", "monorepo.max_deep_packages", "quality.require_citations",
    "quality.require_mermaid_check", "quality.coverage_warn_below", "quality.min_source_citation_ratio",
    "filters.exclude_tests", "filters.exclude_fixtures", "filters.exclude_archives",
  ]
  assert_true(safe.length() == 13, msg="expected 13 safe keys")
  for key in safe {
    assert_true(
      @usecases.classify_config_key(key).kind == "safe",
      msg="safe key classified safe: " + key,
    )
  }
  let scan = @usecases.scan_repo_config_keys(safe)
  assert_true(scan.applied.length() == 13, msg="all 13 safe keys applied")
  assert_true(scan.ignored.length() == 0, msg="no safe key ignored")
  assert_true(scan.warnings.length() == 0, msg="no warnings for safe keys")
  // Forbidden key rules are unchanged, including credential/network/pricing
  // names under the new filters section.
  let forbidden : Array[String] = [
    "model.base_url", "model.api_key_env", "network.proxy", "project.pricing", "pricing.models",
    "filters.base_url", "filters.api_key_env", "filters.token_env", "filters.proxy",
    "filters.pricing",
  ]
  for key in forbidden {
    assert_true(
      @usecases.classify_config_key(key).kind == "forbidden",
      msg="forbidden key stays forbidden: " + key,
    )
  }
}

///|
test "ADR-014 P-27 filter switches validate true/false only" {
  let filters : Array[String] = [
    "filters.exclude_tests", "filters.exclude_fixtures", "filters.exclude_archives",
  ]
  for key in filters {
    for value in ["true", "false", " true ", "false "] {
      match @usecases.validate_config_value(key, value) {
        Ok(_) => ()
        Err(e) => abort("valid bool rejected: " + key + "=" + value + ": " + e)
      }
    }
    for value in ["yes", "no", "1", "0", "", "TRUE", "on", "truex"] {
      match @usecases.validate_config_value(key, value) {
        Err(_) => ()
        Ok(_) => abort("invalid bool accepted: " + key + "=" + value)
      }
    }
  }
}

///|
test "narrow_inventory_limits may narrow but never widen the envelope" {
  let (files, bytes, warnings) = @usecases.narrow_inventory_limits(
    1_000,
    512L * 1_048_576L,
    50_000,
    1_073_741_824L,
  )
  assert_true(files == 1_000, msg="narrowed file limit kept")
  assert_true(bytes == 512L * 1_048_576L, msg="narrowed byte limit kept")
  assert_true(warnings.length() == 0, msg="no warning for narrowing")
  let (wide_files, wide_bytes, wide_warnings) = @usecases.narrow_inventory_limits(
    999_999, 2_147_483_648L, 50_000, 1_073_741_824L,
  )
  assert_true(wide_files == 50_000, msg="widening clamped to default files")
  assert_true(
    wide_bytes == 1_073_741_824L,
    msg="widening clamped to default bytes",
  )
  assert_true(wide_warnings.length() == 2, msg="each clamp warns")
  let (def_files, def_bytes, _w) = @usecases.narrow_inventory_limits(
    0, 0L, 50_000, 1_073_741_824L,
  )
  assert_true(def_files == 50_000, msg="zero = default files")
  assert_true(def_bytes == 1_073_741_824L, msg="zero = default bytes")
}

// ---------------------------------------------------------------------------
// task-7: environment diagnosis (mw doctor)
// ---------------------------------------------------------------------------

///|
fn diagnostic_input_ok() -> @usecases.DiagnosticInput {
  @usecases.DiagnosticInput::{
    git_repository: true,
    project_config_present: true,
    project_config_ok: true,
    project_config_warnings: [],
    project_config_ignored: [],
    pricing_present: true,
    pricing_models: ["model-x"],
    pricing_updated_at: "1780000000000",
    token_envs_present: ["OPENAI_API_KEY"],
    token_envs_missing: ["GITHUB_TOKEN"],
    workspace_writable: true,
    platform: "posix",
    cwd: "/work/repo",
  }
}

///|
test "diagnose_environment is clean on a healthy environment" {
  let report = @usecases.diagnose_environment(diagnostic_input_ok())
  assert_true(report.failures == 0, msg="no failures")
  assert_true(report.warnings == 0, msg="no warnings")
  assert_true(report.checks.length() >= 7, msg="all checks reported")
  for check in report.checks {
    assert_true(
      check.status == "ok",
      msg="check " + check.name + " should be ok, got " + check.status,
    )
  }
}

///|
test "diagnose_environment fails without git or a writable workspace" {
  let bad = @usecases.DiagnosticInput::{
    git_repository: false,
    project_config_present: false,
    project_config_ok: true,
    project_config_warnings: [],
    project_config_ignored: ["model.base_url", "network.proxy"],
    pricing_present: false,
    pricing_models: [],
    pricing_updated_at: "",
    token_envs_present: [],
    token_envs_missing: ["OPENAI_API_KEY"],
    workspace_writable: false,
    platform: "",
    cwd: ".",
  }
  let report = @usecases.diagnose_environment(bad)
  assert_true(report.failures == 2, msg="two failures: git + workspace")
  assert_true(report.warnings >= 5, msg="missing config/pricing/token warns")
  let mut saw_trust_warning = false
  for check in report.checks {
    if check.name == "config_trust" && check.status == "warn" {
      saw_trust_warning = true
      assert_true(
        check.message.contains("model.base_url"),
        msg="trust warning names the ignored keys",
      )
    }
    // Credential checks carry the variable NAME only, never a value.
    if check.name == "credentials" {
      assert_true(
        check.message.contains("OPENAI_API_KEY") ||
        check.message.contains("credential"),
        msg="credentials check mentions the variable names",
      )
    }
  }
  assert_true(saw_trust_warning, msg="ignored trust keys surfaced as a warning")
}
