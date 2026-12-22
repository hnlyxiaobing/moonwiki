// Offline L0 tests for ADR-029 opt-in native worker concurrency.
//
// The fake worker runner replaces only the process transport; every
// scheduling/budget/merge decision still runs through the real use-case code.
// Serial (concurrency 1 / no runner) and concurrent runs must produce the same
// deterministic pages/report/budget, and worker failures/cancellation must
// settle or release every reservation as unknown (never a silent zero).

///|
fn[T] conc_must(r : Result[T, @usecases.UseCaseError], ctx : String) -> T {
  match r {
    Ok(value) => value
    Err(e) => abort(ctx + " => " + e.message())
  }
}

///|
fn with_concurrency(
  o : @usecases.GenerateOptions,
  concurrency : Int32,
) -> @usecases.GenerateOptions {
  @usecases.GenerateOptions::{
    run_id: o.run_id,
    source: o.source,
    inventory_policy: o.inventory_policy,
    model_name: o.model_name,
    provider: o.provider,
    language: o.language,
    generated_at: o.generated_at,
    dry_run: o.dry_run,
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
    output_format: o.output_format,
    tool_version: o.tool_version,
    max_deep_packages: o.max_deep_packages,
    require_citations: o.require_citations,
    require_mermaid_check: o.require_mermaid_check,
    coverage_warn_below: o.coverage_warn_below,
    min_source_citation_ratio_bps: o.min_source_citation_ratio_bps,
    thin_max_files: o.thin_max_files,
    thin_max_bytes: o.thin_max_bytes,
    response_timeout_ms: o.response_timeout_ms,
    concurrency,
  }
}

///|
fn conc_git() -> @spi.FakeGitAccess {
  gen_git([
    gen_file("README.md", "# Demo\n\nA multi-package demo repository.\n"),
    gen_file(
      "alpha/alpha.mbt", "/// Alpha package.\npub fn alpha_value() -> Int {\n  1\n}\n",
    ),
    gen_file(
      "beta/beta.mbt", "/// Beta package.\npub fn beta_value() -> Int {\n  2\n}\n",
    ),
    gen_file(
      "gamma/gamma.mbt", "/// Gamma package.\npub fn gamma_value() -> Int {\n  3\n}\n",
    ),
  ])
}

///|
/// Request-dependent deterministic model: the response depends only on the
/// request (not call order), so a worker runner may complete out of order while
/// still producing the same per-page payload as the serial parent path.
struct ConcPageModel {
  calls : Array[Int32]
}

///|
fn ConcPageModel::make() -> ConcPageModel {
  ConcPageModel::{ calls: [0], }
}

///|
fn[M : @spi.ModelProvider, C : @spi.CancellationToken] conc_complete(
  model : M,
  request : @spi.ModelRequest,
  cancel : C,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  model.complete(request, cancel)
}

///|
impl @spi.ModelProvider for ConcPageModel with fn capabilities(
  self : ConcPageModel,
) -> @spi.ModelCapabilities {
  ignore(self)
  model_caps()
}

///|
impl @spi.ModelProvider for ConcPageModel with fn[T : @spi.CancellationToken] complete(
  self : ConcPageModel,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  self.calls[0] = self.calls[0] + 1
  let user = legacy_prompt_user(request)
  let markdown = "# Page\n\nGenerated body for " +
    request.request_id() +
    " with stable content.\n"
  let body = legacy_json_page_from_markdown(user, markdown)
  let usage = match @spi.Usage::make(100, 50, 150) {
    Ok(value) => value
    Err(_) => abort("usage fixture")
  }
  Ok(@spi.ModelResponse::make(body, @spi.FinishReason::Stop, usage, false))
}

///|
fn conc_runner(
  inner : ConcPageModel,
  batches : Array[Int32],
  reverse : Bool,
) -> @usecases.PageWorkerRunner {
  @usecases.PageWorkerRunner::make(fn(
    requests : Array[@spi.ModelRequest],
    concurrency : Int32,
    is_cancelled : () -> Bool,
  ) -> Array[Result[@spi.ModelResponse, @spi.SpiError]] {
    ignore(concurrency)
    batches.push(requests.length())
    let slots : Array[Result[@spi.ModelResponse, @spi.SpiError]?] = []
    let mut i = 0
    while i < requests.length() {
      slots.push(None)
      i = i + 1
    }
    let token = @spi.FakeCancellationToken::make()
    let mut step = 0
    while step < requests.length() {
      let idx = if reverse { requests.length() - 1 - step } else { step }
      let result = if is_cancelled() {
        Err(@spi.SpiError::Cancelled)
      } else {
        conc_complete(inner, requests[idx], token)
      }
      slots[idx] = Some(result)
      step = step + 1
    }
    let out : Array[Result[@spi.ModelResponse, @spi.SpiError]] = []
    for slot in slots {
      match slot {
        Some(value) => out.push(value)
        None => out.push(Err(@spi.SpiError::Cancelled))
      }
    }
    out
  })
}

