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
}

///|
fn TruncatingFirstModel::make(
  caps : @spi.ModelCapabilities,
) -> TruncatingFirstModel {
  TruncatingFirstModel::{ caps, calls: [0], recorded: [], }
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
  let first = self.calls[0] == 0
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
test "length finish reason is withheld as truncated-output" {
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
  assert_true(truncated == 1, msg="exactly the first page is truncated")
  assert_true(
    gen_contains(report.warnings, "output withheld (truncated-output)"),
    msg="report distinguishes truncation from malformed-json",
  )
  assert_true(report.partial, msg="truncated output marks the run partial")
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
