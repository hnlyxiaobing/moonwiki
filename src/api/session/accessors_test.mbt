// Blackbox L0 tests for the M4 entry-zone accessors (api:session@v2 additive).

///|
test "with_package_filters composes force include/exclude onto each scope" {
  let source = must_spi(@spi.Source::make_local("/tmp/repo", ""), "source")
  let policy = must_spi(
    @spi.InventoryPolicy::make([], [], 100, 1_000_000),
    "policy",
  )
  let base = @session.GenerateOptions::default(
    "run-filters", source, policy, "m", "p", "en", "1970-01-01T00:00:00Z",
  )
  // Auto + filters -> Filtered([], includes, excludes).
  let auto = @session.with_package_filters(base, ["apps/web"], ["pkg-old"])
  match auto.scope {
    @plan.ScopePolicy::Filtered(b, inc, exc) => {
      assert_true(b.length() == 0, msg="auto base stays empty")
      assert_true(inc.length() == 1 && inc[0] == "apps/web", msg="include")
      assert_true(exc.length() == 1 && exc[0] == "pkg-old", msg="exclude")
    }
    _ => abort("expected Filtered")
  }
  // IncludeList keeps its base.
  let included = match @session.with_scope(base, "packages:packages/**") {
    Ok(o) => o
    Err(e) => abort("scope: " + e.message())
  }
  let merged = @session.with_package_filters(included, [], ["packages/legacy"])
  match merged.scope {
    @plan.ScopePolicy::Filtered(b, _, exc) => {
      assert_true(b.length() == 1 && b[0] == "packages/**", msg="base kept")
      assert_true(
        exc.length() == 1 && exc[0] == "packages/legacy",
        msg="exclude appended",
      )
    }
    _ => abort("expected Filtered from IncludeList")
  }
  // No filters is a no-op.
  let same = @session.with_package_filters(base, [], [])
  match same.scope {
    @plan.ScopePolicy::Auto => ()
    _ => abort("empty filters must not change the policy")
  }
}

///|
test "with_max_pages records the requested cap" {
  let source = must_spi(@spi.Source::make_local("/tmp/repo", ""), "source")
  let policy = must_spi(
    @spi.InventoryPolicy::make([], [], 100, 1_000_000),
    "policy",
  )
  let base = @session.GenerateOptions::default(
    "run-cap", source, policy, "m", "p", "en", "1970-01-01T00:00:00Z",
  )
  assert_true(base.max_pages == 0, msg="default is auto")
  let capped = @session.with_max_pages(base, 12)
  assert_true(capped.max_pages == 12, msg="cap recorded")
  assert_true(capped.run_id == "run-cap", msg="other options preserved")
}

///|
test "scope degradation warning is explicit for changed and none otherwise" {
  match @session.scope_degradation_warning("changed") {
    Some(text) =>
      assert_true(
        text.contains("degraded to 'auto'"),
        msg="warning names the degradation",
      )
    None => abort("changed must warn")
  }
  assert_true(
    @session.scope_degradation_warning("auto") == None,
    msg="auto does not warn",
  )
  assert_true(
    @session.scope_degradation_warning("packages:pkg-a") == None,
    msg="packages does not warn",
  )
}

///|
test "scope all requires the explicit allow-large-repo opt in" {
  match @session.scope_all_requires_allow_large("all", false) {
    Some(text) =>
      assert_true(
        text.contains("--allow-large-repo"),
        msg="error names the required flag",
      )
    None => abort("all without the flag must be rejected")
  }
  assert_true(
    @session.scope_all_requires_allow_large("all", true) == None,
    msg="all with the flag is accepted",
  )
  assert_true(
    @session.scope_all_requires_allow_large("auto", false) == None,
    msg="auto needs no flag",
  )
}

///|
test "repository-limit errors classify as exit code 4 candidates" {
  // Drive the real inventory pipeline into its file-count limit; the wrapped
  // error must be recognised as a repo-limit rejection. The error constructors
  // are read-only outside core, so this goes through the public pipeline.
  let (session, _) = fake_session()
  let source = must_spi(@spi.Source::make_local("/tmp/repo", ""), "source")
  let tight = must_spi(
    @spi.InventoryPolicy::make([], [], 1, 1_000_000),
    "policy",
  )
  let opts = @session.GenerateOptions::default(
    "run-limit", source, tight, "model-x", "provider-x", "en", "1970-01-01T00:00:00Z",
  )
  match session.generate(opts, rc()) {
    Err(@session.SessionError::UseCase(u)) =>
      assert_true(
        @session.usecase_error_is_repo_limit(u),
        msg="file-count overflow is a repo limit (exit 4)",
      )
    Err(other) => abort("expected a use-case error, got " + other.kind())
    Ok(_) => abort("a one-file repo limit must reject the run")
  }
  // A plain input error is not a repo limit (stays exit 2).
  assert_true(
    @session.usecase_error_is_repo_limit(
      @usecases.UseCaseError::InvalidInput("bad"),
    ) ==
    false,
    msg="input errors are not repo limits",
  )
}

