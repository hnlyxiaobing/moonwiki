// ADR-017 source-citation-ratio gate tests for app:usecases.
//
// Pure helper tests plus end-to-end generate / update / update_incremental
// coverage over a dedicated deterministic fixture.
//
// ADR-014 C2: the Module page now receives the system-injected file diagram
// whose evidence ids are real first-line chunks of the page scope, so those
// citations also count in the ADR-017 source-ratio metrics. The fixture is
// 6 source files under `pkg/src/` and 4 documentation files under `pkg/docs/`:
// all 10 chunkable files are cited once by claims and the system diagram
// repeats the same 10 files (6 source + 4 non-source), so the aggregate gate
// still sees exactly 12/20 = 6000 bps (denominator 20 >= 10, not waived).
// Claimed page text never contains paths or line numbers; the renderer injects
// citations.

///|
fn cg_file(path : String, content : String) -> @spi.FakeFile {
  @spi.FakeFile::{ path, content: @encoding/utf8.encode(content).to_array(), }
}

///|
fn cg_fixture_files() -> Array[@spi.FakeFile] {
  let files : Array[@spi.FakeFile] = [
    // ADR-019 C0 fixture migration: FakeGitAccess entries with an empty
    // language are no longer dropped, so an empty manifest file keeps it
    // unchunked (explicit `empty-text` skip) and preserves the fixture's exact
    // 12/20 = 6000 bps ratio designed to test the threshold boundary.
    cg_file("pkg/moon.mod", ""),
  ]
  let mut i = 1
  while i <= 6 {
    let n = i.to_string()
    files.push(
      cg_file(
        "pkg/src/cg_src_" + n + ".mbt",
        "pub fn cg_src_" + n + "() -> Int { " + n + " }\n",
      ),
    )
    i = i + 1
  }
  i = 1
  while i <= 4 {
    let n = i.to_string()
    files.push(
      cg_file(
        "pkg/docs/doc_" + n + ".md",
        "# Doc " + n + "\n\nOffline documentation section " + n + ".\n",
      ),
    )
    i = i + 1
  }
  files
}

///|
fn cg_fixture_git() -> @spi.FakeGitAccess {
  match @spi.FakeGitAccess::make(cg_fixture_files(), None, None) {
    Ok(g) => g
    Err(e) => abort("gate fixture git: " + e.message())
  }
}

///|
fn cg_caps() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 100000,
    max_output_tokens: 10000,
    context_window: 100000,
    supports_tools: false,
    supports_structured_output: false,
  }
}

///|
fn cg_emb_caps() -> @spi.EmbeddingCapabilities {
  @spi.EmbeddingCapabilities::{
    max_batch_size: 64,
    max_dimensions: 1024,
    supports_normalization: true,
  }
}

///|
fn cg_options(run_id : String) -> @usecases.GenerateOptions {
  let source = match
    @spi.Source::make_local("/fixture/citation_gate/repo", "") {
    Ok(s) => s
    Err(e) => abort("gate fixture source: " + e.message())
  }
  let policy = match @spi.InventoryPolicy::make([], [], 1000, 10_000_000) {
    Ok(p) => p
    Err(e) => abort("gate fixture policy: " + e.message())
  }
  @usecases.GenerateOptions::default(
    run_id, source, policy, "model-x", "provider-x", "en", "2026-01-01T00:00:00Z",
  )
}

///|
/// Collect distinct evidence ids offered for every `pkg/` path in the rendered
/// user prompt, in first-seen order (manifest included; ADR-014 C2 fixture).
fn cg_claim_ids(user : String) -> Array[String] {
  let out : Array[String] = []
  for raw in user.split("\n") {
    let line = raw.to_owned()
    if !line.has_prefix("<<<MOONWIKI_UNTRUSTED_EVIDENCE id=") {
      continue
    }
    let mut id = ""
    let mut path = ""
    for part in line.split(" ") {
      let token = part.to_owned()
      if token.has_prefix("id=") {
        id = token[3:token.length()].to_owned()
      } else if token.has_prefix("path=") {
        path = token[5:token.length()].to_owned()
      }
    }
    if id.length() == 0 {
      continue
    }
    if !path.has_prefix("pkg/") {
      continue
    }
    let mut seen = false
    for existing in out {
      if existing == id {
        seen = true
        break
      }
    }
    if !seen {
      out.push(id)
    }
  }
  out
}

