// L0 tests for the task-10 additive api surface: trusted assembly factories,
// entry-zone accessors, Mermaid fence validation and BM25 index export.
//
// Offline only: every provider is constructed from trusted in-memory settings
// (no network at construction time), every run uses the spi fakes, and the
// environment variables used to exercise `--token-env` are set/unset inside the
// tests. No clock, no DNS, no socket.

// ---------------------------------------------------------------------------
// Fixtures for the additive surface
// ---------------------------------------------------------------------------

///|
fn am_net(base_url : String) -> @session.NetworkSettings {
  @session.NetworkSettings::make(base_url)
}

// ---------------------------------------------------------------------------
// ProviderKind parsing
// ---------------------------------------------------------------------------

///|
test "provider kind parse round-trips every supported spelling" {
  let names : Array[String] = [
    "openai-compatible", "anthropic", "gemini", "ollama", "azure",
  ]
  for name in names {
    match @session.ProviderKind::parse(name) {
      Ok(kind) =>
        assert_true(
          kind.to_string() == name,
          msg="round-trip " + name + " -> " + kind.to_string(),
        )
      Err(e) => abort("expected Ok for " + name + ": " + e)
    }
  }
  match @session.ProviderKind::parse("bedrock") {
    Err(message) =>
      assert_true(message.contains("bedrock"), msg="names provider")
    Ok(_) => abort("unknown provider must be rejected")
  }
}

// ---------------------------------------------------------------------------
// Model dispatcher assembly (no network at construction)
// ---------------------------------------------------------------------------

///|
test "model dispatcher builds the five providers from trusted settings" {
  let openai = match
    @session.ModelDispatcher::make(
      @session.ProviderSettings::make(
        @session.ProviderKind::OpenAiCompatible,
        "internal-doc-model",
        am_net("http://127.0.0.1:8080/v1"),
      ),
    ) {
    Ok(m) => m
    Err(e) => abort("openai assembly: " + e.message())
  }
  assert_true(
    openai.provider_name() == "openai-compatible",
    msg="provider name",
  )
  assert_true(openai.model() == "internal-doc-model", msg="model kept")
  assert_true(!openai.has_api_key(), msg="no token env -> no key")
  assert_true(
    openai.capabilities().context_window > 0,
    msg="conservative capabilities declared",
  )
  assert_true(
    openai.capabilities().max_output_tokens == 0,
    msg="ADR-022: undeclared output capability is unknown (0), not a 2048 cap",
  )
  // Anthropic allows an unauthenticated in-memory config (gateway scenario).
  match
    @session.ModelDispatcher::make(
      @session.ProviderSettings::make(
        @session.ProviderKind::Anthropic,
        "claude-x",
        am_net("http://127.0.0.1:8080"),
      ),
    ) {
    Ok(_) => ()
    Err(e) => abort("anthropic assembly: " + e.message())
  }
  // Gemini and Azure require an in-memory key; construction must fail cleanly.
  match
    @session.ModelDispatcher::make(
      @session.ProviderSettings::make(
        @session.ProviderKind::Gemini,
        "gemini-x",
        am_net("http://127.0.0.1:8080"),
      ),
    ) {
    Ok(_) => abort("gemini without a key must be rejected")
    Err(e) => assert_true(e.kind() == "InvalidInput", msg=e.kind())
  }
  match
    @session.ModelDispatcher::make(
      @session.ProviderSettings::make(
        @session.ProviderKind::Azure,
        "deployment-x",
        am_net("http://127.0.0.1:8080"),
      ).with_azure("2024-02-01", None),
    ) {
    Ok(_) => abort("azure without a key must be rejected")
    Err(e) => assert_true(e.kind() == "InvalidInput", msg=e.kind())
  }
  // Ollama is local: no key required.
  match
    @session.ModelDispatcher::make(
      @session.ProviderSettings::make(
        @session.ProviderKind::Ollama,
        "llama3",
        am_net("http://127.0.0.1:11434"),
      ),
    ) {
    Ok(m) =>
      assert_true(
        m.describe().contains("http://127.0.0.1:11434"),
        msg="log-safe describe",
      )
    Err(e) => abort("ollama assembly: " + e.message())
  }
}

