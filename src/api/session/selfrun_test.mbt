// Offline self-run regression on the moonwiki repository itself.
//
// Uses the real local GitCliAccess snapshot of the current worktree and an
// offline dynamic PageJson model provider grounded in each request's fenced
// evidence (ADR-010: Markdown is retired as an output protocol): no network, no
// real model, no artifact writes. It locks the self-run contracts over the
// recognised MoonBit package graph: a multi-page plan (overview plus module
// pages), per-page evidence headers, honest coverage/validation/version/commit
// reason, and no fixture or archive files in any rendered context.

///|
// ADR-025: mirror the repository's trusted `.moonwiki.toml`
// (`repository.exclude = [".qoder/**"]`) so the offline self-run tests exercise
// the same inventory narrowing as a real `mw generate .` run. `.qoder/` holds
// IDE-generated repowiki artifacts (including a multi-megabyte metadata index)
// and must never become project evidence.
fn selfrun_policy() -> @spi.InventoryPolicy {
  must_spi(
    @spi.InventoryPolicy::make([], [".qoder/**"], 20_000, 200_000_000),
    "policy",
  )
}

///|
test "offline self-run on moonwiki keeps phase-0 report and coverage honest" {
  let cwd = match @env.current_dir() {
    Some(s) => s
    None => abort("cwd unavailable")
  }
  let source = must(@session.make_local_source(cwd, ""), "root source")
  let policy = selfrun_policy()
  // ADR-010: the only publishable protocol is PageJson; the legacy Markdown
  // fixture migrates to the dynamic PageJson self-run model (evidence-grounded
  // Overview/Module pages, contract-compliant).
  let opts = @usecases.GenerateOptions::default(
    "selfrun-phase0", source, policy, "fake-model", "fake-provider", "zh", "2026-12-15T00:00:00Z",
  )
  assert_true(
    opts.output_format == @document.OutputFormat::PageJson,
    msg="self-run defaults to the PageJson protocol",
  )
  let caps = @spi.ModelCapabilities::{
    max_input_tokens: 1_000_000,
    max_output_tokens: 100_000,
    context_window: 1_000_000,
    supports_tools: true,
    supports_structured_output: false,
  }
  let model = SelfrunJsonModel::make(caps)
  let git = @git.GitCliAccess::system()
  let session = @session.Session::open(
    @session.SessionConfig::make("fake-model", "fake-provider", "zh"),
    git,
    model,
    @session.make_offline_embedding(),
  ).with_git_cli_snapshot_metadata(git)
  let report = must(session.generate(opts, rc()), "self-run generate")
  let rendered = match report.report {
    Some(r) => r
    None => abort("self-run produced no report")
  }
  let pages = rendered.pages()
  let planned = pages.planned()
  let included = report.plan.included_count()
  assert_true(included > 1, msg="multi-package plan, not overview only")
  let mut has_overview = false
  let mut has_module = false
  for id in planned {
    if id == "overview" {
      has_overview = true
    } else {
      has_module = true
    }
  }
  assert_true(has_overview, msg="canonical overview id planned")
  assert_true(has_module, msg="module pages planned from moon.pkg roots")
  assert_true(
    pages.written().length() == included,
    msg="every included page is written: written=" +
      pages.written().length().to_string() +
      " included=" +
      included.to_string() +
      " failed=" +
      pages.failed().length().to_string(),
  )
  let evidence = pages.evidence()
  assert_true(
    evidence.length() == included,
    msg="one page evidence entry per included page",
  )
  let mut overview_evidence = evidence[0]
  let mut found_overview = false
  for ev in evidence {
    if ev.page_id() == "overview" {
      overview_evidence = ev
      found_overview = true
    }
  }
  assert_true(found_overview, msg="overview evidence present")
  assert_true(overview_evidence.top_k() == 32, msg="architecture top_k")
  assert_true(
    overview_evidence.budget_chars() == 48000,
    msg="architecture budget",
  )
  assert_true(
    overview_evidence.evidence_ids().length() > 0,
    msg="root page records selected evidence ids",
  )
  // ADR-015: on the contracted moonwiki self-run the synthetic other-modules
  // index page is included without a model call, so the request count equals
  // the included pages minus that deterministic index page.
  let mut index_included = false
  for plan_page in report.plan.pages() {
    if plan_page.is_other_modules_index() && plan_page.included() {
      index_included = true
    }
  }
  let requests = model.recorded
  let expected_requests = included - (if index_included { 1 } else { 0 })
  assert_true(
    requests.length() == expected_requests,
    msg="one offline model request per model-generated included page",
  )
  for request in requests {
    let user = if request.messages().length() >= 2 {
      request.messages()[1].content()
    } else {
      ""
    }
    assert_true(
      user.contains("MOONWIKI_UNTRUSTED_EVIDENCE"),
      msg="context pack uses the fenced evidence format",
    )
    assert_true(
      user.contains(" lines=") && user.contains(" lang="),
      msg="evidence header carries lines and lang metadata",
    )
    let mut forbidden_path = ""
    for raw in user.split("\n") {
      let line = raw.to_owned()
      if !line.has_prefix("<<<MOONWIKI_UNTRUSTED_EVIDENCE id=") {
        continue
      }
      for part in line.split(" ") {
        let token = part.to_owned()
        if token.has_prefix("path=") {
          let path = token[5:token.length()].to_owned()
          if path.has_prefix("scripts/testdata/") ||
            path.has_prefix("docs/tasks/") ||
            path.has_prefix(".dsh/") ||
            path.has_prefix(".qoder/") {
            if forbidden_path.length() == 0 {
              forbidden_path = path
            }
          }
        }
      }
    }
    assert_true(
      forbidden_path.length() == 0,
      msg="self-run context excludes fixture and archive evidence paths: " +
        forbidden_path,
    )
  }
  let cov = rendered.coverage()
  assert_true(cov.eligible() > 0, msg="eligible files counted")
  assert_true(cov.analyzed() > 0, msg="page evidence is analyzed")
  assert_true(
    cov.indexed() >= cov.analyzed(),
    msg="indexed covers at least analyzed",
  )
  assert_true(cov.uncovered() > 0, msg="uncovered is not a false zero")
  assert_true(
    cov.uncovered() == cov.eligible() - cov.analyzed() - cov.skipped(),
    msg="coverage counts stay consistent",
  )
  assert_true(
    cov.uncovered_entries().length() == cov.uncovered(),
    msg="uncovered entries explain every uncovered file",
  )
  let validation = rendered.validation()
  assert_true(validation.total_errors() == 0L, msg="no validation errors")
  // ADR-012 §C: a structurally unavoidable small-scope source exemption is
  // recorded in the page result (`source_exemption`) instead of an advisory
  // warning, so generate and `validate --strict` agree. No warning may remain.
  assert_true(
    validation.total_warnings() == 0L,
    msg="small scopes carry no unavoidable source warning",
  )
  assert_true(
    validation.items().length() == 0,
    msg="no validation findings remain for the offline self-run",
  )
  assert_true(
    rendered.to_json().contains("\"not_run\":[]"),
    msg="all validation families ran under PageJson",
  )
  assert_true(
    rendered.tool_version() == "moonwiki 0.1.7",
    msg="default tool version matches the 0.1.7 release candidate",
  )
  // ADR-031: a local path that is a Git repository keeps its resolved HEAD
  // commit instead of degrading to `local-directory-no-commit`.
  match rendered.commit() {
    Some(commit) => {
      assert_true(
        commit.length() > 0,
        msg="local git source keeps resolved commit",
      )
      assert_true(
        commit != "local-directory-no-commit",
        msg="resolved commit is not the local-directory sentinel",
      )
    }
    None => abort("local git source must record its resolved HEAD commit")
  }
  assert_true(
    rendered.commit_reason() == None,
    msg="resolved commit has no absent-commit reason",
  )
  session.close()
}

