// L1 regression tests for ADR-012 §A (truncation diagnosis + per-page output
// budget) and §B (citation prompt hard constraint).
//
// Offline only: the model is a scripted fake that reports
// `FinishReason::Length` for the first call. No network, no real provider.

///|
struct TruncatingFirstModel {
  caps : @spi.ModelCapabilities
  calls : Array[Int32]
  recorded : Array[@spi.ModelRequest]
  fail_calls : Int32
}

///|
fn TruncatingFirstModel::make(
  caps : @spi.ModelCapabilities,
) -> TruncatingFirstModel {
  TruncatingFirstModel::{ caps, calls: [0], recorded: [], fail_calls: 1, }
}

///|
fn TruncatingFirstModel::failing_first(
  caps : @spi.ModelCapabilities,
  n : Int32,
) -> TruncatingFirstModel {
  TruncatingFirstModel::{ caps, calls: [0], recorded: [], fail_calls: n, }
}

///|
fn TruncatingFirstModel::requests(
  self : TruncatingFirstModel,
) -> ArrayView[@spi.ModelRequest] {
  self.recorded.clamped_view()
}

///|
impl @spi.ModelProvider for TruncatingFirstModel with fn capabilities(
  self : TruncatingFirstModel,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for TruncatingFirstModel with fn[
  T : @spi.CancellationToken,
] complete(self : TruncatingFirstModel, request : @spi.ModelRequest, cancel : T) -> Result[
  @spi.ModelResponse,
  @spi.SpiError,
] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  self.recorded.push(request)
  let user = if request.messages().length() >= 2 {
    request.messages()[1].content()
  } else {
    ""
  }
  let first = self.calls[0] < self.fail_calls
  self.calls[0] = self.calls[0] + 1
  let usage = match @spi.Usage::make(100, 50, 150) {
    Ok(u) => u
    Err(e) => return Err(e)
  }
  if first {
    // A half-written PageJson prefix, reported as a length stop. It must be
    // withheld as `truncated-output`, never parsed into a page.
    Ok(
      @spi.ModelResponse::make(
        "{\"schema_version\":1,\"page_id\":\"overview\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"heading\",\"level\":1,\"text\":\"Half",
        @spi.FinishReason::Length,
        usage,
        false,
      ),
    )
  } else {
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
fn with_output_tokens(
  o : @usecases.GenerateOptions,
  tokens : Int32,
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
    max_output_tokens: tokens,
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
fn caps_with_output_tokens(tokens : Int32) -> @spi.ModelCapabilities {
  let base = model_caps()
  @spi.ModelCapabilities::{
    max_input_tokens: base.max_input_tokens,
    max_output_tokens: tokens,
    context_window: base.context_window,
    supports_tools: base.supports_tools,
    supports_structured_output: base.supports_structured_output,
  }
}

///|
test "provider capability caps every derived page budget" {
  let model = TruncatingFirstModel::make(caps_with_output_tokens(2_048))
  let services = @usecases.Services::make(
    protocol_multi_git(),
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let _ = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "generate runs to a partial report",
  )
  let requests = model.requests()
  assert_true(requests.length() >= 1, msg="at least one request recorded")
  for request in requests {
    assert_true(
      request.max_output_tokens() == Some(2_048),
      msg="provider max_output_tokens is a hard cap",
    )
  }
}

///|
test "ADR-022 first truncation recovers with one compact retry" {
  let model = TruncatingFirstModel::make(model_caps())
  let services = @usecases.Services::make(
    protocol_multi_git(),
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let report = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "generate runs to a recovered report",
  )
  assert_true(
    report.pages[0].success,
    msg="first page recovers after the compact retry: " +
      report.pages[0].markdown,
  )
  assert_true(
    report.accepted_count() == report.pages.length(),
    msg="every page accepted after recovery",
  )
  let requests = model.requests()
  assert_true(requests.length() >= 2, msg="first page attempted twice")
  assert_true(
    requests[1].messages()[1].content().contains("Output budget note:"),
    msg="second request carries the compact completeness instruction",
  )
  let mut retried = false
  for w in report.warnings {
    if w.contains("truncated-output") && w.contains("compact completeness") {
      retried = true
    }
  }
  assert_true(retried, msg="retry warning records the reason and strategy")
}

///|
test "ADR-022 persistent truncation is withheld after bounded retries" {
  // Provider cap is 500: no escalation is possible, so the first page gets
  // the initial request plus one compact retry before being withheld.
  let model = TruncatingFirstModel::failing_first(model_caps(), 2)
  let services = @usecases.Services::make(
    protocol_multi_git(),
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let report = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "generate runs to a partial report",
  )
  let mut truncated = 0
  for page in report.pages {
    if !page.success && page.markdown.contains("truncated-output") {
      truncated = truncated + 1
      assert_true(
        page.markdown.contains("output withheld: truncated-output"),
        msg="placeholder names the truncation reason: " + page.markdown,
      )
      assert_true(
        page.ir_json is None,
        msg="a truncated page keeps no IR sidecar",
      )
    }
  }
  assert_true(truncated == 1, msg="the persistently truncated page is withheld")
  assert_true(
    gen_contains(report.warnings, "output withheld (truncated-output)"),
    msg="report distinguishes truncation from malformed-json",
  )
  assert_true(report.partial, msg="truncated output marks the run partial")
  assert_true(
    model.requests().length() <= 2 + 3,
    msg="adaptive attempts are bounded, not unbounded retries",
  )
}

///|
test "page requests carry a bounded derived output budget" {
  let model = TruncatingFirstModel::make(caps_with_output_tokens(8_192))
  let services = @usecases.Services::make(
    protocol_multi_git(),
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let _ = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "generate runs to a partial report",
  )
  let requests = model.requests()
  assert_true(requests.length() >= 1, msg="at least one request recorded")
  for request in requests {
    match request.max_output_tokens() {
      Some(tokens) =>
        assert_true(
          tokens >= @document.PAGE_OUTPUT_TOKENS_MIN &&
          tokens <= @document.PAGE_OUTPUT_TOKENS_MAX,
          msg="derived budget is bounded: " + tokens.to_string(),
        )
      None =>
        assert_true(false, msg="every page request carries max_output_tokens")
    }
  }
}

///|
test "explicit max_output_tokens override reaches every request" {
  let model = TruncatingFirstModel::make(caps_with_output_tokens(8_192))
  let services = @usecases.Services::make(
    protocol_multi_git(),
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let _ = must(
    @usecases.generate(
      services,
      with_output_tokens(base_options(), 7_000),
      @spi.FakeCancellationToken::make(),
    ),
    "generate runs to a partial report",
  )
  for request in model.requests() {
    assert_true(
      request.max_output_tokens() == Some(7_000),
      msg="explicit override is honoured",
    )
  }
}

///|
test "page prompt forbids raw citation shapes and states effective limits" {
  let model = TruncatingFirstModel::make(model_caps())
  let services = @usecases.Services::make(
    protocol_multi_git(),
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let _ = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "generate runs to a partial report",
  )
  let request = model.requests()[0]
  let user = request.messages()[1].content()
  assert_true(
    user.contains("Never write a bare evidence id"),
    msg="prompt forbids bare evidence ids",
  )
  assert_true(
    user.contains("#L12-L18"),
    msg="prompt forbids line-anchor shapes",
  )
  assert_true(
    user.contains("path:L1-L2"),
    msg="prompt forbids path:line shapes",
  )
  assert_true(
    user.contains("each required section needs at least"),
    msg="prompt states the per-section minimum",
  )
  assert_true(
    user.contains("placeholder text may not exceed 25%"),
    msg="prompt states the placeholder-ratio limit",
  )
  assert_true(
    user.contains("characters of its own"),
    msg="prompt states the effective per-section number",
  )
}

///|
struct RepairingMalformedModel {
  caps : @spi.ModelCapabilities
  calls : Array[Int32]
}

///|
impl @spi.ModelProvider for RepairingMalformedModel with fn capabilities(
  self : RepairingMalformedModel,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for RepairingMalformedModel with fn[
  T : @spi.CancellationToken,
] complete(
  self : RepairingMalformedModel,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  let user = if request.messages().length() >= 2 {
    request.messages()[1].content()
  } else {
    ""
  }
  let usage = match @spi.Usage::make(100, 50, 150) {
    Ok(u) => u
    Err(e) => return Err(e)
  }
  let first = self.calls[0] == 0
  self.calls[0] = self.calls[0] + 1
  if first {
    Ok(
      @spi.ModelResponse::make(
        "<html><body>not PageJson</body></html>",
        @spi.FinishReason::Stop,
        usage,
        false,
      ),
    )
  } else {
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
test "ADR-022 malformed output recovers with one correction retry" {
  let model = RepairingMalformedModel::{ caps: model_caps(), calls: [0], }
  let services = @usecases.Services::make(
    protocol_multi_git(),
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let report = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "malformed first reply recovers via correction",
  )
  assert_true(report.pages[0].success, msg="first page recovered")
  assert_true(
    report.accepted_count() == report.pages.length(),
    msg="all pages accepted",
  )
  assert_true(
    gen_contains(
      report.warnings,
      "model output withheld (malformed-json); retrying once with a correction instruction",
    ),
    msg="correction retry warning recorded",
  )
}

///|
test "ADR-022 completeness advisory still publishes a short trust-verified page" {
  let model = WithholdFirstModel::make_advisory_short_first(model_caps())
  let services = @usecases.Services::make(
    protocol_multi_git(),
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let report = must(
    @usecases.generate(
      services,
      json_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "short but trust-verified page publishes with advisory quality",
  )
  assert_true(
    report.accepted_count() == report.pages.length(),
    msg="all pages accepted",
  )
  let page = report.pages[0]
  assert_true(
    page.success && page.validation_ok,
    msg="short page is publishable",
  )
  let mut saw_advisory = false
  for item in page.validation_items {
    if item.code() == "contract_too_short" &&
      item.severity() == @reporting.ValidationSeverity::Warning {
      saw_advisory = true
    }
  }
  assert_true(saw_advisory, msg="completeness finding is recorded as a warning")
  assert_true(
    gen_contains(report.warnings, "incomplete-content accepted (advisory)"),
    msg="advisory summary warning recorded",
  )
}

///|
/// First reply leaks seven bare #Lx-Ly anchors; the correction retry returns a
/// clean PageJson page. Exercises the targeted citation repair and aggregated
/// blocking diagnostic (ADR-026).
struct RepairingCitationLeakModel {
  caps : @spi.ModelCapabilities
  calls : Array[Int32]
  recorded : Array[@spi.ModelRequest]
}

///|
fn RepairingCitationLeakModel::make(
  caps : @spi.ModelCapabilities,
) -> RepairingCitationLeakModel {
  RepairingCitationLeakModel::{ caps, calls: [0], recorded: [], }
}

///|
impl @spi.ModelProvider for RepairingCitationLeakModel with fn capabilities(
  self : RepairingCitationLeakModel,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for RepairingCitationLeakModel with fn[
  T : @spi.CancellationToken,
] complete(
  self : RepairingCitationLeakModel,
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
  let first = self.calls[0] == 0
  self.calls[0] = self.calls[0] + 1
  let body = if first {
    legacy_json_page_with_blocks(user, [
      legacy_block_paragraph(
        "正文包含裸锚点 #L1 #L2 #L3 #L4 #L5 #L6 #L7 必须被审计拦截。",
      ),
    ])
  } else {
    protocol_json_page(user)
  }
  Ok(@spi.ModelResponse::make(body, @spi.FinishReason::Stop, usage, false))
}

///|
test "ADR-026 citation leak repair gets targeted instruction and aggregated count" {
  let model = RepairingCitationLeakModel::make(caps_with_output_tokens(8_192))
  let services = @usecases.Services::make(
    protocol_multi_git(),
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let report = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "generate recovers from citation leak",
  )
  assert_true(
    report.accepted_count() == report.pages.length(),
    msg="all pages accepted after targeted citation repair",
  )
  assert_true(model.recorded.length() >= 2, msg="a correction retry was issued")
  let second_user = model.recorded[1].messages()[1].content()
  assert_true(
    second_user.contains("Remove every bare evidence id") &&
    second_user.contains("citation blocks") &&
    second_user.contains("[references:citation_id_leaked x7]"),
    msg="repair prompt is targeted and carries the aggregated count: " +
      second_user,
  )
  assert_true(
    gen_contains(
      report.warnings,
      "[references:citation_id_leaked x7]; retrying once with a correction instruction",
    ),
    msg="retry warning aggregates all duplicate findings: " +
      report.warnings.join(" | "),
  )
}

///|
test "ADR-026 failed leaf page does not cancel root overview" {
  let model = TruncatingFirstModel::failing_first(model_caps(), 2)
  let services = @usecases.Services::make(
    protocol_multi_git(),
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let report = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "generate runs to a partial report",
  )
  let mut failed = 0
  let mut overview_generated = false
  for page in report.pages {
    if !page.success {
      failed = failed + 1
    }
    if page.page_id == "overview" && page.success {
      overview_generated = true
    }
  }
  assert_true(failed == 1, msg="one leaf page is withheld")
  assert_true(
    overview_generated,
    msg="root overview still runs after a leaf page fails: " +
      report.pages.map(p => p.page_id).join(", "),
  )
  assert_true(
    report.pages.length() == report.plan.included_count(),
    msg="every included page is attempted and reported",
  )
}
