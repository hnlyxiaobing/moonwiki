// ADR-023 L1 tests: editorial planner integration in generate (accepted,
// fallback, reuse, dry-run, determinism) with offline scripted models only.

///|
fn ed_list_has(items : Array[String], value : String) -> Bool {
  for item in items {
    if item == value {
      return true
    }
  }
  false
}

///|
struct EditorialTestModel {
  caps : @spi.ModelCapabilities
  plan_text : String
  plan_truncated : Bool
  plan_calls : Array[Int32]
  page_calls : Array[Int32]
  plan_requests : Array[@spi.ModelRequest]
}

///|
fn EditorialTestModel::make(
  caps : @spi.ModelCapabilities,
  plan_text : String,
) -> EditorialTestModel {
  EditorialTestModel::{
    caps,
    plan_text,
    plan_truncated: false,
    plan_calls: [0],
    page_calls: [0],
    plan_requests: [],
  }
}

///|
fn EditorialTestModel::with_truncated_plan(
  self : EditorialTestModel,
) -> EditorialTestModel {
  { ..self, plan_truncated: true, }
}

///|
fn EditorialTestModel::plan_call_count(self : EditorialTestModel) -> Int32 {
  self.plan_calls[0]
}

///|
fn EditorialTestModel::page_call_count(self : EditorialTestModel) -> Int32 {
  self.page_calls[0]
}

///|
impl @spi.ModelProvider for EditorialTestModel with fn capabilities(
  self : EditorialTestModel,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for EditorialTestModel with fn[
  T : @spi.CancellationToken,
] complete(self : EditorialTestModel, request : @spi.ModelRequest, cancel : T) -> Result[
  @spi.ModelResponse,
  @spi.SpiError,
] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  let is_plan = request.schema() == Some("moonwiki-editorial-plan@1")
  if is_plan {
    self.plan_calls[0] = self.plan_calls[0] + 1
    self.plan_requests.push(request)
    let usage = must_spi(@spi.Usage::make(120, 40, 160), "plan usage")
    let finish = if self.plan_truncated {
      @spi.FinishReason::Length
    } else {
      @spi.FinishReason::Stop
    }
    Ok(
      @spi.ModelResponse::make(
        if self.plan_truncated {
          "{\"schema\":\"moonwiki-editorial-plan@1\",\"decisions\":["
        } else {
          self.plan_text
        },
        finish,
        usage,
        false,
      ),
    )
  } else {
    self.page_calls[0] = self.page_calls[0] + 1
    let user = if request.messages().length() >= 2 {
      request.messages()[1].content()
    } else {
      ""
    }
    let usage = must_spi(@spi.Usage::make(100, 50, 150), "page usage")
    Ok(
      @spi.ModelResponse::make(
        protocol_json_page(user),
        @spi.FinishReason::Stop,
        usage,
        false,
      ),
    )
  }
}

///|
fn ed_app_files(names : Array[String]) -> Array[@spi.FakeFile] {
  let files : Array[@spi.FakeFile] = []
  for name in names {
    files.push(
      gen_file(
        "packages/" + name + "/package.json",
        "{\"name\":\"" + name + "\",\"description\":\"Package " + name + "\"}\n",
      ),
    )
    files.push(
      gen_file(
        "packages/" + name + "/README.md",
        "Module " + name + " README summary.\n",
      ),
    )
    let mut i = 0
    while i < 3 {
      files.push(
        gen_file(
          "packages/" + name + "/src/f" + i.to_string() + ".mbt",
          "pub fn " + name + "_f" + i.to_string() + "() -> Int { 1 }\n",
        ),
      )
      i = i + 1
    }
  }
  files
}

///|
fn ed_selection_response(include_ids : Array[String]) -> String {
  let mut out = "{\"schema\":\"moonwiki-editorial-plan@1\",\"decisions\":["
  let mut first = true
  for name in ["p1", "p2", "p3"] {
    let unit_id = "pkg:packages/" + name
    let mut keep = false
    for wanted in include_ids {
      if wanted == unit_id {
        keep = true
      }
    }
    if !first {
      out = out + ","
    }
    first = false
    out = out + "{\"unit_id\":\"" + unit_id + "\",\"action\":\""
    if keep {
      out = out + "include\",\"reason_code\":\"core\""
    } else {
      out = out + "omit\",\"reason_code\":\"other\""
    }
    out = out + "}"
  }
  out + "],\"suggested_page_count\":3}"
}

