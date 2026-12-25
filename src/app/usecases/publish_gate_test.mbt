// Blackbox L0 tests for the app publish gate (WP2, ADR-010 §A/§B/§E/§G).
//
// They cover the single publish protocol:
//   * default PageJson generation renders resolver citations, runs the
//     rendered-citation audit and reports every validation family as checked;
//   * an audit failure withholds the page as the placeholder and preserves the
//     `citation_*` finding under the `references` report category;
//   * raw Markdown provider output is withheld as `malformed-json`;
//   * `OutputFormat::Markdown` is rejected at generate / update /
//     update_incremental entry points before any snapshot or model call;
//   * the protocol token / fingerprints carry `citation-render@1`, so stale
//     `page-json@1` and `markdown-fallback@1` state can never be preserved;
//   * old Markdown output is withheld rather than silently carried forward.
//
// Offline only: spi fakes, no network, no real model, no clock.

// ---------------------------------------------------------------------------
// Fixture helpers (pg_ prefix avoids collisions with other test files)
// ---------------------------------------------------------------------------

///|
fn[T] pg_must(r : Result[T, @usecases.UseCaseError], ctx : String) -> T {
  match r {
    Ok(v) => v
    Err(e) => abort(ctx + " => " + e.message())
  }
}

///|
fn[T] pg_must_spi(r : Result[T, @spi.SpiError], ctx : String) -> T {
  match r {
    Ok(v) => v
    Err(e) => abort(ctx + " => " + e.message())
  }
}

///|
fn pg_model_caps() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 1000,
    max_output_tokens: 500,
    context_window: 1500,
    supports_tools: true,
    supports_structured_output: false,
  }
}

///|
fn pg_model_resp(text : String) -> @spi.ModelResponse {
  let usage = pg_must_spi(@spi.Usage::make(100, 50, 150), "usage")
  @spi.ModelResponse::make(text, @spi.FinishReason::Stop, usage, false)
}

///|
fn pg_file(path : String, content : String) -> @spi.FakeFile {
  @spi.FakeFile::{ path, content: @encoding/utf8.encode(content).to_array(), }
}

///|
fn pg_repo_files() -> Array[@spi.FakeFile] {
  [
    pg_file("README.md", "# Demo\n\nA demo repository for the publish gate.\n"),
    pg_file("a.mbt", "///|\npub fn a() -> Int { 1 }\n"),
    pg_file("b.mbt", "///|\npub fn b() -> Int { 2 }\n"),
    pg_file("c.mbt", "///|\npub fn c() -> Int { 3 }\n"),
    pg_file("d.mbt", "///|\npub fn d() -> Int { 4 }\n"),
    pg_file("e.mbt", "///|\npub fn e() -> Int { 5 }\n"),
    pg_file("f.mbt", "///|\npub fn f() -> Int { 6 }\n"),
  ]
}

///|
/// Two-package repository (no root manifest): two planned pages, each backed
/// by one `.mbt` evidence chunk. The first package is planned as the
/// Architecture page (root include reason), the second as a Module page.
fn pg_two_package_files() -> Array[@spi.FakeFile] {
  [
    pg_file("packages/a/package.json", "{\"name\":\"a\"}\n"),
    pg_file("packages/a/a.mbt", "///|\npub fn a() -> Int { 1 }\n"),
    pg_file("packages/b/package.json", "{\"name\":\"b\"}\n"),
    pg_file("packages/b/b.mbt", "///|\npub fn b() -> Int { 2 }\n"),
  ]
}

///|
fn pg_git(files : Array[@spi.FakeFile]) -> @spi.FakeGitAccess {
  match @spi.FakeGitAccess::make(files, None, None) {
    Ok(g) => g
    Err(e) => abort("pg fixture git: " + e.message())
  }
}

///|
fn pg_embedding() -> @spi.RecordingEmbeddingProvider {
  let caps = @spi.EmbeddingCapabilities::{
    max_batch_size: 64,
    max_dimensions: 1024,
    supports_normalization: true,
  }
  @spi.RecordingEmbeddingProvider::make(caps, [])
}

///|
fn pg_options() -> @usecases.GenerateOptions {
  let source = pg_must_spi(@spi.Source::make_local("/tmp/repo", ""), "source")
  let policy = pg_must_spi(
    @spi.InventoryPolicy::make([], [], 100, 1_000_000),
    "policy",
  )
  @usecases.GenerateOptions::default(
    "run-pg", source, policy, "model-x", "provider-x", "en", "2026-01-01T00:00:00Z",
  )
}

///|
fn pg_copy_options(
  o : @usecases.GenerateOptions,
  dry_run : Bool,
  format : @document.OutputFormat,
) -> @usecases.GenerateOptions {
  @usecases.GenerateOptions::{
    run_id: o.run_id,
    source: o.source,
    inventory_policy: o.inventory_policy,
    model_name: o.model_name,
    provider: o.provider,
    language: o.language,
    generated_at: o.generated_at,
    dry_run,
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
    pricing_source: o.pricing_source,
    pricing_updated_at: o.pricing_updated_at,
    source_link_mode: o.source_link_mode,
    source_link_commit: o.source_link_commit,
    source_link_remote_base: o.source_link_remote_base,
    output_dir_depth: o.output_dir_depth,
    output_format: format,
    tool_version: o.tool_version,
    max_deep_packages: o.max_deep_packages,
    require_citations: o.require_citations,
    require_mermaid_check: o.require_mermaid_check,
    coverage_warn_below: o.coverage_warn_below,
    min_source_citation_ratio_bps: o.min_source_citation_ratio_bps,
    thin_max_files: o.thin_max_files,
    thin_max_bytes: o.thin_max_bytes,
    response_timeout_ms: o.response_timeout_ms,
    concurrency: o.concurrency,
  }
}

///|
fn pg_with_dry_run(o : @usecases.GenerateOptions) -> @usecases.GenerateOptions {
  pg_copy_options(o, true, o.output_format)
}

///|
fn pg_contains(items : Array[String], needle : String) -> Bool {
  for item in items {
    if item.contains(needle) {
      return true
    }
  }
  false
}