///|
test "credential env is read at the assembly boundary and never rendered" {
  let token_env = "MOONWIKI_TEST_ASSEMBLY_TOKEN"
  let secret = "sk-live-secret-abcd1234"
  @env.set_env_var(token_env, secret)
  let settings = @session.ProviderSettings::make(
    @session.ProviderKind::Gemini,
    "gemini-x",
    am_net("http://127.0.0.1:8080"),
  ).with_token_env(token_env)
  let dispatcher = match @session.ModelDispatcher::make(settings) {
    Ok(m) => m
    Err(e) => {
      @env.unset_env_var(token_env)
      abort("assembly with token env: " + e.message())
    }
  }
  assert_true(dispatcher.has_api_key(), msg="token was read into memory")
  let description = dispatcher.describe()
  assert_true(
    !description.contains(secret),
    msg="describe must not echo the credential",
  )
  assert_true(
    !description.contains("sk-live"),
    msg="describe must not echo a credential prefix",
  )
  @env.unset_env_var(token_env)
  // An explicitly requested but missing variable is a configuration error.
  match
    @session.ModelDispatcher::make(
      @session.ProviderSettings::make(
        @session.ProviderKind::Gemini,
        "gemini-x",
        am_net("http://127.0.0.1:8080"),
      ).with_token_env("MOONWIKI_TEST_ASSEMBLY_MISSING_TOKEN"),
    ) {
    Ok(_) => abort("missing credential env must be rejected")
    Err(e) =>
      assert_true(
        e.message().contains("MOONWIKI_TEST_ASSEMBLY_MISSING_TOKEN"),
        msg="message names the variable, never a value: " + e.message(),
      )
  }
}

///|
test "proxy userinfo is split into memory credentials and redacted" {
  let settings = @session.ProviderSettings::make(
    @session.ProviderKind::OpenAiCompatible,
    "m",
    am_net("http://127.0.0.1:8080/v1").with_proxy(
      "http://user:s3cret@proxy.corp:3128",
    ),
  )
  let dispatcher = match @session.ModelDispatcher::make(settings) {
    Ok(m) => m
    Err(e) => abort("proxy assembly: " + e.message())
  }
  let description = dispatcher.describe()
  assert_true(description.contains("proxy=on"), msg="proxy configured")
  assert_true(
    description.contains("proxy_auth=memory"),
    msg="proxy credentials kept in memory",
  )
  assert_true(!description.contains("s3cret"), msg="password never rendered")
  assert_true(!description.contains("user:"), msg="userinfo never rendered")
}

///|
test "git access selects offline local / system-remote wiring" {
  let local_source = must_spi(
    @spi.Source::make_local("/tmp/repo", ""),
    "local source",
  )
  match
    @session.make_git_access(local_source, @session.RemoteSettings::none()) {
    Ok(_) => ()
    Err(e) => abort("local git access: " + e.message())
  }
  let remote = must_spi(
    @spi.Source::make_git(
      "https://example.invalid/owner/repo.git",
      None,
      None,
      None,
      "",
    ),
    "remote source",
  )
  match @session.make_git_access(remote, @session.RemoteSettings::none()) {
    Ok(_) => ()
    Err(e) => abort("remote git access: " + e.message())
  }
  // A configured credential env is read at assembly; a missing one is an error.
  let token_env = "MOONWIKI_TEST_GIT_TOKEN"
  @env.set_env_var(token_env, "ghp_test_token_1234")
  match
    @session.make_git_access(
      remote,
      @session.RemoteSettings::none().with_token_env(token_env),
    ) {
    Ok(_) => ()
    Err(e) => abort("remote git access with token: " + e.message())
  }
  @env.unset_env_var(token_env)
  match
    @session.make_git_access(
      remote,
      @session.RemoteSettings::none().with_token_env(
        "MOONWIKI_TEST_GIT_MISSING_TOKEN",
      ),
    ) {
    Ok(_) => abort("missing git token env must be rejected")
    Err(e) => assert_true(e.kind() == "InvalidInput", msg=e.kind())
  }
}

// ---------------------------------------------------------------------------
// SessionConfig additive extension
// ---------------------------------------------------------------------------