///|
fn cg_pad() -> String {
  let buf = StringBuilder()
  let mut i = 0
  while i < 3000 {
    buf.write_char('x')
    i = i + 1
  }
  buf.to_string()
}

///|
/// Every required section of every DocKind (the planner may classify the
/// fixture package as Module, Architecture, etc.), so the contract passes for
/// whichever kind is chosen.
fn cg_all_sections() -> Array[String] {
  [
    "项目概览", "核心组件", "快速开始", "架构概览", "组件边界",
    "依赖方向", "关键流程", "定位与职责", "组成模块", "依赖关系",
    "文件与符号", "依赖与被依赖", "常见改动点", "排障", "流程概述",
    "参与组件", "执行步骤", "接口概览", "公开类型", "公开函数",
    "配置项", "默认值", "安全约束", "构建", "运行", "测试分层",
    "运行方式", "质量门禁", "术语表", "常见问题", "覆盖率概览",
    "未覆盖文件", "目录",
  ]
}

///|
fn cg_page_json(user : String) -> String {
  let ids = cg_claim_ids(user)
  let pad = cg_pad()
  let buf = StringBuilder()
  buf.write_string(
    "{\"schema_version\":1,\"page_id\":\"pkg\",\"confidence\":\"high\",\"blocks\":[",
  )
  buf.write_string("{\"type\":\"heading\",\"level\":1,\"text\":\"Module\"},")
  buf.write_string("{\"type\":\"toc\"}")
  let mut i = 0
  while i < ids.length() {
    buf.write_string(
      ",{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"Fact " +
      i.to_string() +
      ".\",\"evidence_ids\":[\"" +
      ids[i] +
      "\"]}",
    )
    i = i + 1
  }
  let sections = cg_all_sections()
  let mut si = 0
  while si < sections.length() {
    buf.write_string(
      ",{\"type\":\"heading\",\"level\":2,\"text\":\"" +
      sections[si] +
      "\"},{\"type\":\"paragraph\",\"text\":\"" +
      pad +
      "\"}",
    )
    si = si + 1
  }
  buf.write_string("]}")
  buf.to_string()
}

///|
struct CgJsonModel {
  caps : @spi.ModelCapabilities
}

///|
fn CgJsonModel::make() -> CgJsonModel {
  CgJsonModel::{ caps: cg_caps(), }
}

///|
impl @spi.ModelProvider for CgJsonModel with fn capabilities(self : CgJsonModel) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for CgJsonModel with fn[T : @spi.CancellationToken] complete(
  self : CgJsonModel,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  let _ = self
  let user = if request.messages().length() >= 2 {
    request.messages()[1].content()
  } else {
    ""
  }
  let usage = match @spi.Usage::make(100, 50, 150) {
    Ok(u) => u
    Err(e) => return Err(e)
  }
  Ok(
    @spi.ModelResponse::make(
      cg_page_json(user),
      @spi.FinishReason::Stop,
      usage,
      false,
    ),
  )
}

///|
fn cg_services(
  model : CgJsonModel,
) -> @usecases.Services[
  @spi.FakeGitAccess,
  CgJsonModel,
  @spi.RecordingEmbeddingProvider,
  @spi.RecordingProgressSink,
] {
  @usecases.Services::make(
    cg_fixture_git(),
    model,
    @spi.RecordingEmbeddingProvider::make(cg_emb_caps(), []),
    @spi.RecordingProgressSink::make(),
  )
}