///|
/// Distinct `(path, first evidence id)` pairs from fenced evidence headers.
fn selfrun_evidence_bindings(user : String) -> Array[(String, String)] {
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
/// Page id the prompt asks the model to generate ("overview" for the root).
fn selfrun_page_id(user : String) -> String {
  let prefix = "Generate the wiki page for package: "
  for raw in user.split("\n") {
    let line = raw.to_owned()
    if line.has_prefix(prefix) {
      let root = line[prefix.length():line.length()].to_owned()
      if root.length() == 0 {
        return "overview"
      }
      return root
    }
  }
  "overview"
}

///|
/// Deterministic filler long enough for every DocKind minimum body length.
fn selfrun_contract_padding() -> String {
  let mut out = ""
  let mut i = 0
  while i < 9000 {
    out = out + "x"
    i = i + 1
  }
  out
}

///|
/// Required H2 sections parsed from the page-contract prompt, so the fixture
/// follows the planner's DocKind (Overview/Module/Layer/Flow/Api/...).
fn selfrun_prompt_sections(user : String) -> Array[String] {
  let marker = "Use exactly these H2 sections in this order: "
  let fallback : Array[String] = [
    "项目概览", "核心组件", "快速开始",
  ]
  match user.find(marker) {
    None => fallback
    Some(pos) => {
      let rest = user[pos + marker.length():]
      match rest.find("。") {
        None => fallback
        Some(end) => {
          let list = rest[:end].to_owned()
          let sections : Array[String] = []
          for raw in list.split("、") {
            let section = raw.trim().to_owned()
            if section.length() > 0 {
              sections.push(section)
            }
          }
          if sections.length() == 0 {
            fallback
          } else {
            sections
          }
        }
      }
    }
  }
}

///|
/// Build a strict PageIr JSON page citing up to five distinct sources found in
/// the fenced evidence headers of `user`, filling every required section the
/// prompt declares with enough deterministic filler.
fn selfrun_json_page(user : String) -> String {
  let bindings = selfrun_evidence_bindings(user)
  let sections = selfrun_prompt_sections(user)
  let mut blocks = "{\"type\":\"heading\",\"level\":1,\"text\":\"Overview\"}"
  let mut si = 0
  while si < sections.length() {
    let section = sections[si]
    blocks = blocks +
      ",{\"type\":\"heading\",\"level\":2,\"text\":\"" +
      section +
      "\"}"
    if si == 0 {
      blocks = blocks +
        ",{\"type\":\"paragraph\",\"text\":\"Offline JSON self-run body. " +
        selfrun_contract_padding() +
        "\"}"
      let mut cited = 0
      for pair in bindings {
        if cited >= 5 {
          break
        }
        blocks = blocks +
          ",{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"Cited source " +
          cited.to_string() +
          ".\",\"evidence_ids\":[\"" +
          pair.1 +
          "\"]}"
        cited = cited + 1
      }
    } else {
      blocks = blocks +
        ",{\"type\":\"paragraph\",\"text\":\"" +
        section +
        "说明。" +
        selfrun_contract_padding() +
        "\"}"
    }
    si = si + 1
  }
  "{\"schema_version\":1,\"page_id\":\"" +
  selfrun_page_id(user) +
  "\",\"confidence\":\"high\",\"blocks\":[" +
  blocks +
  "]}"
}

///|
/// Offline provider for the JSON self-run: answers with PageIr JSON grounded
/// in the request's fenced evidence ids and records the request.
struct SelfrunJsonModel {
  caps : @spi.ModelCapabilities
  recorded : Array[@spi.ModelRequest]
}

///|
fn SelfrunJsonModel::make(caps : @spi.ModelCapabilities) -> SelfrunJsonModel {
  SelfrunJsonModel::{ caps, recorded: [], }
}

///|
impl @spi.ModelProvider for SelfrunJsonModel with fn capabilities(
  self : SelfrunJsonModel,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for SelfrunJsonModel with fn[T : @spi.CancellationToken] complete(
  self : SelfrunJsonModel,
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
  Ok(
    @spi.ModelResponse::make(
      selfrun_json_page(user),
      @spi.FinishReason::Stop,
      usage,
      false,
    ),
  )
}

///|
/// Analyze the package graph of the current moonwiki worktree using the real
/// local Git snapshot and no model/network access.
fn selfrun_graph() -> @graph.PackageGraph {
  let cwd = match @env.current_dir() {
    Some(s) => s
    None => abort("cwd unavailable")
  }
  let source = must(@session.make_local_source(cwd, ""), "root source")
  let policy = selfrun_policy()
  let git = @git.GitCliAccess::system()
  let handle = must_spi(
    git.prepare(source, policy, @spi.FakeCancellationToken::make()),
    "prepare",
  )
  let snapshot = must_spi(git.snapshot_of(handle), "snapshot")
  let manifests : Array[@graph.ManifestText] = []
  for entry in snapshot.entries() {
    if !entry.eligible() {
      continue
    }
    let path = entry.path().to_string()
    match @graph.ManifestKind::from_path(path) {
      None => continue
      Some(_) => ()
    }
    match git.read(handle, path, 262144) {
      Err(_) => continue
      Ok(view) => {
        let text = @encoding/utf8.decode_lossy(
          Bytes::from_array(view.content()),
        )
        manifests.push(@graph.ManifestText::make(entry.path(), text))
      }
    }
  }
  let input = match @graph.GraphInput::make(snapshot, manifests) {
    Ok(i) => i
    Err(e) => abort("graph input: " + e.message())
  }
  @graph.analyze(input)
}

///|
test "offline self-repository graph recognizes moon.pkg packages and import edges" {
  let graph = selfrun_graph()
  assert_true(graph.node_count() > 1, msg="multi-package graph")
  let mut moon_pkg_nodes = 0
  for node in graph.nodes() {
    if node.manifest() == Some(@graph.ManifestKind::MoonPkg) {
      moon_pkg_nodes = moon_pkg_nodes + 1
    }
  }
  assert_true(moon_pkg_nodes > 1, msg="moon.pkg package roots recognized")
  assert_true(graph.edge_count() > 0, msg="moon.pkg imports produce edges")
  let mut has_usecases_to_graph = false
  for edge in graph.edges() {
    if edge.from().to_string() == "src/app/usecases" &&
      edge.to().to_string() == "src/core/graph" {
      has_usecases_to_graph = true
    }
  }
  assert_true(
    has_usecases_to_graph,
    msg="src/app/usecases -> src/core/graph edge resolved",
  )
  for warning in graph.warnings() {
    assert_true(
      warning.code() != "malformed_manifest",
      msg="no malformed moon.pkg manifests: " + warning.message(),
    )
    assert_true(
      warning.code() != "unresolved_dependency",
      msg="no unresolved internal imports: " + warning.message(),
    )
    assert_true(
      warning.code() != "missing_manifest_text",
      msg="no missing manifest text: " + warning.message(),
    )
  }
}

///|
test "offline JSON self-run cites five distinct selected sources and checks references" {
  let cwd = match @env.current_dir() {
    Some(s) => s
    None => abort("cwd unavailable")
  }
  let source = must(@session.make_local_source(cwd, ""), "root source")
  let policy = selfrun_policy()
  let opts = @usecases.GenerateOptions::default(
    "selfrun-json", source, policy, "fake-model", "fake-provider", "zh", "2026-12-15T00:00:00Z",
  )
  assert_true(
    opts.output_format == @document.OutputFormat::PageJson,
    msg="self-run uses the default PageJson protocol",
  )
  let caps = @spi.ModelCapabilities::{
    max_input_tokens: 1_000_000,
    max_output_tokens: 100_000,
    context_window: 1_000_000,
    supports_tools: true,
    supports_structured_output: false,
  }
  let model = SelfrunJsonModel::make(caps)
  let git = @git.GitCliAccess::system()
  let session = @session.Session::open(
    @session.SessionConfig::make("fake-model", "fake-provider", "zh"),
    git,
    model,
    @session.make_offline_embedding(),
  ).with_git_cli_snapshot_metadata(git)
  let report = must(session.generate(opts, rc()), "JSON self-run generate")
  assert_true(
    report.output_format == @document.OutputFormat::PageJson,
    msg="report records PageJson",
  )
  let state = match
    @session.generate_workspace_state(
      report,
      "fake-model",
      "fake-provider",
      "zh",
      None,
    ) {
    Ok(s) => s
    Err(e) => abort("self-run state build failed: " + e.message())
  }
  assert_true(
    state.prompt_version == "page-json@1+citation-render@1+structure@2",
    msg="self-run state records the combined protocol token including structure@2 (ADR-013/014)",
  )
  assert_true(
    state.prompt_version == @session.workspace_state_prompt_version,
    msg="self-run state token matches the workspace state protocol constant",
  )
  let mut saw_fallback = false
  for warning in report.warnings {
    if warning.contains("output format markdown fallback") {
      saw_fallback = true
    }
  }
  assert_true(!saw_fallback, msg="no Markdown fallback warning")
  let planned_count = report.plan.included_count()
  assert_true(planned_count > 1, msg="multi-package plan, not overview only")
  let mut warning_text = ""
  for warning in report.warnings {
    warning_text = warning_text + " | " + warning
  }
  assert_true(
    report.accepted_count() == planned_count,
    msg="every planned page accepted: accepted=" +
      report.accepted_count().to_string() +
      " planned=" +
      planned_count.to_string() +
      " warnings=" +
      report.warnings.length().to_string() +
      warning_text,
  )
  assert_true(
    report.pages.length() == planned_count,
    msg="one generated page per planned page",
  )
  let mut overview_page = report.pages[0]
  let mut found_overview_page = false
  for candidate in report.pages {
    assert_true(
      candidate.success && candidate.validation_ok,
      msg="page valid for " + candidate.page_id,
    )
    assert_true(
      candidate.references_checked,
      msg="references machine-checked for " + candidate.page_id,
    )
    assert_true(candidate.ir_json is Some(_), msg="IR JSON retained")
    if candidate.page_id == "overview" {
      overview_page = candidate
      found_overview_page = true
    }
  }
  assert_true(found_overview_page, msg="overview page present")
  let page = overview_page
  assert_true(page.success, msg="overview succeeded")
  assert_true(page.validation_ok, msg="references validated")
  assert_true(page.references_checked, msg="references machine-checked")
  assert_true(page.ir_json is Some(_), msg="IR JSON retained")
  assert_true(
    page.validation_items.length() == 0,
    msg="overview page needs no validation waiver",
  )
  // ADR-015: the synthetic other-modules index page is included in the
  // contracted self-run without a model request.
  let mut index_included = false
  for plan_page in report.plan.pages() {
    if plan_page.is_other_modules_index() && plan_page.included() {
      index_included = true
    }
  }
  let requests = model.recorded
  assert_true(
    requests.length() == planned_count - (if index_included { 1 } else { 0 }),
    msg="one model request per model-generated planned page",
  )
  let mut request = requests[0]
  let mut found_overview_request = false
  let mut module_requests = 0
  for candidate in requests {
    let candidate_user = if candidate.messages().length() >= 2 {
      candidate.messages()[1].content()
    } else {
      ""
    }
    if selfrun_page_id(candidate_user) == "overview" {
      request = candidate
      found_overview_request = true
    } else {
      module_requests = module_requests + 1
    }
  }
  assert_true(found_overview_request, msg="overview request present")
  assert_true(module_requests > 0, msg="module page requests present")
  assert_true(
    request.schema() == Some(@document.PAGE_IR_SCHEMA),
    msg="request carries the PageIr schema",
  )
  assert_true(
    request.messages()[0]
    .content()
    .contains("Output exactly one strict PageIr JSON object"),
    msg="request uses PageJson system prompt",
  )
  let user = request.messages()[1].content()
  assert_true(
    user.contains("strict PageIr JSON only"),
    msg="user prompt declares strict JSON protocol",
  )
  let bindings = selfrun_evidence_bindings(user)
  assert_true(
    bindings.length() >= 5,
    msg="selected evidence spans at least five distinct source paths: " +
      bindings.length().to_string(),
  )
  assert_true(
    page.markdown.contains("> **本文引用的文件**："),
    msg="overview has the cited-files header block",
  )
  assert_true(
    page.markdown.contains("**本节来源**："),
    msg="overview has section source lines",
  )
  let mut cited = 0
  for pair in bindings {
    if cited >= 5 {
      break
    }
    assert_true(
      page.markdown.contains("\"" + pair.0 + "\""),
      msg="cited source path appears in frontmatter: " + pair.0,
    )
    assert_true(
      page.markdown.contains("](../../" + pair.0 + "#L"),
      msg="cited source renders a relative line link: " + pair.0,
    )
    cited = cited + 1
  }
  let rendered = match report.report {
    Some(r) => r
    None => abort("self-run produced no report")
  }
  let validation = rendered.validation()
  assert_true(validation.total_errors() == 0L, msg="no validation errors")
  assert_true(
    rendered.to_json().contains("\"not_run\":[]"),
    msg="all five validation families ran",
  )
  assert_true(
    rendered.tool_version() == "moonwiki 0.1.7",
    msg="default tool version matches the 0.1.7 release candidate",
  )
  let cov = rendered.coverage()
  assert_true(
    cov.analyzed() >= 5,
    msg="coverage analyzed counts at least five selected source paths",
  )
  session.close()
}