///|
test "session config keeps the 3-arg default and records trusted network additively" {
  let base = @session.SessionConfig::make("model-x", "openai-compatible", "en")
  assert_true(base.model_name == "model-x", msg="model kept")
  assert_true(base.base_url == None, msg="base_url defaults to none")
  assert_true(base.token_env == None, msg="token_env defaults to none")
  let extended = base.with_network(
    Some("http://127.0.0.1:8080/v1"),
    Some("MOONWIKI_API_KEY"),
  )
  assert_true(
    extended.base_url == Some("http://127.0.0.1:8080/v1"),
    msg="base_url recorded",
  )
  assert_true(
    extended.token_env == Some("MOONWIKI_API_KEY"),
    msg="token env NAME recorded (never a value)",
  )
  // The default assembly still opens with the unchanged 3-arg form.
  let session = @session.Session::open_default("m", "p", "en")
  assert_true(session.config().base_url == None, msg="open_default is offline")
  session.close()
}

// ---------------------------------------------------------------------------
// Mermaid fences + credential masking
// ---------------------------------------------------------------------------

///|
test "mermaid fence validation accepts supported diagrams only" {
  let good = "# Title\n\n```mermaid\nflowchart TD\n  A --> B\n```\n"
  assert_true(
    @session.mermaid_fence_errors(good).length() == 0,
    msg="valid flowchart accepted",
  )
  let sequence = "```mermaid\nsequenceDiagram\n  A->>B: hi\n```"
  assert_true(
    @session.mermaid_fence_errors(sequence).length() == 0,
    msg="valid sequence accepted",
  )
  let unsupported = "```mermaid\npie\n  \"a\": 1\n```"
  assert_true(
    @session.mermaid_fence_errors(unsupported).length() == 1,
    msg="unsupported diagram kind rejected",
  )
  let unterminated = "# t\n\n```mermaid\nflowchart TD\n  A --> B\n"
  assert_true(
    @session.mermaid_fence_errors(unterminated).length() == 1,
    msg="unterminated fence rejected",
  )
}

///|
test "mask_secret keeps only the last four characters" {
  assert_true(
    @session.mask_secret("sk-12345678") == "***5678",
    msg="tail visible",
  )
  assert_true(@session.mask_secret("abc") == "***", msg="short secret hidden")
  assert_true(
    !@session.mask_secret("sk-12345678").contains("sk-1234"),
    msg="prefix never visible",
  )
}

// ---------------------------------------------------------------------------
// Option mutators
// ---------------------------------------------------------------------------

///|
test "with_scope / with_source_links convert primitives and reject bad input" {
  let source = must_spi(@spi.Source::make_local("/tmp/repo", ""), "source")
  let policy = must_spi(
    @spi.InventoryPolicy::make([], [], 100, 1_000_000),
    "policy",
  )
  let base = @session.GenerateOptions::default(
    "run-opts", source, policy, "m", "openai-compatible", "en", "1970-01-01T00:00:00Z",
  )
  let auto = match @session.with_scope(base, "auto") {
    Ok(o) => o
    Err(e) => abort("auto scope: " + e.message())
  }
  assert_true(auto.run_id == "run-opts", msg="options preserved")
  match @session.with_scope(base, "packages:packages/a,packages/b") {
    Ok(_) => ()
    Err(e) => abort("packages scope: " + e.message())
  }
  match @session.with_scope(base, "frobnicate") {
    Err(@session.SessionError::InvalidInput(_)) => ()
    Ok(_) => abort("bad scope must be rejected")
    Err(other) => abort("expected InvalidInput, got " + other.kind())
  }
  match @session.with_source_links(base, "none", None, None) {
    Ok(_) => ()
    Err(e) => abort("none links: " + e.message())
  }
  match @session.with_source_links(base, "remote", None, None) {
    Err(@session.SessionError::InvalidInput(_)) => ()
    Ok(_) => abort("remote links without commit must be rejected")
    Err(other) => abort("expected InvalidInput, got " + other.kind())
  }
}

// ---------------------------------------------------------------------------
// Report accessors + artifact data
// ---------------------------------------------------------------------------

///|
test "generate report exposes plan order and the contract report.json blob" {
  let (session, model) = fake_session()
  let report = must(
    session.generate(base_opts("run-accessors"), rc()),
    "generate",
  )
  assert_true(model.recorded_count() >= 1, msg="pages were generated")
  let order = @session.plan_page_ids(report)
  assert_true(order.length() >= 1, msg="plan order is non-empty")
  assert_true(
    @session.generate_snapshot_commit(report) == None,
    msg="local directory has no fabricated commit",
  )
  match @session.report_json(report) {
    Some(json) => {
      assert_true(json.contains("\"schema_version\""), msg="contract schema")
      assert_true(json.contains("\"pages\""), msg="page report present")
      assert_true(
        json.contains("\"partial\":false"),
        msg="partial flag present",
      )
    }
    None => abort("a full generate must produce a report")
  }
  let dry = must(
    session.generate(with_dry_run(base_opts("run-accessors-dry")), rc()),
    "dry generate",
  )
  assert_true(@session.report_json(dry) == None, msg="dry run has no report")
  session.close()
}