///|
fn ed_llm_options(planning : @plan.PlanningMode) -> @usecases.GenerateOptions {
  let o = base_options()
  { ..o, planning, }
}

///|
fn ed_llm_options_with(
  planning : @plan.PlanningMode,
  previous : @plan.EditorialPlan,
) -> @usecases.GenerateOptions {
  let o = base_options()
  { ..o, planning, previous_editorial_plan: Some(previous), }
}

///|
test "ADR-023 generate accepts an editorial plan and attaches the summary" {
  let files = ed_app_files(["p1", "p2", "p3"])
  let git = must_spi(@spi.FakeGitAccess::make(files, None, None), "fake git")
  let model = EditorialTestModel::make(
    model_caps(),
    ed_selection_response(["pkg:packages/p1"]),
  )
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let cancel = @spi.FakeCancellationToken::make()
  let options = ed_llm_options(@plan.PlanningMode::Llm)
  let report = must(
    @usecases.generate(services, options, cancel),
    "generate ok",
  )
  assert_true(model.plan_call_count() == 1, msg="one planning call")
  assert_true(model.page_call_count() > 0, msg="pages were generated")
  match report.editorial_plan {
    Some(plan) =>
      assert_true(
        plan.action_for("pkg:packages/p1") == Some(Include),
        msg="plan accepted p1",
      )
    None => assert_true(false, msg="expected accepted editorial plan")
  }
  let mut p1_deep = false
  let mut p2_deep = false
  let mut p3_deep = false
  for page in report.plan.pages() {
    let root = page.package_root().to_string()
    if page.included() && !page.is_other_modules_index() {
      if root == "packages/p1" {
        p1_deep = true
      }
      if root == "packages/p2" {
        p2_deep = true
      }
      if root == "packages/p3" {
        p3_deep = true
      }
    }
  }
  assert_true(p1_deep, msg="p1 has a deep page")
  assert_true(!p2_deep && !p3_deep, msg="p2/p3 omitted from deep pages")
  let listed = @plan.listed_package_roots(report.plan)
  assert_true(ed_list_has(listed, "packages/p2"), msg="p2 listed in index")
  assert_true(ed_list_has(listed, "packages/p3"), msg="p3 listed in index")
  assert_true(
    @plan.package_visibility(report.plan).is_complete(),
    msg="visibility complete",
  )
  let report_obj = match report.report {
    Some(r) => r
    None => abort("expected report")
  }
  let summary = match report_obj.editorial_planning() {
    Some(s) => s
    None => abort("expected editorial planning summary")
  }
  assert_true(summary.mode() == "llm", msg="mode llm")
  assert_true(summary.outcome() == "accepted", msg="outcome accepted")
  assert_true(summary.candidate_count() == 3, msg="three candidates")
  assert_true(summary.selected_count() == 1, msg="one selected")
  assert_true(summary.omitted_count() == 2, msg="two omitted")
  assert_true(
    summary.planner_input_tokens() == 120L,
    msg="planner input tokens",
  )
  assert_true(
    summary.planner_output_tokens() == 40L,
    msg="planner output tokens",
  )
  assert_true(
    report_obj.to_json().contains("\"editorial_planning\":{\"mode\":\"llm\""),
    msg="report JSON carries editorial_planning",
  )
  // Planner request carries the fenced untrusted candidate metadata only.
  assert_true(model.plan_requests.length() == 1, msg="recorded plan request")
  let req = model.plan_requests[0]
  assert_true(req.messages().length() == 2, msg="system + user messages")
  let user_text = req.messages()[1].content()
  assert_true(
    user_text.contains("<<<MOONWIKI_UNTRUSTED_PLAN_DATA>>>"),
    msg="fence",
  )
  assert_true(user_text.contains("pkg:packages/p1"), msg="unit id offered")
}

