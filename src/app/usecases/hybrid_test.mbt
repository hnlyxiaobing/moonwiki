// Blackbox L0 tests for hybrid multi-slot generation, failure isolation,
// deterministic mode and additive report fields (ADR-033 Phase 3).

///|
struct HybridModel {
  caps : @spi.ModelCapabilities
  mode : String
  usage_input : Int32
  usage_output : Int32
  requests : Array[@spi.ModelRequest]
}

///|
fn HybridModel::make(
  caps : @spi.ModelCapabilities,
  mode : String,
  usage_input : Int32,
  usage_output : Int32,
) -> HybridModel {
  HybridModel::{ caps, mode, usage_input, usage_output, requests: [], }
}

///|
impl @spi.ModelProvider for HybridModel with fn capabilities(self : HybridModel) -> @spi.ModelCapabilities {
  self.caps
}

///|
/// Extract the first evidence id shown in one request user text.
fn hm_first_evidence_id(user : String) -> String {
  for line in user.split("\n") {
    let text = line.to_owned()
    if text.has_prefix("<<<MOONWIKI_UNTRUSTED_EVIDENCE id=") {
      let prefix = "<<<MOONWIKI_UNTRUSTED_EVIDENCE id="
      let rest = text[prefix.length():text.length()].to_owned()
      let mut end = 0
      while end < rest.length() && rest.at(end).to_int() != 32 {
        end = end + 1
      }
      return rest[:end].to_owned()
    }
  }
  ""
}

///|
/// Extract requested slot ids from one hybrid user text.
fn hm_slot_ids(user : String) -> Array[String] {
  let out : Array[String] = []
  for line in user.split("\n") {
    let text = line.to_owned()
    if text.has_prefix("- slot_id=") {
      let rest = text[10:text.length()].to_owned()
      let mut end = 0
      while end < rest.length() && rest.at(end).to_int() != 32 {
        end = end + 1
      }
      out.push(rest[:end].to_owned())
    }
  }
  out
}

///|
/// Build a slot JSON response for the requested slot ids in one mode.
fn hm_response(mode : String, user : String) -> String {
  let id = hm_first_evidence_id(user)
  let slots = hm_slot_ids(user)
  let mut out = "{"
  let mut i = 0
  while i < slots.length() {
    if mode == "partial" && i > 0 {
      i = i + 1
      continue
    }
    if i > 0 {
      out = out + ","
    }
    let key = "\"" + slots[i] + "\":"
    if mode == "missing_evidence" {
      out = out +
        key +
        "[{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"没有证据的陈述。\",\"evidence_ids\":[]}]"
    } else if mode == "forbidden" {
      out = out +
        key +
        "[{\"type\":\"paragraph\",\"text\":\"含 <b>HTML</b> 的非法槽位。\"}]"
    } else {
      out = out +
        key +
        "[{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"该模块的说明性总结已基于证据生成。\",\"evidence_ids\":[\"" +
        id +
        "\"]}]"
    }
    i = i + 1
  }
  out + "}"
}

///|
impl @spi.ModelProvider for HybridModel with fn[T : @spi.CancellationToken] complete(
  self : HybridModel,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  self.requests.push(request)
  let user = if request.messages().length() >= 2 {
    request.messages()[1].content()
  } else {
    ""
  }
  if self.mode == "model_error" {
    return Err(@spi.SpiError::Provider("simulated provider timeout"))
  }
  let usage = match
    @spi.Usage::make(
      self.usage_input,
      self.usage_output,
      self.usage_input + self.usage_output,
    ) {
    Ok(u) => u
    Err(_) => abort("hybrid fixture usage invalid")
  }
  if self.mode == "truncated_both" ||
    (
      self.mode == "truncated_once" &&
      request.request_id().contains(":slots:all")
    ) {
    return Ok(
      @spi.ModelResponse::make(
        "{\"partial\":[",
        @spi.FinishReason::Length,
        usage,
        false,
      ),
    )
  }
  Ok(
    @spi.ModelResponse::make(
      hm_response(self.mode, user),
      @spi.FinishReason::Stop,
      usage,
      false,
    ),
  )
}

///|
/// Run generate with one hybrid model fixture.
fn hm_run(
  files : Array[@spi.FakeFile],
  options : @usecases.GenerateOptions,
  mode : String,
) -> (@usecases.GenerateReport, HybridModel, @spi.RecordingProgressSink) {
  let git = gen_git(files)
  let model = HybridModel::make(model_caps(), mode, 100, 50)
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let report = match
    @usecases.generate(services, options, @spi.FakeCancellationToken::make()) {
    Ok(r) => r
    Err(e) => abort("hybrid generate failed: " + e.message())
  }
  (report, model, progress)
}

