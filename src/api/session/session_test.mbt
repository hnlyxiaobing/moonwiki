// Blackbox L0 tests for api:session@v1 (milestone 1: lifecycle + generate).
//
// Offline only: every provider is an spi fake (FakeGitAccess /
// RecordingModelProvider / RecordingEmbeddingProvider / FakeCancellationToken /
// RecordingProgressSink). No network, no real model, no clock. Assertions
// cover: open/close idempotency, closed-Session rejection, facade pass-through
// to app:usecases, and independence of two Sessions.

// ---------------------------------------------------------------------------
// Fixture helpers (unreachable-error abort is allowed in test fixtures)
// ---------------------------------------------------------------------------

///|
fn[T] must(r : Result[T, @session.SessionError], ctx : String) -> T {
  match r {
    Ok(v) => v
    Err(e) => abort(ctx + " => " + e.message())
  }
}

///|
fn[T] must_spi(r : Result[T, @spi.SpiError], ctx : String) -> T {
  match r {
    Ok(v) => v
    Err(e) => abort(ctx + " => " + e.message())
  }
}

///|
fn model_caps() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 1000,
    max_output_tokens: 500,
    context_window: 1500,
    supports_tools: true,
    supports_structured_output: false,
  }
}

///|
fn emb_caps() -> @spi.EmbeddingCapabilities {
  @spi.EmbeddingCapabilities::{
    max_batch_size: 64,
    max_dimensions: 1024,
    supports_normalization: true,
  }
}

///|
fn model_resp(text : String) -> @spi.ModelResponse {
  let usage = must_spi(@spi.Usage::make(100, 50, 150), "usage")
  @spi.ModelResponse::make(text, @spi.FinishReason::Stop, usage, false)
}

///|
/// Open the shared fixture session with the legacy Markdown script wrapped by
/// `LjCompatModel`: under ADR-010 the only publishable protocol is PageJson, so
/// the wrapper converts each scripted prose response into a contract-compliant
/// PageJson page grounded in the request's evidence headers. The inner
/// RecordingModelProvider is wrapped by `LjCompatModel`, which forwards the
/// recording/script observation methods so tests can still assert call counts.
fn fake_session() -> (
  @session.Session[
    @spi.FakeGitAccess,
    LjCompatModel,
    @spi.RecordingEmbeddingProvider,
  ],
  LjCompatModel,
) {
  let git = must_spi(@spi.FakeGitAccess::default(), "fake git")
  let script : Array[@spi.ModelResponse] = [
    model_resp("# Page A\n\nbody a"),
    model_resp("# Page B\n\nbody b"),
    model_resp("# Page C\n\nbody c"),
    model_resp("# Page D\n\nbody d"),
    model_resp("# Page E\n\nbody e"),
    model_resp("# Page F\n\nbody f"),
    model_resp("# Page G\n\nbody g"),
    model_resp("# Page H\n\nbody h"),
  ]
  let model = @spi.RecordingModelProvider::make(model_caps(), script)
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let cfg = @session.SessionConfig::make("model-x", "provider-x", "en")
  let compat = LjCompatModel::make(model)
  let session = @session.Session::open(cfg, git, compat, embedding)
  (session, compat)
}

///|
fn base_opts(run_id : String) -> @usecases.GenerateOptions {
  let source = must_spi(@spi.Source::make_local("/tmp/repo", ""), "source")
  let policy = must_spi(
    @spi.InventoryPolicy::make([], [], 100, 1_000_000),
    "policy",
  )
  // ADR-010 §B: PageJson is the only publishable protocol; the legacy Markdown
  // scripts are adapted to PageJson by LjCompatModel rather than requesting the
  // retired Markdown fallback.
  @usecases.GenerateOptions::default(
    run_id, source, policy, "model-x", "provider-x", "en", "2026-01-01T00:00:00Z",
  )
}

///|
fn json_opts(run_id : String) -> @usecases.GenerateOptions {
  let source = must_spi(@spi.Source::make_local("/tmp/repo", ""), "source")
  let policy = must_spi(
    @spi.InventoryPolicy::make([], [], 100, 1_000_000),
    "policy",
  )
  @usecases.GenerateOptions::default(
    run_id, source, policy, "model-x", "provider-x", "en", "2026-01-01T00:00:00Z",
  )
}