///|
fn conc_event_counts(
  progress : @spi.RecordingProgressSink,
) -> (Int32, Int32, Int32, Bool) {
  let mut attempts = 0
  let mut done = 0
  let mut failed = 0
  let mut last : Int32 = -1
  let mut monotonic = true
  let mut i = 0
  while i < progress.event_count() {
    let event = match progress.event_at(i) {
      Some(value) => value
      None => abort("missing event")
    }
    if event.sequence() <= last {
      monotonic = false
    }
    last = event.sequence()
    match event.kind() {
      "model.attempt" => attempts = attempts + 1
      "page.done" => done = done + 1
      "page.failed" => failed = failed + 1
      _ => ()
    }
    i = i + 1
  }
  (attempts, done, failed, monotonic)
}

///|
test "ADR-029 opt-in concurrency matches serial report and budget on generate" {
  let serial_progress = @spi.RecordingProgressSink::make()
  let serial_model = ConcPageModel::make()
  let serial_services = @usecases.Services::make(
    conc_git(),
    serial_model,
    gen_embedding(),
    serial_progress,
  )
  let serial = conc_must(
    @usecases.generate(
      serial_services,
      with_concurrency(base_options(), 1),
      @spi.FakeCancellationToken::make(),
    ),
    "serial generate",
  )
  let batches : Array[Int32] = []
  let worker_model = ConcPageModel::make()
  let runner = conc_runner(worker_model, batches, true)
  let parent_model = ConcPageModel::make()
  let concurrent_progress = @spi.RecordingProgressSink::make()
  let concurrent_services = @usecases.Services::with_page_worker(
    @usecases.Services::make(
      conc_git(),
      parent_model,
      gen_embedding(),
      concurrent_progress,
    ),
    runner,
  )
  let concurrent = conc_must(
    @usecases.generate(
      concurrent_services,
      with_concurrency(base_options(), 4),
      @spi.FakeCancellationToken::make(),
    ),
    "concurrent generate",
  )
  assert_true(
    batches.length() > 0,
    msg="concurrent mode must dispatch worker batches",
  )
  let mut batch_total = 0
  let mut max_batch = 0
  for size in batches {
    batch_total = batch_total + size
    if size > max_batch {
      max_batch = size
    }
  }
  assert_true(
    max_batch >= 2,
    msg="fixture must dispatch at least one multi-page worker batch",
  )
  assert_true(
    batch_total == worker_model.calls[0],
    msg="every worker request was completed",
  )
  assert_true(
    parent_model.calls[0] == 0,
    msg="parent model must not be called for prefetched first rounds",
  )
  assert_eq(concurrent.pages.length(), serial.pages.length())
  assert_eq(concurrent.accepted_count(), serial.accepted_count())
  let mut i = 0
  while i < serial.pages.length() {
    let a = serial.pages[i]
    let b = concurrent.pages[i]
    assert_eq(b.page_id, a.page_id)
    assert_eq(b.package_root, a.package_root)
    assert_eq(b.markdown, a.markdown)
    assert_eq(b.fingerprint, a.fingerprint)
    assert_eq(b.success, a.success)
    assert_eq(b.validation_ok, a.validation_ok)
    assert_eq(b.ir_json, a.ir_json)
    assert_eq(b.compact_min_chars, a.compact_min_chars)
    i = i + 1
  }
  let serial_json = match serial.report {
    Some(rendered) => rendered.to_json()
    None => abort("serial report missing")
  }
  let concurrent_json = match concurrent.report {
    Some(rendered) => rendered.to_json()
    None => abort("concurrent report missing")
  }
  assert_eq(concurrent_json, serial_json)
  assert_eq(concurrent.committed_tokens, serial.committed_tokens)
  assert_eq(concurrent.committed_cost_cents, serial.committed_cost_cents)
  assert_eq(concurrent.publish_phase.label(), serial.publish_phase.label())
  assert_eq(concurrent.warnings.join("\n"), serial.warnings.join("\n"))
  let (sa, sd, sf, sm) = conc_event_counts(serial_progress)
  let (ca, cd, cf, cm) = conc_event_counts(concurrent_progress)
  assert_true(sm && cm, msg="event sequences stay strictly monotonic")
  assert_eq(ca, sa)
  assert_eq(cd, sd)
  assert_eq(cf, sf)
}