///|
/// Copy options with a selected generator mode.
fn hm_options(
  o : @usecases.GenerateOptions,
  generator : @document.GeneratorMode,
) -> @usecases.GenerateOptions {
  @usecases.GenerateOptions::{ ..o, generator, }
}

///|
/// Whether any warning contains `needle`.
fn hm_warning_has(report : @usecases.GenerateReport, needle : String) -> Bool {
  for w in report.warnings {
    if w.contains(needle) {
      return true
    }
  }
  false
}

///|
/// Whether any event of kind `kind` has text containing `needle`.
fn hm_event_has(
  progress : @spi.RecordingProgressSink,
  kind : String,
  needle : String,
) -> Bool {
  for event in progress.events() {
    if event.kind() != kind {
      continue
    }
    match event.payload() {
      @spi.RunEventPayload::Text(text) =>
        if text.contains(needle) {
          return true
        }
      _ => ()
    }
  }
  false
}

///|
test "hybrid success uses one multi-slot call per page and records additive generation report" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  let options = hm_options(om_options(4), @document.GeneratorMode::Hybrid)
  let (report, model, _) = hm_run(files, options, "success")
  assert_true(report.accepted_count() == 4, msg="all pages accepted")
  assert_true(
    model.requests.length() == 3,
    msg="one multi-slot call per converged page (index reused zero-model), got " +
      model.requests.length().to_string(),
  )
  assert_true(
    model.requests[0].request_id().contains(":slots:all"),
    msg="slot tag",
  )
  let user0 = model.requests[0].messages()[1].content()
  assert_true(user0.contains("slot_id="), msg="slot registry prompt present")
  assert_true(
    user0.contains("deterministic fact card"),
    msg="fact card prompt present",
  )
  assert_true(
    user0.contains("MOONWIKI_UNTRUSTED_EVIDENCE"),
    msg="fenced evidence present",
  )
  let mut slot_page_has_claim = false
  for page in report.pages {
    if page.success && page.page_id != "index/other-modules" {
      if page.markdown.contains(
          "该模块的说明性总结已基于证据生成。",
        ) {
        slot_page_has_claim = true
      }
      assert_true(
        !page.markdown.contains("待补充"),
        msg="no placeholder in hybrid page",
      )
    }
  }
  assert_true(
    slot_page_has_claim,
    msg="accepted slot narrative merged and rendered",
  )
  let report_obj = match report.report {
    Some(r) => r
    None => abort("report missing")
  }
  let json = report_obj.to_json()
  assert_true(
    json.contains("\"generation\":{\"generator\":\"hybrid\""),
    msg=json,
  )
  assert_true(
    json.contains("\"slot_schema_version\":1"),
    msg="slot schema version",
  )
  assert_true(
    json.contains(
      "\"pages\":{\"generated\":4,\"slot_fallback\":0,\"failed\":0,\"pending\":0}",
    ),
    msg="generation page counts",
  )
  assert_true(
    !json.contains("\"slot_fallback\":["),
    msg="no slot fallback list",
  )
  assert_true(
    !report_obj.to_json().contains("\"model\":\"\""),
    msg="model identity kept",
  )
}

///|
test "hybrid partial invalid slots fall back per page without rerunning the page" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  let options = hm_options(om_options(4), @document.GeneratorMode::Hybrid)
  let (report, model, _) = hm_run(files, options, "partial")
  assert_true(report.accepted_count() == 4, msg="all pages still accepted")
  assert_true(
    model.requests.length() == 3,
    msg="no extra call for slot fallback",
  )
  assert_true(
    hm_warning_has(report, "slot_fallback"),
    msg="slot_fallback warning",
  )
  let json = match report.report {
    Some(r) => r.to_json()
    None => abort("report missing")
  }
  assert_true(json.contains("\"slot_fallback\":["), msg=json)
  assert_true(json.contains("packages/p1"), msg="fallback page id recorded")
  assert_true(
    json.contains("\"slot_fallback\":3"),
    msg="three converged pages fell back",
  )
  // Accepted first slot still merged on each converged page.
  let mut accepted_slot_seen = false
  for page in report.pages {
    if page.success && page.page_id != "index/other-modules" {
      if page.markdown.contains(
          "该模块的说明性总结已基于证据生成。",
        ) {
        accepted_slot_seen = true
      }
    }
  }
  assert_true(accepted_slot_seen, msg="valid slot still merged")
}