///|
fn cg_evidence(id : String, path : String) -> @model.Evidence {
  let rp = match @model.RepoPath::parse(path) {
    Ok(p) => p
    Err(e) => abort("gate fixture path: " + e.message())
  }
  match @model.Evidence::make(id, rp, 1, 2, "h-" + id, "ex-" + id) {
    Ok(v) => v
    Err(e) => abort("gate fixture evidence: " + e.message())
  }
}

///|
fn cg_metrics(
  page_id : String,
  valid : Int32,
  source : Int32,
) -> @reporting.CitationPageMetrics {
  match
    @reporting.CitationPageMetrics::make(
      page_id, 1, valid, valid, 0, source, 0, 0,
    ) {
    Ok(v) => v
    Err(e) => abort("gate fixture metrics: " + e.message())
  }
}

///|
test "ADR-017 gate helpers classify doc kinds, source paths and exemptions" {
  assert_true(@usecases.is_source_code_path("src/notes.txt"))
  assert_true(@usecases.is_source_code_path("packages/a/mod.mbt"))
  assert_true(@usecases.is_source_code_path("Web/App.TS"))
  assert_true(@usecases.is_source_code_path("packages/a/rollup.config.mjs"))
  assert_true(@usecases.is_source_code_path("scripts/check-size.mjs"))
  assert_true(@usecases.is_source_code_path("packages/a/smoke.cjs"))
  assert_true(@usecases.is_source_code_path("packages/a/vitest.config.mts"))
  assert_true(@usecases.is_source_code_path("packages/a/webpack.config.cts"))
  assert_true(@usecases.is_source_code_path("scripts/TOOL.MJS"))
  assert_true(!@usecases.is_source_code_path("packages/a/package.json"))
  assert_true(!@usecases.is_source_code_path("docs/guide.md"))
  let source_pool = [cg_evidence("s1", "src/a.mbt")]
  let doc_pool = [cg_evidence("d1", "docs/a.md")]
  assert_true(@usecases.evidence_has_source_path(source_pool))
  assert_true(!@usecases.evidence_has_source_path(doc_pool))

  let metrics = cg_metrics("p", 10, 6)
  let module_page = match
    @usecases.citation_gate_page_of(
      "modules/a",
      @document.DocKind::Module,
      source_pool,
      metrics,
    ) {
    Ok(v) => v
    Err(e) => abort("gate page: " + e.message())
  }
  let config_page = match
    @usecases.citation_gate_page_of(
      "config/config",
      @document.DocKind::Config,
      source_pool,
      metrics,
    ) {
    Ok(v) => v
    Err(e) => abort("gate page: " + e.message())
  }
  let doc_only_page = match
    @usecases.citation_gate_page_of(
      "modules/docs",
      @document.DocKind::Module,
      doc_pool,
      cg_metrics("modules/docs", 10, 0),
    ) {
    Ok(v) => v
    Err(e) => abort("gate page: " + e.message())
  }
  assert_true(module_page.package_identity())
  assert_true(!config_page.package_identity())
  assert_true(!doc_only_page.has_source_evidence())

  let gate = match
    @usecases.evaluate_citation_gate(6_000, [
      module_page, config_page, doc_only_page,
    ]) {
    Ok(v) => v
    Err(e) => abort("gate evaluate: " + e.message())
  }
  assert_eq(gate.eligible_pages(), 1)
  assert_eq(gate.exempt_pages(), 1)
  assert_eq(gate.numerator(), 6)
  assert_eq(gate.denominator(), 10)
  assert_eq(gate.ratio_bps(), 6_000)
  assert_true(gate.passed(), msg="exact threshold passes")
  assert_eq(gate.code(), "")

  let low = match
    @usecases.evaluate_citation_gate(6_000, [
      match
        @usecases.citation_gate_page_of(
          "modules/a",
          @document.DocKind::Module,
          source_pool,
          cg_metrics("modules/a", 10, 5),
        ) {
        Ok(v) => v
        Err(e) => abort("gate page: " + e.message())
      },
    ]) {
    Ok(v) => v
    Err(e) => abort("gate evaluate: " + e.message())
  }
  assert_true(!low.passed())
  match @usecases.citation_gate_failure_error(low) {
    @usecases.UseCaseError::ValidationFailed(msg) => {
      assert_true(msg.contains("citation_source_ratio_low"))
      assert_true(msg.contains("threshold_bps=6000"))
      assert_true(msg.contains("eligible_pages=1"))
      assert_true(msg.contains("numerator=5"))
      assert_true(msg.contains("denominator=10"))
      assert_true(msg.contains("ratio_bps=5000"))
      assert_true(!msg.contains("modules/a"), msg="no page ids: " + msg)
      assert_true(!msg.contains("src/a.mbt"), msg="no paths: " + msg)
    }
    other => abort("expected ValidationFailed, got " + other.kind())
  }
}