// ---------------------------------------------------------------------------
// BM25 index export
// ---------------------------------------------------------------------------

///|
test "export_index materializes complete BM25 chunk records and manifest" {
  let (session, _model) = fake_session()
  let options = index_opts("run-export")
  let exported = must(session.export_index(options, rc()), "export index")
  session.close()
  assert_true(exported.chunk_count > 0, msg="chunks exported")
  assert_true(exported.files_eligible > 0, msg="eligible files counted")
  assert_true(!exported.partial, msg="clean fake snapshot is complete")
  // Every product-spec 8.4 field is present on every line.
  let mut lines = 0
  for raw in exported.chunks_jsonl.split("\n") {
    let line = raw.trim().to_owned()
    if line.length() == 0 {
      continue
    }
    lines = lines + 1
    let needed : Array[String] = [
      "\"schema_version\":1", "\"id\":", "\"path\":", "\"start_line\":", "\"end_line\":",
      "\"language\":", "\"kind\":", "\"heading_path\":", "\"content_hash\":", "\"text\":",
    ]
    for field in needed {
      assert_true(line.contains(field), msg="chunk line missing " + field)
    }
  }
  assert_true(
    lines == exported.chunk_count.to_int(),
    msg="one JSONL line per chunk",
  )
  assert_true(
    exported.manifest_json.contains("\"schema_version\":1"),
    msg="manifest schema",
  )
  assert_true(
    exported.manifest_json.contains("\"index_mode\":\"bm25\""),
    msg="index mode is bm25",
  )
  assert_true(
    exported.manifest_json.contains("\"complete\":true"),
    msg="manifest completion flag",
  )
  assert_true(
    !exported.manifest_json.contains("embedding_model\":\""),
    msg="no embedding model is claimed for BM25",
  )
}

///|
/// ADR-020: the export carries the prebuilt BM25 store files (deterministic,
/// parseable back to the same chunk count) and records the additive
/// `bm25_index` summary in `manifest.json`.
test "export_index emits deterministic bm25 store files recorded in manifest" {
  let (session, _model) = fake_session()
  let first = must(
    session.export_index(index_opts("run-bm25-a"), rc()),
    "export index a",
  )
  let second = must(
    session.export_index(index_opts("run-bm25-b"), rc()),
    "export index b",
  )
  session.close()
  assert_eq(first.bm25_files.length(), 3)
  assert_eq(first.bm25_files[0].0, "bm25/manifest.json")
  assert_eq(first.bm25_files[1].0, "bm25/docs.jsonl")
  assert_eq(first.bm25_files[2].0, "bm25/postings.jsonl")
  let mut i = 0
  while i < 3 {
    assert_eq(first.bm25_files[i].0, second.bm25_files[i].0)
    assert_eq(first.bm25_files[i].1, second.bm25_files[i].1)
    i = i + 1
  }
  assert_true(
    first.manifest_json.contains(
      "\"bm25_index\":{\"format_version\":1,\"chunk_count\":" +
      first.chunk_count.to_string(),
    ),
    msg="manifest records bm25_index summary: " + first.manifest_json,
  )
  assert_true(
    first.manifest_json.contains(
      "\"files\":[\"bm25/manifest.json\",\"bm25/docs.jsonl\",\"bm25/postings.jsonl\"],\"complete\":true}",
    ),
    msg="manifest records bm25 store files",
  )
  let parsed = match @retrieval.parse_bm25_index(first.bm25_files) {
    Ok(index) => index
    Err(e) => abort("exported bm25 files must parse: " + e.message())
  }
  assert_eq(parsed.length(), first.chunk_count)
  // Both exports carry identical store bytes even with different run ids.
  assert_true(
    first.bm25_files[0].1 == second.bm25_files[0].1 &&
    first.bm25_files[1].1 == second.bm25_files[1].1 &&
    first.bm25_files[2].1 == second.bm25_files[2].1,
    msg="bm25 files are deterministic",
  )
}