///|
test "ADR-023 invalid or truncated proposal falls back deterministically" {
  let files = ed_app_files(["p1", "p2", "p3"])
  let git = must_spi(@spi.FakeGitAccess::make(files, None, None), "fake git")
  let model = EditorialTestModel::make(model_caps(), "not json")
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let cancel = @spi.FakeCancellationToken::make()
  let options = ed_llm_options(@plan.PlanningMode::Llm)
  let report = must(
    @usecases.generate(services, options, cancel),
    "fallback ok",
  )
  assert_true(model.plan_call_count() == 1, msg="one planning attempt")
  assert_true(report.editorial_plan is None, msg="no editorial plan persisted")
  let mut has_fallback_warning = false
  for w in report.warnings {
    if w.contains("editorial planner fallback (malformed-json)") {
      has_fallback_warning = true
    }
  }
  assert_true(has_fallback_warning, msg="fallback warning present")
  let mut p2_deep = false
  for page in report.plan.pages() {
    if page.included() && page.package_root().to_string() == "packages/p2" {
      p2_deep = true
    }
  }
  assert_true(p2_deep, msg="deterministic fallback includes all packages")
  let report_obj = match report.report {
    Some(r) => r
    None => abort("expected report")
  }
  let summary = match report_obj.editorial_planning() {
    Some(s) => s
    None => abort("expected fallback summary")
  }
  assert_true(summary.outcome() == "fallback", msg="outcome fallback")
  assert_true(
    summary.fallback_reason() == Some("malformed-json"),
    msg="reason token",
  )
  // Truncated response also falls back with a stable reason.
  let model2 = EditorialTestModel::make(model_caps(), "").with_truncated_plan()
  let git2 = must_spi(@spi.FakeGitAccess::make(files, None, None), "fake git2")
  let services2 = @usecases.Services::make(
    git2,
    model2,
    @spi.RecordingEmbeddingProvider::make(emb_caps(), []),
    @spi.RecordingProgressSink::make(),
  )
  let report2 = must(
    @usecases.generate(services2, options, @spi.FakeCancellationToken::make()),
    "truncated fallback ok",
  )
  let report_obj2 = match report2.report {
    Some(r) => r
    None => abort("expected report2")
  }
  let summary2 = match report_obj2.editorial_planning() {
    Some(s) => s
    None => abort("expected summary2")
  }
  assert_true(
    summary2.fallback_reason() == Some("truncated"),
    msg="truncated reason",
  )
}

///|
test "ADR-023 dry-run never calls the planner model" {
  let files = ed_app_files(["p1", "p2", "p3"])
  let git = must_spi(@spi.FakeGitAccess::make(files, None, None), "fake git")
  let model = EditorialTestModel::make(model_caps(), "not json")
  let services = @usecases.Services::make(
    git,
    model,
    @spi.RecordingEmbeddingProvider::make(emb_caps(), []),
    @spi.RecordingProgressSink::make(),
  )
  let o = ed_llm_options(@plan.PlanningMode::Llm)
  let dry = { ..o, dry_run: true, }
  let report = must(
    @usecases.generate(services, dry, @spi.FakeCancellationToken::make()),
    "dry-run ok",
  )
  assert_true(model.plan_call_count() == 0, msg="dry-run makes zero plan calls")
  assert_true(
    model.page_call_count() == 0,
    msg="dry-run makes zero model calls",
  )
  let mut saw_skip = false
  for w in report.warnings {
    if w.contains("editorial planner skipped (no-model-call)") {
      saw_skip = true
    }
  }
  assert_true(saw_skip, msg="dry-run skip warning")
}