///|
test "ADR-029 concurrency requested without a worker falls back to serial" {
  let progress = @spi.RecordingProgressSink::make()
  let model = ConcPageModel::make()
  let services = @usecases.Services::make(
    conc_git(),
    model,
    gen_embedding(),
    progress,
  )
  let report = conc_must(
    @usecases.generate(
      services,
      with_concurrency(base_options(), 4),
      @spi.FakeCancellationToken::make(),
    ),
    "fallback generate",
  )
  assert_true(model.calls[0] > 0, msg="serial fallback calls the parent model")
  assert_true(report.accepted_count() > 0, msg="fallback produces pages")
  assert_true(
    report.publish_phase == @runner.PublishPhase::StateCommitted,
    msg="fallback publishes normally",
  )
}

///|
test "ADR-029 worker failure records unknown usage and leaves no pending reserve" {
  let batches : Array[Int32] = []
  let failed_once : Array[Bool] = [false]
  let inner = ConcPageModel::make()
  let runner = @usecases.PageWorkerRunner::make(fn(
    requests : Array[@spi.ModelRequest],
    concurrency : Int32,
    is_cancelled : () -> Bool,
  ) -> Array[Result[@spi.ModelResponse, @spi.SpiError]] {
    ignore(concurrency)
    ignore(is_cancelled)
    batches.push(requests.length())
    let out : Array[Result[@spi.ModelResponse, @spi.SpiError]] = []
    let token = @spi.FakeCancellationToken::make()
    for request in requests {
      if !failed_once[0] {
        failed_once[0] = true
        out.push(
          Err(
            @spi.SpiError::Provider("fatal_transport|0|0|worker-crashed code=9"),
          ),
        )
      } else {
        out.push(conc_complete(inner, request, token))
      }
    }
    out
  })
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::with_page_worker(
    @usecases.Services::make(
      conc_git(),
      ConcPageModel::make(),
      gen_embedding(),
      progress,
    ),
    runner,
  )
  let report = conc_must(
    @usecases.generate(
      services,
      with_concurrency(base_options(), 2),
      @spi.FakeCancellationToken::make(),
    ),
    "worker failure generate",
  )
  assert_true(report.partial, msg="worker failure marks the run partial")
  assert_true(batches.length() > 0, msg="worker runner was used")
  let accounting = match report.report {
    Some(rendered) =>
      match rendered.usage_accounting() {
        Some(value) => value
        None => abort("missing usage accounting")
      }
    None => abort("missing report")
  }
  assert_true(
    accounting.unknown_attempts() == 1L,
    msg="worker-crashed attempt is unknown: " +
      accounting.unknown_attempts().to_string(),
  )
  assert_true(
    accounting.unknown_reserved_tokens() > 0L,
    msg="unknown reservation is recorded",
  )
  assert_true(!accounting.complete(), msg="run accounting is incomplete")
  assert_true(
    report.committed_tokens > 0L,
    msg="other worker results still settle actual usage",
  )
  assert_true(
    report.publish_phase == @runner.PublishPhase::StateCommitted,
    msg="no pending reserve leaked after worker failure",
  )
  let json = match report.report {
    Some(rendered) => rendered.to_json()
    None => abort("missing report")
  }
  assert_true(
    json.contains("worker-crashed"),
    msg="worker failure reason stays diagnosable",
  )
}