///|
test "coverage artifacts render deterministically from one report" {
  let (session, _) = fake_session()
  let opts = base_opts("run-coverage-artifacts")
  let report = must(session.generate(opts, rc()), "generate")
  let artifacts = match @session.coverage_artifacts(opts, report) {
    Ok(a) => a
    Err(e) => abort("coverage artifacts: " + e.message())
  }
  let json1 = @session.coverage_artifacts_json(artifacts)
  let markdown = @session.coverage_artifacts_markdown(artifacts)
  let scope_json = @session.coverage_artifacts_scope_json(artifacts)
  assert_true(
    json1.contains("\"schema_version\":1"),
    msg="coverage.json carries the schema version",
  )
  assert_true(json1.contains("\"eligible\":"), msg="coverage.json counts")
  assert_true(markdown.contains("# Coverage"), msg="coverage.md has the title")
  assert_true(
    markdown.contains("## Scope"),
    msg="coverage.md renders the scope explanation",
  )
  assert_true(
    scope_json.contains("\"selected_packages\":"),
    msg="scope.json lists selected packages",
  )
  assert_true(
    scope_json.contains("\"deep_packages\":"),
    msg="scope.json lists deep packages",
  )
  // Byte-identical on a second render from the same report (no timestamps).
  let again = match @session.coverage_artifacts(opts, report) {
    Ok(a) => a
    Err(e) => abort("second render: " + e.message())
  }
  assert_true(
    @session.coverage_artifacts_json(again) == json1,
    msg="coverage.json is deterministic",
  )
  assert_true(
    @session.coverage_artifacts_markdown(again) == markdown,
    msg="coverage.md is deterministic",
  )
  assert_true(
    @session.coverage_artifacts_scope_json(again) == scope_json,
    msg="scope.json is deterministic",
  )
}

///|
test "scope artifacts explain skipped fixture manifests" {
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "moon.mod.json",
      content: @encoding/utf8.encode(
        "{\"name\": \"scope-demo\", \"version\": \"0.1.0\"}\n",
      ).to_array(),
    },
    @spi.FakeFile::{
      path: "README.md",
      content: @encoding/utf8.encode("# Demo\n\nBody.\n").to_array(),
    },
    @spi.FakeFile::{
      path: "scripts/testdata/audit_deps/package.json",
      content: @encoding/utf8.encode("{}\n").to_array(),
    },
  ]
  let git = must_spi(@spi.FakeGitAccess::make(files, None, None), "fake git")
  let model = LjCompatModel::make(
    @spi.RecordingModelProvider::make(model_caps(), [
      model_resp("# Overview\n\nbody"),
    ]),
  )
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let cfg = @session.SessionConfig::make("model-x", "provider-x", "en")
  let session = @session.Session::open(cfg, git, model, embedding)
  let opts = base_opts("run-skipped-fixture-scope")
  let report = must(session.generate(opts, rc()), "generate ok")
  let artifacts = match @session.coverage_artifacts(opts, report) {
    Ok(a) => a
    Err(e) => abort("coverage artifacts: " + e.message())
  }
  let scope_json = @session.coverage_artifacts_scope_json(artifacts)
  assert_true(
    scope_json.contains(
      "\"excluded_packages\":[{\"package\":\"scripts/testdata/audit_deps\",\"reason\":\"test/fixture/archive directory excluded from package recognition\"}]",
    ),
    msg="scope.json records the skipped fixture manifest with reason: " +
      scope_json,
  )
  session.close()
}