///|
fn rc() -> @session.RunControl[
  @spi.RecordingProgressSink,
  @spi.FakeCancellationToken,
] {
  @session.RunControl::make(
    @spi.RecordingProgressSink::make(),
    @spi.FakeCancellationToken::make(),
  )
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

///|
test "generate passes through to usecases and drives the model" {
  let (session, model) = fake_session()
  let report = must(session.generate(base_opts("run-gen"), rc()), "generate ok")
  assert_true(!session.is_closed(), msg="session stays open after a run")
  assert_true(
    report.pages.length() >= 1,
    msg="facade produced at least one page through usecases",
  )
  assert_true(
    model.recorded_count() >= 1,
    msg="model provider was invoked through the facade",
  )
  assert_true(
    model.recorded_requests().length() == model.recorded_count(),
    msg="compat wrapper forwards recorded requests in call order",
  )
  assert_true(
    model.scripted_remaining() < 8 && model.scripted_remaining() >= 0,
    msg="compat wrapper forwards scripted_remaining after consuming responses: " +
      model.scripted_remaining().to_string(),
  )
  assert_true(
    report.chunks_built >= 1,
    msg="chunks were built (full pipeline ran)",
  )
}

///|
test "close is idempotent and rejects operations on a closed session" {
  let (session, _model) = fake_session()
  assert_true(!session.is_closed(), msg="fresh session is open")
  // First close marks it closed and would cancel any in-flight run.
  session.close()
  assert_true(session.is_closed(), msg="session is closed after close")
  // Second close is a no-op (idempotent): must not panic or error.
  session.close()
  assert_true(session.is_closed(), msg="still closed after second close")
  // A closed Session rejects a new operation before touching providers.
  match session.generate(base_opts("run-closed"), rc()) {
    Err(@session.SessionError::Closed(_)) => ()
    Ok(_) => abort("expected Err(Closed) on a closed session")
    Err(other) => abort("expected Closed, got " + other.kind())
  }
}

///|
test "two sessions are independent: closing one does not affect the other" {
  let (s1, _m1) = fake_session()
  let (s2, _m2) = fake_session()
  s1.close()
  assert_true(s1.is_closed(), msg="s1 is closed")
  assert_true(!s2.is_closed(), msg="s2 is unaffected by s1.close")
  // s2 can still run; s1 cannot.
  let r2 = must(s2.generate(base_opts("run-s2"), rc()), "s2 generate ok")
  assert_true(r2.pages.length() >= 1, msg="s2 produced pages")
  match s1.generate(base_opts("run-s1"), rc()) {
    Err(@session.SessionError::Closed(_)) => ()
    Ok(_) => abort("expected s1 to reject after close")
    Err(other) => abort("expected Closed, got " + other.kind())
  }
}

///|
fn with_dry_run(o : @usecases.GenerateOptions) -> @usecases.GenerateOptions {
  @usecases.GenerateOptions::{
    run_id: o.run_id,
    source: o.source,
    inventory_policy: o.inventory_policy,
    model_name: o.model_name,
    provider: o.provider,
    language: o.language,
    generated_at: o.generated_at,
    dry_run: true,
    budget: o.budget,
    scope: o.scope,
    max_pages: o.max_pages,
    max_output_tokens: o.max_output_tokens,
    strict_quality: o.strict_quality,
    planning: o.planning,
    previous_editorial_plan: o.previous_editorial_plan,
    generator: o.generator,
    bytes_per_token: o.bytes_per_token,
    price_per_1k: o.price_per_1k,
    pricing_source: None,
    pricing_updated_at: None,
    source_link_mode: o.source_link_mode,
    source_link_commit: o.source_link_commit,
    source_link_remote_base: o.source_link_remote_base,
    output_format: o.output_format,
    tool_version: o.tool_version,
    max_deep_packages: o.max_deep_packages,
    require_citations: o.require_citations,
    require_mermaid_check: o.require_mermaid_check,
    output_dir_depth: o.output_dir_depth,
    coverage_warn_below: o.coverage_warn_below,
    min_source_citation_ratio_bps: o.min_source_citation_ratio_bps,
    thin_max_files: o.thin_max_files,
    thin_max_bytes: o.thin_max_bytes,
    response_timeout_ms: o.response_timeout_ms,
    concurrency: o.concurrency,
  }
}

///|
test "caller cancellation short-circuits to Cancelled before provider work" {
  let (session, model) = fake_session()
  let token = @spi.FakeCancellationToken::make()
  token.cancel()
  let rc = @session.RunControl::make(@spi.RecordingProgressSink::make(), token)
  match session.generate(base_opts("run-cancel"), rc) {
    Err(@session.SessionError::UseCase(@usecases.UseCaseError::Cancelled)) => ()
    Ok(_) => abort("expected Cancelled on a pre-cancelled token")
    Err(other) => abort("expected Cancelled, got " + other.kind())
  }
  assert_true(
    model.recorded_count() == 0,
    msg="no model call when the run is pre-cancelled",
  )
}

///|
test "update facade reports no-change without model calls" {
  let (session, model) = fake_session()
  let prev = must(
    session.generate(with_dry_run(base_opts("run-prev")), rc()),
    "prev dry-run",
  )
  assert_true(
    model.recorded_count() == 0,
    msg="dry-run generate makes no model call",
  )
  let opts = @usecases.UpdateOptions::make(
    base_opts("run-upd"),
    prev.snapshot,
    [],
  )
  let report = must(session.update(opts, rc()), "update ok")
  assert_true(
    report.no_change,
    msg="identical snapshot through the facade reports no_change",
  )
  assert_true(
    model.recorded_count() == 0,
    msg="no model call on a no-change update",
  )
  assert_true(
    report.regenerated.length() == 0,
    msg="nothing regenerated on no_change",
  )
}

///|
test "validate facade validates pages and surfaces issues" {
  let (session, _model) = fake_session()
  let page = @usecases.ValidatePageInput::{
    page_id: "p1",
    markdown: "# Title\n\nSee [missing](does-not-exist.md).",
    ir_json: None,
  }
  let opts = @usecases.ValidateOptions::{
    run_id: "run-val",
    pages: [page],
    snapshot: None,
    evidence: [],
    allowed_paths: [],
  }
  let report = must(session.validate(opts, rc()), "validate ok")
  assert_true(
    report.page_results.length() == 1,
    msg="one page validated through the facade",
  )
  assert_true(report.unverified, msg="no snapshot => results are unverified")
  assert_true(!report.is_ok, msg="broken link is reported as an issue")
}

///|
test "search facade builds an index over the snapshot" {
  let (session, _model) = fake_session()
  let source = must_spi(@spi.Source::make_local("/tmp/repo", ""), "source")
  let policy = must_spi(
    @spi.InventoryPolicy::make([], [], 100, 1_000_000),
    "policy",
  )
  let opts = @usecases.SearchOptions::{
    run_id: "run-search",
    source,
    inventory_policy: policy,
    query: "the",
    limit: 5,
    prebuilt_index_files: None,
  }
  let report = must(session.search(opts, rc()), "search ok")
  assert_true(
    report.index_chunk_count > 0,
    msg="facade built a chunk index from the snapshot",
  )
}

///|
test "make_local_source rejects path traversal and accepts a safe subdir" {
  match @session.make_local_source("/repo", "../escape") {
    Err(@session.SessionError::InvalidInput(_)) => ()
    Ok(_) => abort("expected InvalidInput for a '..' subdir")
    Err(other) => abort("expected InvalidInput, got " + other.kind())
  }
  let source = must(@session.make_local_source("/repo", ""), "empty subdir")
  assert_true(!source.is_remote(), msg="empty subdir yields a local source")
}

///|
test "default assembly runs offline through platform:git" {
  // Real local git binary, no network, no model: dry_run reads the snapshot
  // from the current worktree via GitCliAccess and returns before any model
  // call. This proves the default wiring (platform:git + spi fakes) runs.
  let session = @session.Session::open_default("m", "p", "en")
  let cwd = match @env.current_dir() {
    Some(s) => s
    None => abort("current_dir unavailable")
  }
  // Restrict to this package's own directory: small, deterministic, well under
  // the inventory caps, and guaranteed present in the task worktree.
  let source = must(
    @session.make_local_source(cwd, "src/api/session"),
    "session subdir source",
  )
  let policy = must_spi(
    @spi.InventoryPolicy::make([], [], 1000, 10_000_000),
    "policy",
  )
  let base = @usecases.GenerateOptions::default(
    "run-default", source, policy, "m", "p", "en", "2026-01-01T00:00:00Z",
  )
  let report = must(
    session.generate(with_dry_run(base), rc()),
    "default dry-run generate",
  )
  assert_true(
    report.snapshot.entry_count() > 0,
    msg="default assembly read the local git snapshot",
  )
  assert_true(
    report.pages.length() == 0,
    msg="dry-run produces no pages through the default assembly",
  )
}

// ---------------------------------------------------------------------------
// api:session@v2: DTO re-export wall + rebuild_index facade
// ---------------------------------------------------------------------------

///|
/// Build IndexOptions for the rebuild_index facade tests (offline fake source).
fn index_opts(run_id : String) -> @usecases.IndexOptions {
  let source = must_spi(@spi.Source::make_local("/tmp/repo", ""), "source")
  let policy = must_spi(
    @spi.InventoryPolicy::make([], [], 100, 1_000_000),
    "policy",
  )
  @usecases.IndexOptions::{ run_id, source, inventory_policy: policy, }
}

///|
test "re-exported DTOs are constructible and readable via @session.*" {
  // The whole point of api:session@v2: a consumer names @session.* (not
  // @usecases.*) to build options and read report/error fields, so it never
  // has to import app. Construct + read through the aliases here to lock that
  // contract (the throwaway only-@session spike is the stronger proof and is
  // not committed).
  let source = must_spi(@spi.Source::make_local("/tmp/repo", ""), "source")
  let policy = must_spi(
    @spi.InventoryPolicy::make([], [], 100, 1_000_000),
    "policy",
  )
  let opts = @session.GenerateOptions::default(
    "r-dto", source, policy, "model-x", "provider-x", "en", "2026-01-01T00:00:00Z",
  )
  assert_true(
    opts.run_id == "r-dto",
    msg="run_id readable on re-exported GenerateOptions",
  )
  assert_true(opts.model_name == "model-x", msg="model_name readable")
  assert_true(!opts.dry_run, msg="default dry_run is false")
  let idx = @session.IndexOptions::{
    run_id: "r-idx",
    source,
    inventory_policy: policy,
  }
  assert_true(
    idx.run_id == "r-idx",
    msg="IndexOptions constructible + readable via the alias",
  )
  let err = @session.UseCaseError::Cancelled
  assert_true(
    err.kind() == "Cancelled",
    msg="UseCaseError constructible + kind() via the alias",
  )
}

///|
test "rebuild_index facade rebuilds the chunk index over the snapshot" {
  let (session, _model) = fake_session()
  let report = must(
    session.rebuild_index(index_opts("run-idx"), rc()),
    "rebuild_index ok",
  )
  assert_true(report.run_id == "run-idx", msg="run_id passed through")
  assert_true(
    report.chunk_count > 0,
    msg="facade built chunks from the snapshot",
  )
  assert_true(report.files_eligible > 0, msg="facade counted eligible files")
  assert_true(!report.partial, msg="no skips on the default fake snapshot")
}

///|
test "rebuild_index facade rejects an empty run_id with InvalidInput" {
  let (session, _model) = fake_session()
  match session.rebuild_index(index_opts(""), rc()) {
    Err(@session.SessionError::UseCase(@usecases.UseCaseError::InvalidInput(_))) =>
      ()
    Ok(_) => abort("expected InvalidInput for an empty run_id")
    Err(other) => abort("expected UseCase(InvalidInput), got " + other.kind())
  }
}

///|
test "rebuild_index facade rejects a closed session" {
  let (session, _model) = fake_session()
  session.close()
  match session.rebuild_index(index_opts("run-closed-idx"), rc()) {
    Err(@session.SessionError::Closed(_)) => ()
    Ok(_) => abort("expected Closed on a closed session")
    Err(other) => abort("expected Closed, got " + other.kind())
  }
}

///|
test "rebuild_index facade short-circuits a pre-cancelled run" {
  let (session, model) = fake_session()
  let token = @spi.FakeCancellationToken::make()
  token.cancel()
  let rc = @session.RunControl::make(@spi.RecordingProgressSink::make(), token)
  match session.rebuild_index(index_opts("run-cancel-idx"), rc) {
    Err(@session.SessionError::UseCase(@usecases.UseCaseError::Cancelled)) => ()
    Ok(_) => abort("expected Cancelled on a pre-cancelled run")
    Err(other) => abort("expected Cancelled, got " + other.kind())
  }
  assert_true(
    model.recorded_count() == 0,
    msg="no model call when rebuild_index is pre-cancelled",
  )
}

///|
test "default JSON generate sends schema and records page-json state protocol" {
  // Contract-compliant fixture: five distinct sources plus enough body text
  // for the Overview minimum (the real page-contract gate is blocking now).
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "README.md",
      content: @encoding/utf8.encode("# Demo\n\nA single-page repo.\n").to_array(),
    },
    @spi.FakeFile::{
      path: "a.mbt",
      content: @encoding/utf8.encode("///|\npub fn a() -> Int { 1 }\n").to_array(),
    },
    @spi.FakeFile::{
      path: "b.mbt",
      content: @encoding/utf8.encode("///|\npub fn b() -> Int { 2 }\n").to_array(),
    },
    @spi.FakeFile::{
      path: "c.mbt",
      content: @encoding/utf8.encode("///|\npub fn c() -> Int { 3 }\n").to_array(),
    },
    @spi.FakeFile::{
      path: "d.mbt",
      content: @encoding/utf8.encode("///|\npub fn d() -> Int { 4 }\n").to_array(),
    },
    @spi.FakeFile::{
      path: "e.mbt",
      content: @encoding/utf8.encode("///|\npub fn e() -> Int { 5 }\n").to_array(),
    },
  ]
  let git = must_spi(@spi.FakeGitAccess::make(files, None, None), "fake git")
  let model = SelfrunJsonModel::make(model_caps())
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let cfg = @session.SessionConfig::make("model-x", "provider-x", "en")
  let session = @session.Session::open(cfg, git, model, embedding)
  let report = must(
    session.generate(json_opts("run-json-protocol"), rc()),
    "JSON generate ok",
  )
  assert_true(
    report.output_format == @session.OutputFormat::PageJson,
    msg="default report records PageJson",
  )
  let mut saw_fallback = false
  for warning in report.warnings {
    if warning.contains("output format markdown fallback") {
      saw_fallback = true
    }
  }
  assert_true(!saw_fallback, msg="no fallback warning in JSON mode")
  assert_true(report.accepted_count() == 1, msg="single page accepted")
  let page = report.pages[0]
  assert_true(page.success && page.validation_ok, msg="page valid")
  assert_true(page.references_checked, msg="references machine-checked")
  assert_true(page.ir_json is Some(_), msg="IR JSON retained")
  let request = model.recorded[0]
  assert_true(
    request.schema() == Some(@document.PAGE_IR_SCHEMA),
    msg="request carries PageIr schema",
  )
  assert_true(
    request.messages()[0]
    .content()
    .contains("Output exactly one strict PageIr JSON object"),
    msg="request uses PageJson system prompt",
  )
  assert_true(
    request.messages()[1].content().contains("strict PageIr JSON only"),
    msg="user prompt states strict JSON protocol",
  )
  let state = match
    @session.generate_workspace_state(
      report,
      "model-x",
      "provider-x",
      "en",
      None,
    ) {
    Ok(s) => s
    Err(e) => abort("state build failed: " + e.message())
  }
  assert_true(
    state.prompt_version == "page-json@1+citation-render@1+structure@2",
    msg="state prompt_version records the combined protocol token including structure@2 (ADR-013/014)",
  )
  assert_true(
    state.prompt_version == @session.workspace_state_prompt_version,
    msg="state prompt_version matches the workspace state protocol constant",
  )
  assert_true(
    state.generation_policy_hash ==
    @usecases.generation_policy_hash_for(
      @session.OutputFormat::PageJson,
      "model-x",
      "provider-x",
      "en",
    ),
    msg="state policy hash uses the PageJson protocol",
  )
  session.close()
}