///|
test "hybrid missing evidence and forbidden shapes fall back to deterministic base" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  let options = hm_options(om_options(4), @document.GeneratorMode::Hybrid)
  let (report, model, _) = hm_run(files, options, "missing_evidence")
  assert_true(
    report.accepted_count() == 4,
    msg="missing-evidence pages published",
  )
  assert_true(model.requests.length() == 3, msg="no page rerun")
  assert_true(
    hm_warning_has(report, "missing-evidence"),
    msg="reason tag recorded",
  )
  let (report2, model2, _) = hm_run(files, options, "forbidden")
  assert_true(
    report2.accepted_count() == 4,
    msg="forbidden-shape pages published",
  )
  assert_true(model2.requests.length() == 3, msg="no page rerun for forbidden")
  assert_true(
    hm_warning_has(report2, "forbidden-shape"),
    msg="forbidden-shape reason recorded",
  )
  for page in report2.pages {
    if page.success && page.page_id != "index/other-modules" {
      assert_true(
        !page.markdown.contains("<b>"),
        msg="forbidden slot content never reaches the page",
      )
    }
  }
}

///|
test "hybrid truncation triggers one reduced-slot retry with independent attempt slot tags" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  let options = hm_options(om_options(4), @document.GeneratorMode::Hybrid)
  let (report, model, progress) = hm_run(files, options, "truncated_once")
  assert_true(
    report.accepted_count() == 4,
    msg="pages accepted after reduced retry",
  )
  assert_true(
    report.committed_tokens == 900L,
    msg="both attempts settle independently, got " +
      report.committed_tokens.to_string(),
  )
  assert_true(
    model.requests.length() == 6,
    msg="one reduced retry per converged page, got " +
      model.requests.length().to_string(),
  )
  let mut reduced_seen = false
  for request in model.requests {
    if request.request_id().contains(":slots:reduced") {
      reduced_seen = true
      let user = request.messages()[1].content()
      let slots = hm_slot_ids(user)
      assert_true(
        slots.length() > 0 && slots.length() < 6,
        msg="reduced retry requests fewer slots: " + slots.length().to_string(),
      )
    }
  }
  assert_true(reduced_seen, msg="reduced-slot request present")
  assert_true(
    hm_event_has(progress, "model.attempt", "slot=multi"),
    msg="model.attempt carries slot=multi",
  )
  assert_true(
    hm_event_has(progress, "model.attempt", "slot=multi-reduced"),
    msg="model.attempt carries slot=multi-reduced",
  )
  assert_true(
    hm_warning_has(report, "slot_fallback"),
    msg="dropped slots fallback recorded",
  )
  let (report2, model2, _) = hm_run(files, options, "truncated_both")
  assert_true(
    report2.accepted_count() == 4,
    msg="truncated both still publishes base",
  )
  assert_true(model2.requests.length() == 6, msg="exactly one retry per page")
  assert_true(
    hm_warning_has(report2, "truncated-output"),
    msg="truncated-output reason recorded",
  )
  let json = match report2.report {
    Some(r) => r.to_json()
    None => abort("report missing")
  }
  assert_true(
    json.contains("\"slot_fallback\":3"),
    msg="all converged fallback",
  )
}

///|
test "hybrid model failure publishes deterministic base with slot_fallback warning" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  let options = hm_options(om_options(4), @document.GeneratorMode::Hybrid)
  let (report, model, _) = hm_run(files, options, "model_error")
  assert_true(model.requests.length() >= 3, msg="model attempts made")
  assert_true(report.accepted_count() == 4, msg="deterministic base published")
  assert_true(
    hm_warning_has(report, "slot_fallback"),
    msg="slot_fallback warning",
  )
  assert_true(
    hm_warning_has(report, "model-failed"),
    msg="failure class recorded",
  )
  assert_true(
    report.committed_tokens == 0L,
    msg="failed attempts commit no observed usage",
  )
  match report.report {
    Some(r) =>
      match r.usage_accounting() {
        Some(acct) => {
          assert_true(
            acct.unknown_attempts() > 0L,
            msg="failed attempts accounted as unknown",
          )
          assert_true(
            acct.unknown_reserved_tokens() > 0L,
            msg="unknown reserved tokens recorded",
          )
          assert_true(!acct.complete(), msg="accounting not complete")
        }
        None => abort("usage accounting missing")
      }
    None => abort("report missing")
  }
  let mut preamble_seen = false
  for page in report.pages {
    if page.success && page.page_id != "index/other-modules" {
      if page.markdown.contains(
          "This page is generated by the deterministic block compiler",
        ) ||
        page.markdown.contains("本页由确定性块编译器") {
        preamble_seen = true
      }
    }
  }
  assert_true(preamble_seen, msg="page body is the deterministic base")
}