///|
fn pg_contract_padding() -> String {
  let mut out = ""
  let mut i = 0
  while i < 4200 {
    out = out + "x"
    i = i + 1
  }
  out
}

///|
/// Extract distinct `(path, first evidence id)` pairs from the fenced evidence
/// headers in a rendered user prompt, preserving prompt order.
fn pg_evidence_bindings(user : String) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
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
    if id.length() == 0 || path.length() == 0 {
      continue
    }
    let mut seen = false
    for pair in out {
      if pair.0 == path {
        seen = true
        break
      }
    }
    if !seen {
      out.push((path, id))
    }
  }
  out
}

///|
fn pg_label_of_id(evidence_id : String) -> String {
  evidence_id.replace_all(old="#", new=":")
}

///|
fn pg_claim_block(text : String, evidence_id : String) -> String {
  "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"" +
  text +
  "\",\"evidence_ids\":[\"" +
  evidence_id +
  "\"]}"
}

///|
fn pg_binding_ids(user : String) -> Array[String] {
  let ids : Array[String] = []
  for pair in pg_evidence_bindings(user) {
    ids.push(pair.1)
  }
  if ids.length() == 0 {
    ids.push("missing-0")
  }
  ids
}

///|
fn pg_id_at(ids : Array[String], index : Int32) -> String {
  if index >= 0 && index < ids.length() {
    ids[index]
  } else {
    ids[ids.length() - 1]
  }
}

///|
fn pg_prompt_package_root(user : String) -> String {
  let prefix = "Generate the wiki page for package: "
  if !user.has_prefix(prefix) {
    return ""
  }
  let rest = user[prefix.length():user.length()]
  let mut i = 0
  while i < rest.length() && rest.at(i).to_int() != 10 {
    i = i + 1
  }
  rest[:i].to_owned()
}

///|
/// A complete, contract-clean Overview PageIr in strict JSON. It cites five
/// distinct sources found in the request prompt (claims for id0/id4/id3, a
/// code block for id1 and a list block for id2). `leak` inserts a bare
/// `#L1` anchor into a required-section paragraph so the rendered-citation
/// audit blocks the page while every other validator passes.
fn pg_overview_page_json(user : String, leak : Bool) -> String {
  let ids = pg_binding_ids(user)
  let id0 = pg_id_at(ids, 0)
  let id1 = pg_id_at(ids, 1)
  let id2 = pg_id_at(ids, 2)
  let id3 = pg_id_at(ids, 3)
  let id4 = pg_id_at(ids, 4)
  let mut overview_text = "本仓库是发布门禁测试夹具。" +
    pg_contract_padding()
  if leak {
    overview_text = overview_text + " 本段包含裸锚点 #L1 。"
  }
  let blocks = "{\"type\":\"heading\",\"level\":1,\"text\":\"Overview\"}," +
    "{\"type\":\"toc\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"项目概览\"}," +
    "{\"type\":\"paragraph\",\"text\":\"" +
    overview_text +
    "\"}," +
    pg_claim_block("项目的核心入口位于源码中。", id0) +
    "," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"核心组件\"}," +
    "{\"type\":\"paragraph\",\"text\":\"核心组件如下。" +
    pg_contract_padding() +
    "\"}," +
    "{\"type\":\"code\",\"language\":\"moonbit\",\"text\":\"fn demo() -> Int { 1 }\",\"evidence_ids\":[\"" +
    id1 +
    "\"]}," +
    "{\"type\":\"list\",\"ordered\":true,\"items\":[\"组件 A\",\"组件 B\"],\"evidence_ids\":[\"" +
    id2 +
    "\"]}," +
    pg_claim_block("组件之间通过依赖图连接。", id4) +
    "," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"快速开始\"}," +
    "{\"type\":\"paragraph\",\"text\":\"按以下步骤开始。" +
    pg_contract_padding() +
    "\"}," +
    pg_claim_block("首次运行先构建索引。", id3)
  "{\"schema_version\":1,\"page_id\":\"overview\",\"confidence\":\"high\",\"blocks\":[" +
  blocks +
  "]}"
}

///|
/// A complete, contract-clean Module PageIr in strict JSON: all six required
/// sections in template order, a sourced Mermaid diagram, a code block and a
/// list block. It cites the distinct sources available in the package scope
/// (two for the two-package fixture, which lowers the source target).
fn pg_module_page_json(user : String, leak : Bool) -> String {
  let ids = pg_binding_ids(user)
  let id0 = pg_id_at(ids, 0)
  let id1 = pg_id_at(ids, 1)
  let mut positioning = "本模块的定位与职责说明。" +
    pg_contract_padding()
  if leak {
    positioning = positioning + " 本段包含裸锚点 #L1 。"
  }
  let blocks = "{\"type\":\"heading\",\"level\":1,\"text\":\"Module\"}," +
    "{\"type\":\"toc\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"定位与职责\"}," +
    "{\"type\":\"paragraph\",\"text\":\"" +
    positioning +
    "\"}," +
    pg_claim_block("模块的定位与职责由源码定义。", id0) +
    "," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"文件与符号\"}," +
    "{\"type\":\"paragraph\",\"text\":\"主要文件与符号如下。" +
    pg_contract_padding() +
    "\"}," +
    "{\"type\":\"code\",\"language\":\"moonbit\",\"text\":\"fn demo() -> Int { 1 }\",\"evidence_ids\":[\"" +
    id1 +
    "\"]}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"依赖与被依赖\"}," +
    "{\"type\":\"paragraph\",\"text\":\"依赖关系说明。" +
    pg_contract_padding() +
    "\"}," +
    "{\"type\":\"list\",\"ordered\":false,\"items\":[\"依赖 A\",\"被依赖 B\"],\"evidence_ids\":[\"" +
    id0 +
    "\"]}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"关键流程\"}," +
    "{\"type\":\"paragraph\",\"text\":\"关键流程说明。" +
    pg_contract_padding() +
    "\"}," +
    "{\"type\":\"mermaid\",\"source\":\"flowchart TD\",\"evidence_ids\":[\"" +
    id0 +
    "\"]}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"常见改动点\"}," +
    "{\"type\":\"paragraph\",\"text\":\"常见改动点说明。" +
    pg_contract_padding() +
    "\"}," +
    pg_claim_block("修改入口时需要同步测试。", id1) +
    "," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"排障\"}," +
    "{\"type\":\"paragraph\",\"text\":\"排障说明。" +
    pg_contract_padding() +
    "\"}," +
    pg_claim_block("先检查依赖与配置。", id0)
  "{\"schema_version\":1,\"page_id\":\"module\",\"confidence\":\"high\",\"blocks\":[" +
  blocks +
  "]}"
}