///|
test "ADR-029 cancellation of in-flight workers records unknown and stops dispatch" {
  let cancel = @spi.FakeCancellationToken::make()
  let batches : Array[Int32] = []
  let runner = @usecases.PageWorkerRunner::make(fn(
    requests : Array[@spi.ModelRequest],
    concurrency : Int32,
    is_cancelled : () -> Bool,
  ) -> Array[Result[@spi.ModelResponse, @spi.SpiError]] {
    ignore(concurrency)
    ignore(is_cancelled)
    batches.push(requests.length())
    cancel.cancel()
    let out : Array[Result[@spi.ModelResponse, @spi.SpiError]] = []
    for _request in requests {
      out.push(Err(@spi.SpiError::Cancelled))
    }
    out
  })
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::with_page_worker(
    @usecases.Services::make(
      conc_git(),
      ConcPageModel::make(),
      gen_embedding(),
      progress,
    ),
    runner,
  )
  let report = conc_must(
    @usecases.generate(services, with_concurrency(base_options(), 2), cancel),
    "cancelled concurrent generate",
  )
  assert_true(report.partial, msg="cancelled run is partial")
  assert_true(batches.length() > 0, msg="worker batch dispatched before cancel")
  let accounting = match report.report {
    Some(rendered) =>
      match rendered.usage_accounting() {
        Some(value) => value
        None => abort("missing usage accounting")
      }
    None => abort("missing report")
  }
  assert_true(
    accounting.unknown_attempts() > 0L,
    msg="cancelled in-flight worker attempts are unknown",
  )
  assert_true(
    accounting.unknown_reserved_tokens() > 0L,
    msg="cancelled reservations are recorded",
  )
  assert_true(!accounting.complete(), msg="accounting is incomplete")
  assert_true(
    report.committed_tokens == 0L,
    msg="no cancelled attempt quietly settles tokens",
  )
}

///|
test "ADR-029 concurrent update matches serial report and budget" {
  let dry_services = @usecases.Services::make(
    conc_git(),
    ConcPageModel::make(),
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let prev = conc_must(
    @usecases.generate(
      dry_services,
      with_dry_run(base_options()),
      @spi.FakeCancellationToken::make(),
    ),
    "prev dry run",
  )
  let states : Array[@change.PageState] = []
  for page in prev.plan.pages() {
    if page.included() &&
      !(page.doc_kind() is @document.DocKind::Overview) &&
      !(page.doc_kind() is @document.DocKind::Architecture) &&
      states.length() < 2 {
      states.push(fingerprint_changed_page(page.page_identity()))
    }
  }
  assert_true(
    states.length() == 2,
    msg="fixture must invalidate two module pages",
  )

  let serial_services = @usecases.Services::make(
    conc_git(),
    ConcPageModel::make(),
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let serial = conc_must(
    @usecases.update(
      serial_services,
      @usecases.UpdateOptions::make(
        with_concurrency(base_options(), 1),
        prev.snapshot,
        states,
      ),
      @spi.FakeCancellationToken::make(),
    ),
    "serial update",
  )
  let batches : Array[Int32] = []
  let worker_model = ConcPageModel::make()
  let runner = conc_runner(worker_model, batches, true)
  let parent_model = ConcPageModel::make()
  let concurrent_services = @usecases.Services::with_page_worker(
    @usecases.Services::make(
      conc_git(),
      parent_model,
      gen_embedding(),
      @spi.RecordingProgressSink::make(),
    ),
    runner,
  )
  let concurrent = conc_must(
    @usecases.update(
      concurrent_services,
      @usecases.UpdateOptions::make(
        with_concurrency(base_options(), 2),
        prev.snapshot,
        states,
      ),
      @spi.FakeCancellationToken::make(),
    ),
    "concurrent update",
  )
  assert_true(batches.length() > 0, msg="concurrent update used worker batches")
  assert_true(
    max_batch_size(batches) >= 2,
    msg="two invalidated module pages share a worker batch",
  )
  assert_true(
    parent_model.calls[0] == 0,
    msg="concurrent update did not fall back to parent for first rounds",
  )
  assert_eq(concurrent.regenerated.length(), serial.regenerated.length())
  let mut i = 0
  while i < serial.regenerated.length() {
    let a = serial.regenerated[i]
    let b = concurrent.regenerated[i]
    assert_eq(b.page_id, a.page_id)
    assert_eq(b.markdown, a.markdown)
    assert_eq(b.fingerprint, a.fingerprint)
    assert_eq(b.ir_json, a.ir_json)
    i = i + 1
  }
  let serial_json = match serial.report {
    Some(rendered) => rendered.to_json()
    None => abort("serial update report missing")
  }
  let concurrent_json = match concurrent.report {
    Some(rendered) => rendered.to_json()
    None => abort("concurrent update report missing")
  }
  assert_eq(concurrent_json, serial_json)
  assert_eq(concurrent.committed_tokens, serial.committed_tokens)
  assert_eq(concurrent.carried_forward, serial.carried_forward)
}

///|
fn max_batch_size(batches : Array[Int32]) -> Int32 {
  let mut max = 0
  for size in batches {
    if size > max {
      max = size
    }
  }
  max
}