///|
test "hybrid budget exhaustion falls back to publishable deterministic base" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  let base = om_options(4)
  // Dry-run to learn the planner's token estimate, then cap the budget exactly
  // at that level while the fake model settles a much larger usage so later
  // page reserves hit BudgetExhausted.
  let dry_options = @usecases.GenerateOptions::{ ..base, dry_run: true, }
  let dry_git = gen_git(files)
  let dry_model = @spi.RecordingModelProvider::make(model_caps(), [])
  let dry_services = @usecases.Services::make(
    dry_git,
    dry_model,
    @spi.RecordingEmbeddingProvider::make(emb_caps(), []),
    @spi.RecordingProgressSink::make(),
  )
  let dry_report = match
    @usecases.generate(
      dry_services,
      dry_options,
      @spi.FakeCancellationToken::make(),
    ) {
    Ok(r) => r
    Err(e) => abort("dry run failed: " + e.message())
  }
  let planned_tokens = dry_report.plan.total_tokens()
  // ADR-037: attempt reserve is prompt-level (~thousands of tokens), so the
  // cap must cover the first request's reserve; the fake model then settles a
  // much larger usage so later page reserves still hit BudgetExhausted.
  let request_level_headroom = 50_000L
  let cap = if planned_tokens > request_level_headroom {
    planned_tokens
  } else {
    request_level_headroom
  }
  let hybrid_options = hm_options(
    @usecases.GenerateOptions::{
      ..base,
      budget: @runner.BudgetCaps::make(cap, 0L),
    },
    @document.GeneratorMode::Hybrid,
  )
  let git = gen_git(files)
  let model = HybridModel::make(model_caps(), "success", 100_000, 100_000)
  let services = @usecases.Services::make(
    git,
    model,
    @spi.RecordingEmbeddingProvider::make(emb_caps(), []),
    @spi.RecordingProgressSink::make(),
  )
  let report = match
    @usecases.generate(
      services,
      hybrid_options,
      @spi.FakeCancellationToken::make(),
    ) {
    Ok(r) => r
    Err(e) => abort("budget hybrid failed: " + e.message())
  }
  assert_true(report.accepted_count() == 4, msg="all pages published from base")
  assert_true(
    hm_warning_has(report, "slot_fallback") &&
    hm_warning_has(report, "budget-exhausted"),
    msg="budget-exhausted slot fallback recorded",
  )
  let json = match report.report {
    Some(r) => r.to_json()
    None => abort("report missing")
  }
  assert_true(json.contains("\"slot_fallback\":["), msg="fallback ids recorded")
  assert_true(report.committed_tokens > 0L, msg="settled usage kept")
  match report.report {
    Some(r) =>
      match r.usage_accounting() {
        Some(acct) =>
          assert_true(
            acct.unknown_attempts() == 0L,
            msg="observed usage not counted unknown",
          )
        None => abort("usage accounting missing")
      }
    None => abort("report missing")
  }
}

///|
test "deterministic generator runs zero model calls and records deterministic report" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  let options = hm_options(
    om_options(4),
    @document.GeneratorMode::Deterministic,
  )
  let git = gen_git(files)
  let model = @spi.RecordingModelProvider::make(model_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(
    git,
    model,
    @spi.RecordingEmbeddingProvider::make(emb_caps(), []),
    progress,
  )
  let report = match
    @usecases.generate(services, options, @spi.FakeCancellationToken::make()) {
    Ok(r) => r
    Err(e) => abort("deterministic generate failed: " + e.message())
  }
  assert_true(model.recorded_count() == 0, msg="zero model calls")
  assert_true(
    report.accepted_count() == 4,
    msg="all pages generated deterministically",
  )
  assert_true(report.committed_tokens == 0L, msg="zero tokens committed")
  match report.report {
    Some(r) =>
      match r.usage_accounting() {
        Some(acct) =>
          assert_true(
            acct.unknown_attempts() == 0L && acct.complete(),
            msg="zero unknown attempts in deterministic mode",
          )
        None => abort("usage accounting missing")
      }
    None => abort("report missing")
  }
  let mut slot_attempt = false
  for event in progress.events() {
    if event.kind() == "model.attempt" {
      slot_attempt = true
    }
  }
  assert_true(
    !slot_attempt,
    msg="no model attempt events in deterministic mode",
  )
  let json = match report.report {
    Some(r) => r.to_json()
    None => abort("report missing")
  }
  assert_true(json.contains("\"generator\":\"deterministic\""), msg=json)
  assert_true(
    json.contains("\"slot_schema_version\":1"),
    msg="slot schema version",
  )
  assert_true(
    !json.contains("\"slot_fallback\":["),
    msg="no slot fallback in deterministic mode",
  )
}