///|
/// Byte-level guard for the linear JSONL serializer: quotes, backslashes, C0
/// control characters, CJK and non-BMP text must escape exactly as the
/// previous `String`-concatenation implementation did.
test "export_index escapes chunk text like the reference serializer" {
  let tricky = "q\" b\\ t\t c\u{1} nul\u{0} 中文😀"
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "docs/tricky.md",
      content: @encoding/utf8.encode(tricky).to_array(),
    },
  ]
  let git = must_spi(@spi.FakeGitAccess::make(files, None, None), "fake git")
  let model = @spi.RecordingModelProvider::make(model_caps(), [])
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let cfg = @session.SessionConfig::make("model-x", "provider-x", "en")
  let session = @session.Session::open(cfg, git, model, embedding)
  let exported = must(
    session.export_index(index_opts("run-escape"), rc()),
    "export index",
  )
  session.close()
  assert_true(exported.chunk_count == 1, msg="one chunk for one file")
  // Quote -> \", backslash -> \\, tab -> \u0009, 0x01 -> \u0001, NUL ->
  // \u0000; CJK and the surrogate pair are copied verbatim.
  let expected = "\"text\":\"q\\\" b\\\\ t\\u0009 c\\u0001 nul\\u0000 中文😀\""
  let line = exported.chunks_jsonl.trim().to_owned()
  assert_true(line.contains(expected), msg="escaped text field: " + line)
  assert_true(
    exported.chunks_jsonl.split("\n").collect().length() == 2,
    msg="exactly one LF-terminated JSONL line",
  )
}

// ---------------------------------------------------------------------------
// Sleeper injection reaches the retry loop
// ---------------------------------------------------------------------------

///|
/// A model provider that fails the first attempt with a retryable provider
/// failure and then succeeds; used to prove the facade passes the injected
/// sleeper into the retry loop.
struct AmRetryProbe {
  calls : Array[Int32]
}

///|
pub impl @spi.ModelProvider for AmRetryProbe with fn capabilities(
  self : AmRetryProbe,
) -> @spi.ModelCapabilities {
  let _ = self
  model_caps()
}

///|
pub impl @spi.ModelProvider for AmRetryProbe with fn[T : @spi.CancellationToken] complete(
  self : AmRetryProbe,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  self.calls[0] = self.calls[0] + 1
  if self.calls[0] == 1 {
    Err(@spi.SpiError::Provider("retryable_rate_limit|429|0|slow down"))
  } else {
    // A publishable page under ADR-010 must be PageJson; adapt the legacy
    // body against the request evidence so the retried page validates.
    Ok(model_resp(lj_compat_body(request, "# Page\n\nbody")))
  }
}

///|
test "session sleeper is injected into the provider retry loop" {
  let git = must_spi(@spi.FakeGitAccess::default(), "fake git")
  let provider = AmRetryProbe::{ calls: [0], }
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let session = @session.Session::open(
    @session.SessionConfig::make("m", "p", "en"),
    git,
    provider,
    embedding,
  )
  let sleeps : Array[Int64] = []
  let sleeper = fn(delay_ms : Int64) { sleeps.push(delay_ms) }
  let session = session.with_sleeper(sleeper)
  let report = must(session.generate(base_opts("run-retry"), rc()), "retry run")
  session.close()
  assert_true(provider.calls[0] >= 2, msg="provider was retried")
  assert_true(sleeps.length() >= 1, msg="injected sleeper was used")
  assert_true(report.pages.length() >= 1, msg="page produced after retry")
}

///|
test "ADR-022 with_max_output_tokens declares a trusted provider capability" {
  let settings = @session.ProviderSettings::make(
    @session.ProviderKind::OpenAiCompatible,
    "model-x",
    am_net("http://127.0.0.1:8080/v1"),
  ).with_max_output_tokens(8_192)
  let dispatcher = match @session.ModelDispatcher::make(settings) {
    Ok(m) => m
    Err(e) => abort("assembly with output capability: " + e.message())
  }
  assert_true(
    dispatcher.capabilities().max_output_tokens == 8_192,
    msg="declared output capability is exposed by the dispatcher",
  )
  assert_true(
    dispatcher.capabilities().context_window > 0,
    msg="other conservative capabilities remain present",
  )
}