///|
test "ADR-022 default source-ratio gate is advisory and still publishes trusted pages" {
  let options = {
    ..cg_options("gate-advisory"),
    min_source_citation_ratio_bps: 6_001,
  }
  let report = match
    @usecases.generate(
      cg_services(CgJsonModel::make()),
      options,
      @spi.FakeCancellationToken::make(),
    ) {
    Ok(r) => r
    Err(e) => abort("advisory gate must publish trusted pages: " + e.message())
  }
  assert_true(report.pages.length() == 1, msg="page is published")
  assert_true(report.pages[0].success, msg="trusted page accepted")
  assert_true(report.accepted_count() == 1, msg="accepted count")
  assert_true(
    !report.partial,
    msg="advisory quality warning is not partial failure",
  )
  let mut warned = false
  for w in report.warnings {
    if w.contains("quality warning: citation_source_ratio_low at aggregate:") {
      warned = true
    }
  }
  assert_true(warned, msg="advisory quality warning recorded")
  let rendered = match report.report {
    Some(r) => r
    None => abort("advisory gate run must produce a report")
  }
  match rendered.citation_quality() {
    Some(s) =>
      match s.gate() {
        Some(g) => assert_true(!g.passed(), msg="gate records failed quality")
        None => abort("gate record missing")
      }
    None => abort("citation_quality missing")
  }
}

///|
test "ADR-017 generate gate: exact threshold passes and records gate in report" {
  let report = match
    @usecases.generate(
      cg_services(CgJsonModel::make()),
      cg_options("gate-pass"),
      @spi.FakeCancellationToken::make(),
    ) {
    Ok(r) => r
    Err(e) => abort("generate gate pass failed: " + e.message())
  }
  let rendered = match report.report {
    Some(r) => r
    None => abort("passing gate must produce a report")
  }
  let summary = match rendered.citation_quality() {
    Some(s) => s
    None => abort("report must carry citation_quality")
  }
  let gate = match summary.gate() {
    Some(g) => g
    None => abort("report must carry citation_quality.gate")
  }
  assert_eq(gate.threshold_bps(), 6_000)
  assert_eq(gate.eligible_pages(), 1)
  assert_eq(gate.exempt_pages(), 0)
  assert_eq(gate.numerator(), 12)
  assert_eq(gate.denominator(), 20)
  assert_eq(gate.ratio_bps(), 6_000)
  assert_true(!gate.waived(), msg="denominator 20 is not waived")
  assert_true(gate.passed())
  assert_eq(gate.code(), "")
  assert_true(
    rendered
    .to_json()
    .contains(
      "\"gate\":{\"threshold_bps\":6000,\"eligible_pages\":1,\"exempt_pages\":0,\"numerator\":12,\"denominator\":20,\"ratio_bps\":6000,\"waived\":false,\"passed\":true,\"code\":\"\"}",
    ),
    msg=rendered.to_json(),
  )
  // Deterministic: a second identical run produces byte-equal report JSON.
  let report2 = match
    @usecases.generate(
      cg_services(CgJsonModel::make()),
      cg_options("gate-pass"),
      @spi.FakeCancellationToken::make(),
    ) {
    Ok(r) => r
    Err(e) => abort("second generate failed: " + e.message())
  }
  match report2.report {
    Some(rendered2) => assert_eq(rendered2.to_json(), rendered.to_json())
    None => abort("second run missing report")
  }
}