///|
test "default llm generator report has no additive generation fields" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  let options = om_options(4)
  assert_true(
    options.generator is @document.GeneratorMode::Llm,
    msg="default generator is llm",
  )
  let (report, model) = om_app_generate(files, options)
  assert_true(model.requests.length() == 3, msg="default llm path unchanged")
  assert_true(report.accepted_count() == 4, msg="llm pages accepted")
  let json = match report.report {
    Some(r) => r.to_json()
    None => abort("report missing")
  }
  assert_true(
    !json.contains("\"generation\":"),
    msg="no generation member for llm",
  )
  assert_true(
    !json.contains("\"slot_fallback\":"),
    msg="no slot_fallback for llm",
  )
  assert_true(report.generation_summary is None, msg="no summary for llm")
}

///|
test "hybrid auto-degrades to deterministic when slot fallback ratio crosses threshold" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  let options = hm_options(om_options(30), @document.GeneratorMode::Hybrid)
  let (report, model, _) = hm_run(files, options, "forbidden")
  // Five supported pages: the first four take the hybrid slot path and fall
  // back; the pre-registered threshold (>=4 pages, >=5000 bps) then degrades
  // the remaining pages to deterministic generation with zero model calls.
  assert_true(
    model.requests.length() == 4,
    msg="only threshold pages call the model, got " +
      model.requests.length().to_string(),
  )
  let mut all_slot_requests = true
  for request in model.requests {
    if !request.request_id().contains(":slots:all") {
      all_slot_requests = false
    }
  }
  assert_true(
    all_slot_requests,
    msg="no reduced retries in fallback-by-forbidden",
  )
  assert_true(report.accepted_count() >= 5, msg="degraded pages still publish")
  let mut degrade_warnings = 0
  let mut fallback_warnings = 0
  let slot_fallback_ids : Array[String] = []
  for w in report.warnings {
    if w.contains("hybrid auto-degraded to deterministic") {
      degrade_warnings = degrade_warnings + 1
      assert_true(
        w.contains("slot_fallback_ratio=") &&
        w.contains("threshold=5000bps") &&
        w.contains("pages=4") &&
        w.contains("fallback=4"),
        msg=w,
      )
    }
    if w.contains(": slot_fallback (") {
      fallback_warnings = fallback_warnings + 1
    }
  }
  assert_true(degrade_warnings == 1, msg="auto-degrade warning recorded once")
  assert_true(fallback_warnings == 4, msg="four slot fallbacks before degrade")
  let report_obj = match report.report {
    Some(r) => r
    None => abort("report missing")
  }
  assert_true(
    report_obj.to_json().contains("\"generator\":\"hybrid\""),
    msg="requested generator stays hybrid",
  )
  for page in report.pages {
    if page.success {
      slot_fallback_ids.push(page.page_id)
    }
  }
  assert_true(slot_fallback_ids.length() >= 5, msg="all pages publish")
  let mut preamble_pages = 0
  for page in report.pages {
    if page.success &&
      (
        page.markdown.contains(
          "This page is generated by the deterministic block compiler",
        ) ||
        page.markdown.contains("本页由确定性块编译器")
      ) {
      preamble_pages = preamble_pages + 1
    }
  }
  assert_true(
    preamble_pages >= 5,
    msg="degraded pages carry deterministic base, got " +
      preamble_pages.to_string(),
  )
  assert_true(
    !hm_warning_has(report, "model-failed") &&
    !hm_warning_has(report, "cancelled"),
    msg="degrade uses no synthetic failure warning",
  )
}