///|
test "ADR-023 matching persisted plan is reused without a model call" {
  let files = ed_app_files(["p1", "p2", "p3"])
  let git = must_spi(@spi.FakeGitAccess::make(files, None, None), "fake git")
  let model = EditorialTestModel::make(
    model_caps(),
    ed_selection_response(["pkg:packages/p1"]),
  )
  let services = @usecases.Services::make(
    git,
    model,
    @spi.RecordingEmbeddingProvider::make(emb_caps(), []),
    @spi.RecordingProgressSink::make(),
  )
  let options = ed_llm_options(@plan.PlanningMode::Llm)
  let first = must(
    @usecases.generate(services, options, @spi.FakeCancellationToken::make()),
    "first generate",
  )
  let accepted = match first.editorial_plan {
    Some(plan) => plan
    None => abort("expected accepted plan")
  }
  // Second run: model would return malformed data if called; reuse must win.
  let model2 = EditorialTestModel::make(model_caps(), "not json")
  let git2 = must_spi(@spi.FakeGitAccess::make(files, None, None), "fake git2")
  let services2 = @usecases.Services::make(
    git2,
    model2,
    @spi.RecordingEmbeddingProvider::make(emb_caps(), []),
    @spi.RecordingProgressSink::make(),
  )
  let reuse_options = ed_llm_options_with(@plan.PlanningMode::Llm, accepted)
  let second = must(
    @usecases.generate(
      services2,
      reuse_options,
      @spi.FakeCancellationToken::make(),
    ),
    "reuse generate",
  )
  assert_true(model2.plan_call_count() == 0, msg="reuse avoids model call")
  assert_true(
    second.editorial_plan == Some(accepted),
    msg="plan carried forward",
  )
  let report_obj = match second.report {
    Some(r) => r
    None => abort("expected report")
  }
  let summary = match report_obj.editorial_planning() {
    Some(s) => s
    None => abort("expected summary")
  }
  assert_true(summary.outcome() == "reused", msg="outcome reused")
  assert_true(summary.selected_count() == 1, msg="reused selected count")
  // Structure change (new package p4) invalidates reuse and calls the planner.
  let files2 = ed_app_files(["p1", "p2", "p3", "p4"])
  let git3 = must_spi(@spi.FakeGitAccess::make(files2, None, None), "fake git3")
  let model3 = EditorialTestModel::make(model_caps(), "not json")
  let services3 = @usecases.Services::make(
    git3,
    model3,
    @spi.RecordingEmbeddingProvider::make(emb_caps(), []),
    @spi.RecordingProgressSink::make(),
  )
  let _ = must(
    @usecases.generate(
      services3,
      reuse_options,
      @spi.FakeCancellationToken::make(),
    ),
    "structure-change generate",
  )
  assert_true(model3.plan_call_count() == 1, msg="structure change re-plans")
}

///|
test "ADR-023 accepted planning is deterministic across identical runs" {
  let files = ed_app_files(["p1", "p2", "p3"])
  let response = ed_selection_response(["pkg:packages/p1"])
  let run_once = fn() -> @usecases.GenerateReport {
    let git = must_spi(@spi.FakeGitAccess::make(files, None, None), "fake git")
    let model = EditorialTestModel::make(model_caps(), response)
    let services = @usecases.Services::make(
      git,
      model,
      @spi.RecordingEmbeddingProvider::make(emb_caps(), []),
      @spi.RecordingProgressSink::make(),
    )
    must(
      @usecases.generate(
        services,
        ed_llm_options(@plan.PlanningMode::Llm),
        @spi.FakeCancellationToken::make(),
      ),
      "deterministic generate",
    )
  }
  let a = run_once()
  let b = run_once()
  let ra = match a.report {
    Some(r) => r
    None => abort("report a")
  }
  let rb = match b.report {
    Some(r) => r
    None => abort("report b")
  }
  assert_true(ra.report_hash() == rb.report_hash(), msg="same report hash")
  match (a.editorial_plan, b.editorial_plan) {
    (Some(pa), Some(pb)) =>
      assert_true(pa.to_json() == pb.to_json(), msg="same plan json")
    _ => assert_true(false, msg="both runs accepted")
  }
  // Deterministic mode keeps the report byte-identical without the summary key.
  let git = must_spi(@spi.FakeGitAccess::make(files, None, None), "fake git")
  let model = EditorialTestModel::make(model_caps(), response)
  let services = @usecases.Services::make(
    git,
    model,
    @spi.RecordingEmbeddingProvider::make(emb_caps(), []),
    @spi.RecordingProgressSink::make(),
  )
  let det = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "deterministic generate",
  )
  assert_true(
    model.plan_call_count() == 0,
    msg="deterministic makes no plan call",
  )
  let rd = match det.report {
    Some(r) => r
    None => abort("det report")
  }
  assert_true(
    rd.editorial_planning() is None,
    msg="no summary in deterministic mode",
  )
  assert_true(
    !rd.to_json().contains("editorial_planning"),
    msg="deterministic report JSON omits editorial_planning",
  )
}