///|
/// A complete, contract-clean Architecture PageIr in strict JSON: the four
/// required sections in template order, a sourced Mermaid diagram, a code
/// block and a list block. Its 8400+ character overview clears the 8000-char
/// Architecture minimum.
fn pg_architecture_page_json(user : String, leak : Bool) -> String {
  let ids = pg_binding_ids(user)
  let id0 = pg_id_at(ids, 0)
  let mut overview = "本仓库的架构概览。" +
    pg_contract_padding() +
    pg_contract_padding()
  if leak {
    overview = overview + " 本段包含裸锚点 #L1 。"
  }
  let blocks = "{\"type\":\"heading\",\"level\":1,\"text\":\"Architecture\"}," +
    "{\"type\":\"toc\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"架构概览\"}," +
    "{\"type\":\"paragraph\",\"text\":\"" +
    overview +
    "\"}," +
    pg_claim_block("架构页由源码依赖图驱动。", id0) +
    "," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"组件边界\"}," +
    "{\"type\":\"paragraph\",\"text\":\"组件边界说明。" +
    pg_contract_padding() +
    "\"}," +
    "{\"type\":\"list\",\"ordered\":false,\"items\":[\"组件 A\",\"组件 B\"],\"evidence_ids\":[\"" +
    id0 +
    "\"]}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"依赖方向\"}," +
    "{\"type\":\"paragraph\",\"text\":\"依赖方向说明。" +
    pg_contract_padding() +
    "\"}," +
    "{\"type\":\"mermaid\",\"source\":\"flowchart TD\",\"evidence_ids\":[\"" +
    id0 +
    "\"]}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"关键流程\"}," +
    "{\"type\":\"paragraph\",\"text\":\"关键流程说明。" +
    pg_contract_padding() +
    "\"}," +
    "{\"type\":\"code\",\"language\":\"moonbit\",\"text\":\"fn demo() -> Int { 1 }\",\"evidence_ids\":[\"" +
    id0 +
    "\"]}," +
    pg_claim_block("关键流程从入口开始。", id0)
  "{\"schema_version\":1,\"page_id\":\"architecture\",\"confidence\":\"high\",\"blocks\":[" +
  blocks +
  "]}"
}

///|
/// PageJson fixture model. It builds the strict IR from the evidence ids that
/// actually appear in each request prompt. `leak_root` injects a bare `#L1`
/// anchor into one package page; `markdown_root` makes one package page answer
/// with the retired plain-Markdown protocol.
struct PgPageModel {
  caps : @spi.ModelCapabilities
  recorded : Array[@spi.ModelRequest]
  leak_root : String?
  markdown_root : String?
}

///|
fn PgPageModel::make(caps : @spi.ModelCapabilities) -> PgPageModel {
  PgPageModel::{ caps, recorded: [], leak_root: None, markdown_root: None, }
}

///|
fn PgPageModel::make_leaky_package(
  caps : @spi.ModelCapabilities,
  root : String,
) -> PgPageModel {
  PgPageModel::{
    caps,
    recorded: [],
    leak_root: Some(root),
    markdown_root: None,
  }
}

///|
/// Leaky model for the single-page root fixture (its package root is "").
fn PgPageModel::make_leaky_overview(
  caps : @spi.ModelCapabilities,
) -> PgPageModel {
  PgPageModel::{ caps, recorded: [], leak_root: Some(""), markdown_root: None, }
}

///|
fn PgPageModel::make_markdown_package(
  caps : @spi.ModelCapabilities,
  root : String,
) -> PgPageModel {
  PgPageModel::{
    caps,
    recorded: [],
    leak_root: None,
    markdown_root: Some(root),
  }
}

///|
impl @spi.ModelProvider for PgPageModel with fn capabilities(self : PgPageModel) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for PgPageModel with fn[T : @spi.CancellationToken] complete(
  self : PgPageModel,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  self.recorded.push(request)
  let user = if request.messages().length() >= 2 {
    request.messages()[1].content()
  } else {
    ""
  }
  let usage = match @spi.Usage::make(100, 50, 150) {
    Ok(u) => u
    Err(e) => return Err(e)
  }
  let page_root = pg_prompt_package_root(user)
  let wants_markdown = match self.markdown_root {
    Some(target) => target == page_root
    None => false
  }
  if wants_markdown {
    return Ok(
      @spi.ModelResponse::make(
        "# Overview\n\nPlain Markdown body from an old protocol.\n",
        @spi.FinishReason::Stop,
        usage,
        false,
      ),
    )
  }
  let leak = match self.leak_root {
    Some(target) => target == page_root
    None => false
  }
  let body = if page_root.length() == 0 {
    pg_overview_page_json(user, leak)
  } else if user.contains("Page kind: Architecture") {
    pg_architecture_page_json(user, leak)
  } else {
    pg_module_page_json(user, leak)
  }
  Ok(@spi.ModelResponse::make(body, @spi.FinishReason::Stop, usage, false))
}