///|
test "with_output_format accepts json, rejects markdown and unknown (ADR-010 §B)" {
  let source = must_spi(@spi.Source::make_local("/tmp/repo", ""), "source")
  let policy = must_spi(
    @spi.InventoryPolicy::make([], [], 100, 1_000_000),
    "policy",
  )
  let base = @session.GenerateOptions::default(
    "run-format", source, policy, "m", "p", "en", "1970-01-01T00:00:00Z",
  )
  assert_true(
    base.output_format == @session.OutputFormat::PageJson,
    msg="default is PageJson",
  )
  let json = match @session.with_output_format(base, "json") {
    Ok(o) => o
    Err(e) => abort("json: " + e.message())
  }
  assert_true(
    json.output_format == @session.OutputFormat::PageJson,
    msg="json parses to PageJson",
  )
  assert_true(
    json.run_id == base.run_id && json.generated_at == base.generated_at,
    msg="other options preserved",
  )
  // ADR-010 §B: Markdown is retired as an independent output protocol; the
  // lexical parser still recognizes it for source/old-state compatibility, but
  // the policy accessor rejects it before any model call or artifact write.
  match @session.with_output_format(base, "markdown") {
    Err(@session.SessionError::InvalidInput(msg)) => {
      assert_true(
        msg.contains("Markdown 仅作为 PageJson 的渲染产物存在"),
        msg="markdown rejection explains the retirement: " + msg,
      )
      assert_true(
        msg.contains("--output-format json"),
        msg="markdown rejection names the default json protocol: " + msg,
      )
    }
    Ok(_) => abort("markdown must be rejected as an output protocol")
    Err(other) => abort("expected InvalidInput, got " + other.kind())
  }
  // Compatibility surface: the enum, parser and historical token stay readable
  // so old state can still be recognized; the current token is the combined
  // page-json + citation-render protocol.
  match @document.OutputFormat::parse("markdown") {
    Ok(@document.OutputFormat::Markdown) => ()
    Ok(_) => abort("lexical markdown parse must yield Markdown")
    Err(e) => abort("lexical markdown parse failed: " + e.message())
  }
  assert_true(
    @session.OutputFormat::Markdown.protocol_version() == "markdown-fallback@1",
    msg="historical markdown token preserved for old-state recognition",
  )
  // ADR-013/ADR-014: protocol includes structure@2; the previous combined token
  // is historical.
  assert_true(
    @session.OutputFormat::PageJson.protocol_version() ==
    "page-json@1+citation-render@1+structure@2",
    msg="PageJson protocol combines schema, citation-render contract and structure@2",
  )
  assert_true(
    @session.OutputFormat::PageJson.protocol_version() !=
    "page-json@1+citation-render@1",
    msg="previous combined token is historical, not current",
  )
  assert_true(
    @session.workspace_state_prompt_version ==
    @session.OutputFormat::PageJson.protocol_version(),
    msg="state protocol is the PageJson protocol",
  )
  match @session.with_output_format(base, "yaml") {
    Err(@session.SessionError::InvalidInput(msg)) =>
      assert_true(
        msg.contains("output format must be json or markdown"),
        msg="rejection names allowed formats: " + msg,
      )
    Ok(_) => abort("unknown format must be rejected")
    Err(other) => abort("expected InvalidInput, got " + other.kind())
  }
}

///|
test "page_contract_errors exposes the additive architecture system-diagram code" {
  // ADR-008 C2 / ADR-014: contract_missing_system_diagram is part of the
  // page-contract family exposed by the additive session accessor.
  let ir_json = "{\"schema_version\":1,\"page_id\":\"architecture/demo\"," +
    "\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"heading\",\"level\":1,\"text\":\"Architecture\"}," +
    "{\"type\":\"toc\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"架构概览\"}," +
    "{\"type\":\"paragraph\",\"text\":\"overview\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"组件边界\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"依赖方向\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"关键流程\"}" +
    "]}"
  let errors = @session.page_contract_errors(
    "architecture/demo/architecture.md",
    "",
    ir_json,
    [],
  )
  let mut found = false
  for detail in errors {
    if detail.contains("anchored section 架构概览") {
      found = true
    }
  }
  assert_true(
    found,
    msg="page_contract_errors reports the missing anchored system diagram",
  )
}