///|
test "ADR-017 generate gate: below threshold blocks with aggregate-only error" {
  let options = {
    ..cg_options("gate-block"),
    min_source_citation_ratio_bps: 6_001,
    strict_quality: true,
  }
  match
    @usecases.generate(
      cg_services(CgJsonModel::make()),
      options,
      @spi.FakeCancellationToken::make(),
    ) {
    Ok(_) => abort("gate below threshold must block publication")
    Err(@usecases.UseCaseError::ValidationFailed(msg)) => {
      assert_true(msg.contains("citation_source_ratio_low"), msg~)
      assert_true(msg.contains("threshold_bps=6001"), msg~)
      assert_true(msg.contains("eligible_pages=1"), msg~)
      assert_true(msg.contains("numerator=12"), msg~)
      assert_true(msg.contains("denominator=20"), msg~)
      assert_true(msg.contains("ratio_bps=6000"), msg~)
      // Aggregate-only error: no page prose, paths or titles.
      assert_true(!msg.contains("src/"), msg="no paths: " + msg)
      assert_true(!msg.contains("docs/"), msg="no paths: " + msg)
      assert_true(!msg.contains("Overview"), msg="no page content: " + msg)
    }
    Err(other) => abort("expected ValidationFailed, got " + other.kind())
  }
}

///|
test "ADR-017 update and incremental update apply the same gate" {
  let baseline = match
    @usecases.generate(
      cg_services(CgJsonModel::make()),
      cg_options("gate-update-baseline"),
      @spi.FakeCancellationToken::make(),
    ) {
    Ok(r) => r
    Err(e) => abort("baseline generate failed: " + e.message())
  }
  // Full update path: invalidate the overview page by fingerprint.
  let base = {
    ..cg_options("gate-update"),
    min_source_citation_ratio_bps: 6_500,
    strict_quality: true,
  }
  let update_opts = @usecases.UpdateOptions::make(base, baseline.snapshot, [
    fingerprint_changed_page("pkg"),
  ])
  match
    @usecases.update(
      cg_services(CgJsonModel::make()),
      update_opts,
      @spi.FakeCancellationToken::make(),
    ) {
    Ok(_) => abort("full update gate must block below threshold")
    Err(@usecases.UseCaseError::ValidationFailed(msg)) => {
      assert_true(msg.contains("citation_source_ratio_low"), msg~)
      assert_true(msg.contains("threshold_bps=6500"), msg~)
      assert_true(msg.contains("numerator=12"), msg~)
      assert_true(msg.contains("denominator=20"), msg~)
    }
    Err(other) => abort("expected ValidationFailed, got " + other.kind())
  }

  // Incremental update path: stale provenance forces regeneration of overview.
  let stale = "page-json@1:legacy-fingerprint"
  let provenance = ca_provenance(baseline, "h-same", "h-same", stale)
  let inc_options = @usecases.IncrementalUpdateOptions::make(
    {
      ..cg_options("gate-incremental"),
      min_source_citation_ratio_bps: 6_500,
      strict_quality: true,
    },
    provenance,
    Some(@usecases.plan_structural_hash(baseline.plan)),
    true,
    false,
  )
  match
    @usecases.update_incremental(
      cg_services(CgJsonModel::make()),
      inc_options,
      @spi.FakeCancellationToken::make(),
    ) {
    Ok(_) => abort("incremental gate must block below threshold")
    Err(@usecases.UseCaseError::ValidationFailed(msg)) => {
      assert_true(msg.contains("citation_source_ratio_low"), msg~)
      assert_true(msg.contains("threshold_bps=6500"), msg~)
      assert_true(msg.contains("numerator=12"), msg~)
      assert_true(msg.contains("denominator=20"), msg~)
    }
    Err(other) => abort("expected ValidationFailed, got " + other.kind())
  }
}