///|
fn pg_dry_run_report() -> @usecases.GenerateReport {
  let no_responses : Array[@spi.ModelResponse] = []
  let model = @spi.RecordingModelProvider::make(pg_model_caps(), no_responses)
  let services = @usecases.Services::make(
    pg_git(pg_repo_files()),
    model,
    pg_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  pg_must(
    @usecases.generate(
      services,
      pg_with_dry_run(pg_options()),
      @spi.FakeCancellationToken::make(),
    ),
    "baseline dry-run",
  )
}

///|
fn pg_fingerprint_for_page(
  report : @usecases.GenerateReport,
  page_id : String,
  format : @document.OutputFormat,
) -> String {
  for page in report.plan.pages() {
    if !page.included() {
      continue
    }
    let root = page.package_root().to_string()
    if @usecases.canonical_page_id(root) == page_id {
      let dep_entries = @usecases.page_dependency_files(report.snapshot, root)
      let prim : Array[(String, String)] = []
      for (path, hash) in dep_entries {
        prim.push((path.to_string(), hash))
      }
      return @usecases.page_generation_fingerprint_for(
        format,
        "model-x",
        "provider-x",
        "en",
        page_id,
        @usecases.page_kind_token(page.page_kind()),
        page.include_reason(),
        prim,
      )
    }
  }
  abort("page not in plan: " + page_id)
}

///|
fn pg_provenance_from_plan(
  report : @usecases.GenerateReport,
  fp_override : String?,
) -> Array[@usecases.IncrementalPageProvenance] {
  let out : Array[@usecases.IncrementalPageProvenance] = []
  for page in report.plan.pages() {
    if !page.included() {
      continue
    }
    let root = page.package_root().to_string()
    let page_id = @usecases.canonical_page_id(root)
    let dep_entries = @usecases.page_dependency_files(report.snapshot, root)
    let prim : Array[(String, String)] = []
    for (path, hash) in dep_entries {
      prim.push((path.to_string(), hash))
    }
    let fp = match fp_override {
      Some(value) => value
      None =>
        @usecases.page_generation_fingerprint_for(
          @document.OutputFormat::PageJson,
          "model-x",
          "provider-x",
          "en",
          page_id,
          @usecases.page_kind_token(page.page_kind()),
          page.include_reason(),
          prim,
        )
    }
    out.push(
      @usecases.IncrementalPageProvenance::make(
        page_id,
        prim,
        Some("h-generated"),
        Some("h-generated"),
        Some(fp),
        "generated",
        None,
      ),
    )
  }
  out
}

///|
fn pg_outcome_for(
  report : @usecases.IncrementalUpdateReport,
  page_id : String,
) -> @usecases.UpdatePageOutcome? {
  for outcome in report.page_outcomes {
    if outcome.page_id == page_id {
      return Some(outcome)
    }
  }
  None
}

///|
fn pg_is_digit_code(code : Int32) -> Bool {
  code >= 48 && code <= 57
}

///|
/// Count `#L<digit>` anchors that appear outside fenced code, frontmatter and
/// Markdown link targets -- the shapes the rendered-citation audit treats as
/// leaked evidence anchors. A clean PageJson page must score 0.
fn pg_unlinked_anchor_count(markdown : String) -> Int32 {
  let mut count = 0
  let mut in_fence = false
  let mut in_frontmatter = false
  let mut first_line = true
  for raw in markdown.split("\n") {
    let line = raw.to_owned()
    let trimmed = line.trim()
    if first_line && trimmed == "---" {
      in_frontmatter = true
      first_line = false
      continue
    }
    first_line = false
    if in_frontmatter {
      if trimmed == "---" {
        in_frontmatter = false
      }
      continue
    }
    if trimmed.has_prefix("```") || trimmed.has_prefix("~~~") {
      in_fence = !in_fence
      continue
    }
    if in_fence {
      continue
    }
    let n = line.length()
    let mut i = 0
    while i < n {
      if i + 1 < n && line.at(i).to_int() == 93 && line.at(i + 1).to_int() == 40 {
        let mut j = i + 2
        while j < n && line.at(j).to_int() != 41 {
          j = j + 1
        }
        i = if j < n { j + 1 } else { n }
        continue
      }
      if i + 2 < n &&
        line.at(i).to_int() == 35 &&
        line.at(i + 1).to_int() == 76 &&
        pg_is_digit_code(line.at(i + 2).to_int()) {
        count = count + 1
      }
      i = i + 1
    }
  }
  count
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

///|
test "publish gate: default PageJson generate passes citation audit and reports all families checked" {
  let model = PgPageModel::make(pg_model_caps())
  let services = @usecases.Services::make(
    pg_git(pg_repo_files()),
    model,
    pg_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let report = pg_must(
    @usecases.generate(
      services,
      pg_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "PageJson generate",
  )
  assert_true(
    report.output_format == @document.OutputFormat::PageJson,
    msg="report records the PageJson protocol",
  )
  assert_true(
    model.recorded.length() == 1,
    msg="one page requested one model call",
  )
  assert_true(report.accepted_count() == 1, msg="one page accepted")
  let page = report.pages[0]
  assert_true(page.success, msg="page succeeded")
  assert_true(
    page.validation_ok,
    msg="page validation (including audit) passed",
  )
  assert_true(
    page.links_checked &&
    page.references_checked &&
    page.mermaid_checked &&
    page.frontmatter_checked &&
    page.contract_checked,
    msg="all five validation families ran on the page",
  )
  assert_true(
    page.ir_json is Some(_),
    msg="published page keeps its IR sidecar",
  )
  assert_true(
    page.validation_items.length() == 0,
    msg="clean page has no validation findings",
  )
  // Claim inline citations, code/list source lines.
  let user = model.recorded[0].messages()[1].content()
  let bindings = pg_evidence_bindings(user)
  assert_true(
    bindings.length() >= 5,
    msg="page scope selected at least five distinct sources: " +
      bindings.length().to_string(),
  )
  let label0 = pg_label_of_id(bindings[0].1)
  assert_true(
    page.markdown.contains(
      "项目的核心入口位于源码中。[" + label0 + "](",
    ),
    msg="claim renders an inline resolver citation: " + page.markdown,
  )
  let label_code = pg_label_of_id(bindings[1].1)
  assert_true(
    page.markdown.contains("**代码来源**：[" + label_code + "]("),
    msg="code block carries a visible source line",
  )
  let label_list = pg_label_of_id(bindings[2].1)
  assert_true(
    page.markdown.contains("**列表来源**：[" + label_list + "]("),
    msg="list block carries a visible source line",
  )
  assert_true(
    pg_unlinked_anchor_count(page.markdown) == 0,
    msg="no bare evidence anchor leaks outside link targets",
  )
  // Report: no not_run, zero findings for references/frontmatter/contract.
  let rendered = match report.report {
    Some(r) => r
    None => abort("clean generate must produce a report")
  }
  let validation = rendered.validation()
  assert_true(
    validation.not_run().length() == 0,
    msg="no validation family is reported as not_run",
  )
  assert_true(
    rendered.to_json().contains("\"not_run\":[]"),
    msg="report JSON has an empty not_run list",
  )
  let cats : Array[@reporting.ValidationCategory] = [
    @reporting.ValidationCategory::References,
    @reporting.ValidationCategory::Frontmatter,
    @reporting.ValidationCategory::Contract,
  ]
  for cat in cats {
    let counts = validation.counts(cat)
    assert_true(
      counts.errors() == 0 && counts.warnings() == 0,
      msg="no findings for " + cat.to_string(),
    )
  }
  assert_true(validation.total_errors() == 0L, msg="zero blocking errors")
  assert_true(validation.total_warnings() == 0L, msg="zero warnings")
}

///|
test "publish gate: audit failure withholds the page and preserves references items" {
  let model = PgPageModel::make_leaky_package(pg_model_caps(), "packages/a")
  let services = @usecases.Services::make(
    pg_git(pg_two_package_files()),
    model,
    pg_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let report = pg_must(
    @usecases.generate(
      services,
      pg_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "leaky PageJson generate still yields a report",
  )
  assert_true(report.partial, msg="withheld page makes the run partial")
  assert_true(
    pg_contains(report.warnings, "model output withheld (validation-failed)"),
    msg="audit failure uses the validation-failed withhold warning",
  )
  let mut accepted = 0
  let mut failed_page : @usecases.GeneratedPage? = None
  for page in report.pages {
    if page.success {
      accepted = accepted + 1
    } else {
      failed_page = Some(page)
    }
  }
  assert_true(accepted == 1, msg="the clean sibling page still publishes")
  let page = match failed_page {
    Some(p) => p
    None => abort("expected one withheld page")
  }
  assert_true(
    page.page_id == "packages/a",
    msg="package a is the withheld page: " + page.page_id,
  )
  assert_true(!page.validation_ok, msg="audit failure clears validation_ok")
  assert_true(
    page.markdown ==
    "<!-- generation failed: output withheld: validation-failed -->",
    msg="placeholder replaces the raw body: " + page.markdown,
  )
  assert_true(
    !page.markdown.contains("本仓库的架构概览"),
    msg="model prose is not published",
  )
  assert_true(page.ir_json is None, msg="withheld page writes no IR sidecar")
  assert_true(page.references_checked, msg="references (incl. audit) ran")
  assert_true(page.frontmatter_checked, msg="frontmatter validation ran")
  assert_true(page.contract_checked, msg="contract validation ran")
  let mut saw_audit_error = false
  for item in page.validation_items {
    if item.category() == @reporting.ValidationCategory::References &&
      item.code() == "citation_id_leaked" &&
      item.severity() == @reporting.ValidationSeverity::Error {
      saw_audit_error = true
    }
  }
  assert_true(
    saw_audit_error,
    msg="audit finding is preserved in validation_items",
  )
  let rendered = match report.report {
    Some(r) => r
    None => abort("withheld generate must still produce a report")
  }
  let validation = rendered.validation()
  assert_true(
    validation.not_run().length() == 0,
    msg="all families executed on the audited page",
  )
  let mut report_audit_items = 0
  for item in validation.items() {
    if item.code() == "citation_id_leaked" &&
      item.category() == @reporting.ValidationCategory::References {
      report_audit_items = report_audit_items + 1
    }
  }
  assert_true(
    report_audit_items == 1,
    msg="audit error lands in the report under the references category",
  )
  assert_true(
    validation.total_errors() == 1L,
    msg="the audit leak is the only blocking error",
  )
}

///|
test "publish gate: Markdown model output is withheld as malformed-json" {
  let model = PgPageModel::make_markdown_package(pg_model_caps(), "packages/a")
  let services = @usecases.Services::make(
    pg_git(pg_two_package_files()),
    model,
    pg_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let report = pg_must(
    @usecases.generate(
      services,
      pg_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "Markdown output under PageJson yields a partial report",
  )
  // ADR-022/059: the malformed page gets up to two adaptive correction
  // retries within the three-round budget; the clean sibling is called once
  // (3 calls for packages/a + 1 for the sibling).
  assert_true(
    model.recorded.length() == 4,
    msg="bad page attempted three times plus one clean sibling call",
  )
  assert_true(
    report.partial,
    msg="withheld Markdown output makes the run partial",
  )
  assert_true(
    pg_contains(report.warnings, "model output withheld (malformed-json)"),
    msg="Markdown body is classified as malformed-json",
  )
  let mut accepted = 0
  let mut failed_page : @usecases.GeneratedPage? = None
  for page in report.pages {
    if page.success {
      accepted = accepted + 1
    } else {
      failed_page = Some(page)
    }
  }
  assert_true(accepted == 1, msg="only the clean sibling page is published")
  let page = match failed_page {
    Some(p) => p
    None => abort("expected one withheld Markdown page")
  }
  assert_true(
    page.page_id == "packages/a",
    msg="package a is the withheld page: " + page.page_id,
  )
  assert_true(!page.success, msg="page failed")
  assert_true(!page.validation_ok, msg="page invalid")
  assert_true(
    page.markdown ==
    "<!-- generation failed: output withheld: malformed-json -->",
    msg="placeholder replaces the raw Markdown: " + page.markdown,
  )
  assert_true(
    !page.markdown.contains("Plain Markdown body"),
    msg="raw Markdown is not published",
  )
  assert_true(
    page.ir_json is None,
    msg="no IR sidecar for a withheld Markdown body",
  )
}

///|
test "publish gate: Markdown output format is rejected before snapshot or model calls" {
  let baseline = pg_dry_run_report()
  let markdown_format = @document.OutputFormat::Markdown
  let markdown_base = pg_copy_options(pg_options(), false, markdown_format)
  let no_responses : Array[@spi.ModelResponse] = []
  let model = @spi.RecordingModelProvider::make(pg_model_caps(), no_responses)
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(
    pg_git(pg_repo_files()),
    model,
    pg_embedding(),
    progress,
  )
  let cancel = @spi.FakeCancellationToken::make()
  let gen_msg = match @usecases.generate(services, markdown_base, cancel) {
    Err(@usecases.UseCaseError::InvalidInput(msg)) => msg
    Ok(_) => abort("generate must reject OutputFormat::Markdown")
    Err(other) => abort("generate returned the wrong error: " + other.message())
  }
  assert_true(
    gen_msg.contains("Markdown 仅作为 PageJson 的渲染产物存在") &&
    gen_msg.contains("--output-format json"),
    msg="generate rejection names the retired Markdown protocol: " + gen_msg,
  )
  let no_states : Array[@change.PageState] = []
  let update_opts = @usecases.UpdateOptions::make(
    markdown_base,
    baseline.snapshot,
    no_states,
  )
  let update_msg = match @usecases.update(services, update_opts, cancel) {
    Err(@usecases.UseCaseError::InvalidInput(msg)) => msg
    Ok(_) => abort("update must reject OutputFormat::Markdown")
    Err(other) => abort("update returned the wrong error: " + other.message())
  }
  assert_true(
    update_msg.contains("Markdown 仅作为 PageJson 的渲染产物存在") &&
    update_msg.contains("--output-format json"),
    msg="update rejection names the retired Markdown protocol: " + update_msg,
  )
  let no_prov : Array[@usecases.IncrementalPageProvenance] = []
  let inc_opts = @usecases.IncrementalUpdateOptions::make(
    markdown_base,
    no_prov,
    None,
    false,
    false,
  )
  let inc_msg = match @usecases.update_incremental(services, inc_opts, cancel) {
    Err(@usecases.UseCaseError::InvalidInput(msg)) => msg
    Ok(_) => abort("update_incremental must reject OutputFormat::Markdown")
    Err(other) =>
      abort("update_incremental returned the wrong error: " + other.message())
  }
  assert_true(
    inc_msg.contains("Markdown 仅作为 PageJson 的渲染产物存在") &&
    inc_msg.contains("--output-format json"),
    msg="update_incremental rejection names the retired Markdown protocol: " +
      inc_msg,
  )
  assert_true(
    @spi.RecordingModelProvider::recorded_count(model) == 0,
    msg="no model call happened for any rejected Markdown entry",
  )
  assert_true(
    progress.event_count() == 0,
    msg="no progress event was emitted before the entry rejection",
  )
}

///|
test "publish gate: protocol and fingerprint identity carries citation-render@1 and structure@2" {
  // ADR-013/ADR-014: the protocol token also carries structure@2 (C2 system
  // diagram); the previous page-json@1+citation-render@1 token is historical.
  let json = @document.OutputFormat::PageJson
  let markdown = @document.OutputFormat::Markdown
  assert_true(
    @usecases.page_protocol_version ==
    "page-json@1+citation-render@1+structure@2",
    msg="page protocol combines PageJson schema, citation render contract and structure@2",
  )
  assert_true(
    @usecases.page_protocol_version != "page-json@1+citation-render@1",
    msg="the previous combined token is historical, not current",
  )
  assert_true(
    @document.structure_version == "structure@2",
    msg="structure version token is structure@2 (ADR-013/014)",
  )
  assert_true(
    @usecases.page_protocol_version == json.protocol_version(),
    msg="page protocol matches OutputFormat::PageJson.protocol_version",
  )
  assert_true(
    @document.citation_render_contract_version == "citation-render@1",
    msg="citation render contract is versioned (ADR-010 §G)",
  )
  assert_true(
    @usecases.page_protocol_version_for(json) == @usecases.page_protocol_version,
    msg="PageJson protocol token is the default protocol constant",
  )
  assert_true(
    @usecases.page_protocol_version_for(markdown) == "markdown-fallback@1",
    msg="Markdown keeps its historical token for old state recognition only",
  )
  assert_true(
    @usecases.page_protocol_version_for(json) !=
    @usecases.page_protocol_version_for(markdown),
    msg="current and historical protocols are distinct",
  )
  let opts = pg_options()
  assert_true(
    opts.output_format == json,
    msg="GenerateOptions::default selects PageJson",
  )
  assert_true(
    opts.tool_version == "moonwiki 0.1.7",
    msg="default tool_version is bumped to 0.1.7",
  )
  // Policy hash identity: the new token is part of the payload, so the old
  // page-json@1 policy hash cannot collide with it.
  assert_true(
    @usecases.generation_policy_hash("m", "p", "en") ==
    @usecases.generation_policy_hash_for(json, "m", "p", "en"),
    msg="default policy hash equals the PageJson policy hash",
  )
  assert_true(
    @usecases.generation_policy_hash_for(markdown, "m", "p", "en") !=
    @usecases.generation_policy_hash_for(json, "m", "p", "en"),
    msg="historical Markdown token yields a different policy hash",
  )
  let old_policy_payload = "moonwiki-generation-policy@1\npage-json@1\n1\nm\np\nen"
  assert_true(
    @usecases.generation_policy_hash("m", "p", "en") !=
    @context.stable_hash(old_policy_payload),
    msg="old page-json@1 policy hash differs from the current one",
  )
  let old_combined_policy_payload = "moonwiki-generation-policy@1\npage-json@1+citation-render@1\n1\nm\np\nen"
  assert_true(
    @usecases.generation_policy_hash("m", "p", "en") !=
    @context.stable_hash(old_combined_policy_payload),
    msg="previous combined protocol token yields a different policy hash (ADR-013/014)",
  )
  let new_policy_payload = "moonwiki-generation-policy@1\npage-json@1+citation-render@1+structure@2\n1\nm\np\nen"
  assert_true(
    @usecases.generation_policy_hash("m", "p", "en") ==
    @context.stable_hash(new_policy_payload),
    msg="policy hash payload carries the combined protocol token",
  )
  // Per-page fingerprint identity.
  let deps = [("src/a.mbt", "h1")]
  let new_fp = @usecases.page_generation_fingerprint(
    "m", "p", "en", "overview", "Overview", "root", deps,
  )
  assert_true(
    new_fp ==
    @usecases.page_generation_fingerprint_for(
      json, "m", "p", "en", "overview", "Overview", "root", deps,
    ),
    msg="default page fingerprint equals the PageJson fingerprint",
  )
  assert_true(
    @usecases.page_generation_fingerprint_for(
      markdown, "m", "p", "en", "overview", "Overview", "root", deps,
    ) !=
    new_fp,
    msg="historical Markdown token yields a different page fingerprint",
  )
  let old_fp_payload = "moonwiki-page-fingerprint@1\u{1E}page-json@1\u{1E}m\u{1E}p\u{1E}en\u{1E}overview\u{1E}Overview\u{1E}root\u{1F}src/a.mbt\u{1E}h1"
  assert_true(
    new_fp != @context.stable_hash(old_fp_payload),
    msg="stale page-json@1 fingerprint differs from the current PageJson one",
  )
  let old_combined_fp_payload = "moonwiki-page-fingerprint@1\u{1E}page-json@1+citation-render@1\u{1E}m\u{1E}p\u{1E}en\u{1E}overview\u{1E}Overview\u{1E}root\u{1F}src/a.mbt\u{1E}h1"
  assert_true(
    new_fp != @context.stable_hash(old_combined_fp_payload),
    msg="previous combined protocol token yields a different page fingerprint (ADR-013/014)",
  )
  let new_fp_payload = "moonwiki-page-fingerprint@1\u{1E}page-json@1+citation-render@1+structure@2\u{1E}m\u{1E}p\u{1E}en\u{1E}overview\u{1E}Overview\u{1E}root\u{1F}src/a.mbt\u{1E}h1"
  assert_true(
    new_fp == @context.stable_hash(new_fp_payload),
    msg="page fingerprint payload carries the combined protocol token",
  )
}

///|
test "publish gate: stale page-json@1 provenance is regenerated under the new protocol" {
  let baseline = pg_dry_run_report()
  let stale_fp = "page-json@1:old"
  let current_fp = pg_fingerprint_for_page(
    baseline,
    "overview",
    @document.OutputFormat::PageJson,
  )
  assert_true(
    current_fp != stale_fp,
    msg="stale fingerprint differs from current",
  )
  let provenance = pg_provenance_from_plan(baseline, Some(stale_fp))
  let model = PgPageModel::make(pg_model_caps())
  let services = @usecases.Services::make(
    pg_git(pg_repo_files()),
    model,
    pg_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let options = @usecases.IncrementalUpdateOptions::make(
    pg_options(),
    provenance,
    Some(@usecases.plan_structural_hash(baseline.plan)),
    true,
    false,
  )
  let report = pg_must(
    @usecases.update_incremental(
      services,
      options,
      @spi.FakeCancellationToken::make(),
    ),
    "stale protocol incremental update",
  )
  assert_true(!report.no_change, msg="stale protocol state is not a no-op")
  assert_true(
    !pg_contains(report.preserved, "overview"),
    msg="the stale page is not preserved silently",
  )
  assert_true(
    report.regenerated.length() == 1,
    msg="the stale page was regenerated",
  )
  let page = report.regenerated[0]
  assert_true(
    page.success && page.validation_ok,
    msg="regenerated page is valid",
  )
  assert_true(page.references_checked, msg="references (incl. audit) ran")
  assert_true(model.recorded.length() == 1, msg="exactly one model call")
  let outcome = match pg_outcome_for(report, "overview") {
    Some(o) => o
    None => abort("missing overview outcome")
  }
  assert_true(
    outcome.status_token == "generated",
    msg="outcome is generated: " + outcome.status_token,
  )
  assert_true(
    outcome.generation_fingerprint == Some(current_fp),
    msg="outcome records the new protocol fingerprint",
  )
  assert_true(
    outcome.generation_fingerprint != Some(stale_fp),
    msg="stale fingerprint is replaced",
  )
  assert_true(
    outcome.last_generated_hash is Some(_),
    msg="regenerated page records its content hash",
  )
  let rendered = match report.report {
    Some(r) => r
    None => abort("regenerated update must produce a report")
  }
  assert_true(
    rendered.validation().not_run().length() == 0,
    msg="regenerated page reports no not_run families",
  )
  assert_true(
    rendered.validation().total_errors() == 0L,
    msg="regenerated page has zero blocking errors",
  )
}

///|
test "publish gate: old markdown-fallback state and Markdown output are withheld, not preserved" {
  let baseline = pg_dry_run_report()
  let old_md_fp = pg_fingerprint_for_page(
    baseline,
    "overview",
    @document.OutputFormat::Markdown,
  )
  let current_fp = pg_fingerprint_for_page(
    baseline,
    "overview",
    @document.OutputFormat::PageJson,
  )
  assert_true(
    old_md_fp != current_fp,
    msg="historical Markdown fingerprint differs from the current protocol",
  )
  let provenance = pg_provenance_from_plan(baseline, Some(old_md_fp))
  let script : Array[@spi.ModelResponse] = [
    pg_model_resp("# Overview\n\nOld Markdown fallback body.\n"),
    pg_model_resp("# Overview\n\nOld Markdown fallback body.\n"),
  ]
  let model = @spi.RecordingModelProvider::make(pg_model_caps(), script)
  let services = @usecases.Services::make(
    pg_git(pg_repo_files()),
    model,
    pg_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let options = @usecases.IncrementalUpdateOptions::make(
    pg_options(),
    provenance,
    Some(@usecases.plan_structural_hash(baseline.plan)),
    true,
    false,
  )
  let report = pg_must(
    @usecases.update_incremental(
      services,
      options,
      @spi.FakeCancellationToken::make(),
    ),
    "old Markdown state incremental update",
  )
  assert_true(!report.no_change, msg="old Markdown state is not a no-op")
  assert_true(
    !pg_contains(report.preserved, "overview"),
    msg="the old Markdown page is not preserved",
  )
  assert_true(
    !pg_contains(report.manual_preserved, "overview"),
    msg="the old Markdown page is not silently kept as a manual edit",
  )
  // ADR-022/059: one initial request plus up to two adaptive correction
  // retries within the three-round budget.
  assert_true(
    @spi.RecordingModelProvider::recorded_count(model) == 3,
    msg="the stale page was attempted three times (initial + two corrections)",
  )
  assert_true(
    report.regenerated.length() == 1,
    msg="the stale page was retried",
  )
  let page = report.regenerated[0]
  assert_true(!page.success, msg="Markdown output is not accepted")
  assert_true(!page.validation_ok, msg="Markdown output is not valid")
  assert_true(
    page.markdown ==
    "<!-- generation failed: output withheld: malformed-json -->",
    msg="placeholder replaces the old Markdown body: " + page.markdown,
  )
  assert_true(
    !page.markdown.contains("Old Markdown fallback body"),
    msg="old Markdown text is not published",
  )
  assert_true(
    page.ir_json is None,
    msg="no IR sidecar for a withheld Markdown body",
  )
  assert_true(
    pg_contains(report.failed, "overview"),
    msg="the page is reported as failed",
  )
  assert_true(
    pg_contains(report.warnings, "model output withheld (malformed-json)"),
    msg="old Markdown output is withheld as malformed-json",
  )
  let outcome = match pg_outcome_for(report, "overview") {
    Some(o) => o
    None => abort("missing overview outcome")
  }
  assert_true(
    outcome.status_token == "failed",
    msg="outcome is failed: " + outcome.status_token,
  )
}

///|
test "publish gate: incremental update records audit-withheld pages as failed outcomes" {
  let baseline = pg_dry_run_report()
  // Stale protocol fingerprint forces the incremental path to regenerate the
  // root page; the model then returns a leaky PageIr whose rendered-citation
  // audit fails, so the page must be withheld as a failed outcome.
  let provenance = pg_provenance_from_plan(baseline, Some("page-json@1:old"))
  let model = PgPageModel::make_leaky_overview(pg_model_caps())
  let services = @usecases.Services::make(
    pg_git(pg_repo_files()),
    model,
    pg_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let options = @usecases.IncrementalUpdateOptions::make(
    pg_options(),
    provenance,
    Some(@usecases.plan_structural_hash(baseline.plan)),
    true,
    false,
  )
  let report = pg_must(
    @usecases.update_incremental(
      services,
      options,
      @spi.FakeCancellationToken::make(),
    ),
    "audit-withheld incremental update",
  )
  // ADR-022/059: initial request + up to two adaptive correction retries for
  // the leaky page within the three-round budget.
  assert_true(
    model.recorded.length() == 3,
    msg="three model calls: initial + two corrections",
  )
  assert_true(!report.no_change, msg="the audit-withheld run is not a no-op")
  assert_true(report.partial, msg="a withheld page makes the run partial")
  assert_true(
    pg_contains(report.failed, "overview"),
    msg="report.failed records the audit-withheld page",
  )
  assert_true(
    report.failed.length() == 1,
    msg="the withheld page is recorded once in report.failed",
  )
  assert_true(
    !pg_contains(report.preserved, "overview"),
    msg="the audit-withheld page is not preserved",
  )
  assert_true(
    !pg_contains(report.manual_preserved, "overview"),
    msg="the audit-withheld page is not kept as a manual edit",
  )
  assert_true(
    report.regenerated.length() == 1,
    msg="the attempted page is in regenerated",
  )
  let page = report.regenerated[0]
  assert_true(page.page_id == "overview", msg="the root page was attempted")
  assert_true(!page.success, msg="audit-withheld page is not accepted")
  assert_true(!page.validation_ok, msg="audit failure clears validation_ok")
  assert_true(
    page.markdown ==
    "<!-- generation failed: output withheld: validation-failed -->",
    msg="placeholder replaces the raw body: " + page.markdown,
  )
  assert_true(
    !page.markdown.contains("本仓库是发布门禁测试夹具"),
    msg="model prose is not published",
  )
  assert_true(page.ir_json is None, msg="withheld page writes no IR sidecar")
  assert_true(page.references_checked, msg="references (incl. audit) ran")
  assert_true(page.contract_checked, msg="contract ran before withholding")
  let mut saw_audit_error = false
  for item in page.validation_items {
    if item.category() == @reporting.ValidationCategory::References &&
      item.code() == "citation_id_leaked" &&
      item.severity() == @reporting.ValidationSeverity::Error {
      saw_audit_error = true
    }
  }
  assert_true(
    saw_audit_error,
    msg="citation_id_leaked is preserved in validation_items",
  )
  // The outcome is recorded once as failed by the withholding branch; the
  // trailing fallback loop must not append a second pending outcome.
  let mut overview_outcomes = 0
  let mut outcome_status = ""
  for outcome in report.page_outcomes {
    if outcome.page_id == "overview" {
      overview_outcomes = overview_outcomes + 1
      outcome_status = outcome.status_token
    }
  }
  assert_true(
    overview_outcomes == 1,
    msg="exactly one outcome is recorded for the withheld page: " +
      overview_outcomes.to_string(),
  )
  assert_true(
    outcome_status == "failed",
    msg="the withheld page outcome is failed, not pending: " + outcome_status,
  )
  assert_true(
    report.page_outcomes.length() == report.included.length(),
    msg="one outcome per included page",
  )
  assert_true(
    pg_contains(report.warnings, "model output withheld (validation-failed)"),
    msg="the incremental gate reports validation-failed",
  )
  let rendered = match report.report {
    Some(r) => r
    None => abort("audit-withheld update must produce a report")
  }
  let validation = rendered.validation()
  assert_true(
    validation.not_run().length() == 0,
    msg="all validation families executed on the withheld page",
  )
  assert_true(
    validation.counts(@reporting.ValidationCategory::References).errors() >= 1,
    msg="the audit leak is counted under references in report.json",
  )
  let mut report_audit_items = 0
  for item in validation.items() {
    if item.code() == "citation_id_leaked" &&
      item.category() == @reporting.ValidationCategory::References {
      report_audit_items = report_audit_items + 1
    }
  }
  assert_true(
    report_audit_items >= 1,
    msg="citation_id_leaked reaches the report validation items",
  )
}