///|
test "relative_citation_hrefs returns deduped default relative links" {
  let path_a = match @model.RepoPath::parse("src/a.mbt") {
    Ok(p) => p
    Err(e) => abort("path: " + e.message())
  }
  let path_b = match @model.RepoPath::parse("src/b.mbt") {
    Ok(p) => p
    Err(e) => abort("path: " + e.message())
  }
  let ev_a = match @model.Evidence::make("ev_a", path_a, 1, 2, "h-a", "ex") {
    Ok(e) => e
    Err(e) => abort("evidence: " + e.message())
  }
  let ev_a_dup = match
    @model.Evidence::make("ev_a2", path_a, 1, 2, "h-a", "ex") {
    Ok(e) => e
    Err(e) => abort("evidence: " + e.message())
  }
  let ev_b = match @model.Evidence::make("ev_b", path_b, 3, 4, "h-b", "ex") {
    Ok(e) => e
    Err(e) => abort("evidence: " + e.message())
  }
  let hrefs = @session.relative_citation_hrefs([ev_a, ev_a_dup, ev_b])
  assert_true(
    hrefs.length() == 2,
    msg="hrefs deduped: " + hrefs.length().to_string(),
  )
  assert_true(hrefs[0] == "../src/a.mbt#L1-L2", msg=hrefs[0])
  assert_true(hrefs[1] == "../src/b.mbt#L3-L4", msg=hrefs[1])
  let deep = @session.relative_citation_hrefs_at_depth([ev_b], 4)
  assert_true(deep.length() == 1, msg="depth hrefs deduped")
  assert_true(
    deep[0] == "../../../../src/b.mbt#L3-L4",
    msg="depth-aware prefix: " + deep[0],
  )
}

///|
test "ADR-017 citation gate code category and ratio parser" {
  assert_true(
    @session.citation_gate_code_category("citation_source_ratio_low") ==
    "citation",
    msg="citation_source_ratio_low is classified as citation",
  )
  assert_true(
    @session.citation_gate_code_category("other") == "",
    msg="unrelated code has no citation category",
  )
  assert_true(@session.parse_citation_ratio_bps("0.6") == Some(6000))
  assert_true(@session.parse_citation_ratio_bps("0.8") == Some(8000))
  assert_true(@session.parse_citation_ratio_bps("0") == Some(0))
  assert_true(@session.parse_citation_ratio_bps("1") == Some(10_000))
  assert_true(@session.parse_citation_ratio_bps("1.0") == Some(10_000))
  assert_true(@session.parse_citation_ratio_bps("1.5") == None)
  assert_true(@session.parse_citation_ratio_bps("-0.1") == None)
  assert_true(@session.parse_citation_ratio_bps("abc") == None)
  assert_true(@session.parse_citation_ratio_bps("") == None)
}

///|
test "documentation signal page under tests is not also listed as excluded" {
  // Regression: `tests/go.mod` (like etcd) is skipped by package recognition
  // and therefore listed in `skipped_package_manifests`, while the Testing
  // documentation signal creates a page whose package_root is `tests`. The
  // scope manifest must keep selected and excluded disjoint instead of failing
  // with "package both selected and excluded: tests".
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "moon.mod.json",
      content: @encoding/utf8.encode(
        "{\"name\": \"scope-demo\", \"version\": \"0.1.0\"}\n",
      ).to_array(),
    },
    @spi.FakeFile::{
      path: "README.md",
      content: @encoding/utf8.encode("# Demo\n\nBody.\n").to_array(),
    },
    @spi.FakeFile::{
      path: "tests/package.json",
      content: @encoding/utf8.encode("{}\n").to_array(),
    },
    @spi.FakeFile::{
      path: "fixtures/demo/package.json",
      content: @encoding/utf8.encode("{}\n").to_array(),
    },
  ]
  let git = must_spi(@spi.FakeGitAccess::make(files, None, None), "fake git")
  let model = LjCompatModel::make(
    @spi.RecordingModelProvider::make(model_caps(), [
      model_resp("# Overview\n\nbody"),
      model_resp("# Testing\n\nbody"),
      model_resp("# Extra\n\nbody"),
    ]),
  )
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let cfg = @session.SessionConfig::make("model-x", "provider-x", "en")
  let session = @session.Session::open(cfg, git, model, embedding)
  let opts = base_opts("run-tests-signal-scope")
  let report = must(session.generate(opts, rc()), "generate ok")
  let artifacts = match @session.coverage_artifacts(opts, report) {
    Ok(a) => a
    Err(e) => abort("coverage artifacts: " + e.message())
  }
  let scope_json = @session.coverage_artifacts_scope_json(artifacts)
  assert_true(
    scope_json.contains("\"selected_packages\":[\".\",\"tests\"]"),
    msg="tests signal page is selected: " + scope_json,
  )
  assert_true(
    !scope_json.contains("\"package\":\"tests\",\"reason\""),
    msg="tests is not also listed as excluded: " + scope_json,
  )
  assert_true(
    scope_json.contains(
      "{\"package\":\"fixtures/demo\",\"reason\":\"test/fixture/archive directory excluded from package recognition\"}",
    ),
    msg="skipped fixture manifest is still excluded: " + scope_json,
  )
  session.close()
}