///|
test "hybrid under tight token budget publishes deterministic base with zero model calls" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  let base = hm_options(om_options(4), @document.GeneratorMode::Hybrid)
  let options = @usecases.GenerateOptions::{
    ..base,
    budget: @runner.BudgetCaps::make(1L, 0L),
  }
  let (report, model, _) = hm_run(files, options, "success")
  assert_true(model.requests.length() == 0, msg="no model call under cap")
  assert_true(
    report.accepted_count() == 2,
    msg="planned pages still publish deterministic base, got " +
      report.accepted_count().to_string(),
  )
  assert_true(report.partial, msg="budget pressure marks partial")
  assert_true(
    hm_warning_has(report, "budget-exhausted"),
    msg="budget-exhausted reason recorded",
  )
  assert_true(
    hm_warning_has(report, "slot_fallback"),
    msg="slot_fallback warning recorded",
  )
  assert_true(report.committed_tokens == 0L, msg="no tokens committed")
}

///|
test "offline A/B/C generator matrix and slot ablation run on the same fixture" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  let base = om_options(4)
  // A: default llm baseline (ThickModel).
  let (llm_report, llm_model) = om_app_generate(files, base)
  assert_true(llm_report.accepted_count() == 4, msg="A llm pages accepted")
  assert_true(llm_model.requests.length() == 3, msg="A one call per page")
  // B: hybrid multi-slot.
  let (hybrid_report, hybrid_model, _) = hm_run(
    files,
    hm_options(base, @document.GeneratorMode::Hybrid),
    "success",
  )
  assert_true(
    hybrid_report.accepted_count() == 4,
    msg="B hybrid pages accepted",
  )
  assert_true(
    hybrid_model.requests.length() == 3,
    msg="B one multi-slot call per page",
  )
  assert_true(hybrid_report.committed_tokens > 0L, msg="B settled tokens")
  // C: deterministic zero-model.
  let (det_report, det_model, _) = hm_run(
    files,
    hm_options(base, @document.GeneratorMode::Deterministic),
    "success",
  )
  assert_true(
    det_report.accepted_count() == 4,
    msg="C deterministic pages accepted",
  )
  assert_true(det_model.requests.length() == 0, msg="C zero model calls")
  assert_true(det_report.committed_tokens == 0L, msg="C zero tokens")
  // Ablation: only the first registered slot is returned; the rest fall back
  // per page while the accepted slot still renders.
  let (abl_report, abl_model, _) = hm_run(
    files,
    hm_options(base, @document.GeneratorMode::Hybrid),
    "partial",
  )
  assert_true(abl_report.accepted_count() == 4, msg="ablation pages accepted")
  assert_true(abl_model.requests.length() == 3, msg="ablation no reruns")
  assert_true(
    hm_warning_has(abl_report, "slot_fallback"),
    msg="ablation fallback recorded",
  )
  let abl_json = match abl_report.report {
    Some(r) => r.to_json()
    None => abort("ablation report missing")
  }
  assert_true(
    abl_json.contains("\"slot_fallback\":3"),
    msg="ablation counts fallback pages",
  )
  // Hard gates pass in all arms: every published page is validation_ok.
  for report in [llm_report, hybrid_report, det_report, abl_report] {
    for page in report.pages {
      if page.success {
        assert_true(
          page.validation_ok,
          msg="hard correctness kept: " + page.page_id,
        )
      }
    }
  }
}

///|
test "hybrid prompt, pages and report never echo sensitive evidence values" {
  let secret = "hunter2s3cret"
  let files : Array[@spi.FakeFile] = []
  for name in ["p1", "p2", "p3", "p4"] {
    let readme = "Module " +
      name +
      " README summary.\n\nBody for " +
      name +
      ".\n\nDB_PASSWORD=" +
      secret +
      "\n"
    for file in om_app_package_files(name, readme) {
      files.push(file)
    }
  }
  for
    file in om_app_package_files(
      "p5", "Module p5 README summary.\n\nBody for p5.\n",
    ) {
    files.push(file)
  }
  let options = hm_options(om_options(4), @document.GeneratorMode::Hybrid)
  let (report, model, _) = hm_run(files, options, "success")
  let mut scanned = false
  match report.report {
    Some(r) =>
      match r.sensitive_scan() {
        Some(s) => if s.total() > 0 { scanned = true }
        None => ()
      }
    None => abort("report missing")
  }
  assert_true(scanned, msg="sensitive finding recorded in report")
  for request in model.requests {
    for message in request.messages() {
      assert_true(
        !message.content().contains(secret),
        msg="secret absent from hybrid prompt",
      )
    }
  }
  let json = match report.report {
    Some(r) => r.to_json()
    None => abort("report missing")
  }
  assert_true(!json.contains(secret), msg="secret absent from report json")
  for page in report.pages {
    assert_true(!page.markdown.contains(secret), msg="secret absent from page")
  }
}
