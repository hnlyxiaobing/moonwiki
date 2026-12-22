// Blackbox L0 tests for the task-14 report / budget completeness additions.
//
// Scope: the additive user price-table provenance in `report.json`
// (product-spec §10.2: "报告中会注明价格表来源与更新时间") and the deterministic
// 80%-of-cap budget warning on BOTH the generate and the incremental-update
// report paths (product-spec §10.2: "达到上限的 80% 告警，100% 停止").
//
// Offline only: every dependency is an spi Recording/Replay fake; no network,
// no real model, no clock. The shared harness fixtures (`base_options`,
// `make_services`, `must`, `with_budget`, `with_dry_run`) live next to this
// file in the same blackbox test package.

// ---------------------------------------------------------------------------
// Task-14 fixture helpers
// ---------------------------------------------------------------------------

///|
fn rb_with_price(
  o : @usecases.GenerateOptions,
  price : Double,
) -> @usecases.GenerateOptions {
  @usecases.GenerateOptions::{ ..o, price_per_1k: price, }
}

///|
fn rb_with_provenance(
  o : @usecases.GenerateOptions,
  source : String,
  updated_at : String,
) -> @usecases.GenerateOptions {
  @usecases.GenerateOptions::{
    ..o,
    pricing_source: Some(source),
    pricing_updated_at: Some(updated_at),
  }
}

///|
fn rb_has_warning(warnings : Array[String], needle : String) -> Bool {
  for warning in warnings {
    if warning.contains(needle) {
      return true
    }
  }
  false
}

///|
fn rb_render_generate(report : @usecases.GenerateReport) -> @reporting.Report {
  match report.report {
    Some(rendered) => rendered
    None => abort("fixture: a real run must render a report")
  }
}

///|
fn rb_render_update(
  report : @usecases.IncrementalUpdateReport,
) -> @reporting.Report {
  match report.report {
    Some(rendered) => rendered
    None => abort("fixture: a real incremental run must render a report")
  }
}

///|
fn rb_generate(options : @usecases.GenerateOptions) -> @usecases.GenerateReport {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  must(
    @usecases.generate(services, options, @spi.FakeCancellationToken::make()),
    "generate ok",
  )
}

///|
/// High-usage fake model matching the ADR-037 request-level reserve (about
/// 3161 tokens) while settling 3000 actual tokens: a 3300 cap allows the first
/// page and crosses the 80% warning threshold after settlement.
fn rb_high_usage_model() -> CompatModel {
  let usage = must_spi(@spi.Usage::make(2000, 1000, 3000), "high usage")
  let responses : Array[@spi.ModelResponse] = []
  let mut i = 0
  while i < 8 {
    responses.push(
      @spi.ModelResponse::make(
        "# Page " + i.to_string() + "\n\nbody",
        @spi.FinishReason::Stop,
        usage,
        false,
      ),
    )
    i = i + 1
  }
  CompatModel::make(model_caps(), responses)
}

///|
fn rb_generate_high_usage(
  options : @usecases.GenerateOptions,
) -> @usecases.GenerateReport {
  let git = must_spi(@spi.FakeGitAccess::default(), "git")
  let model = rb_high_usage_model()
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  must(
    @usecases.generate(
      @usecases.Services::make(git, model, embedding, progress),
      options,
      @spi.FakeCancellationToken::make(),
    ),
    "high-usage generate ok",
  )
}

///|
fn rb_incremental_update_high_usage(
  base : @usecases.GenerateOptions,
) -> @usecases.IncrementalUpdateReport {
  let git = must_spi(@spi.FakeGitAccess::default(), "git")
  let model = rb_high_usage_model()
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let options = @usecases.IncrementalUpdateOptions::make(
    base,
    [],
    None,
    false,
    false,
  )
  must(
    @usecases.update_incremental(
      @usecases.Services::make(git, model, embedding, progress),
      options,
      @spi.FakeCancellationToken::make(),
    ),
    "high-usage incremental update ok",
  )
}

///|
fn rb_incremental_update(
  base : @usecases.GenerateOptions,
) -> @usecases.IncrementalUpdateReport {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  // No persisted state: a full rebuild, which is exactly the path that spends
  // budget and therefore can cross the 80% threshold.
  let options = @usecases.IncrementalUpdateOptions::make(
    base,
    [],
    None,
    false,
    false,
  )
  must(
    @usecases.update_incremental(
      services,
      options,
      @spi.FakeCancellationToken::make(),
    ),
    "incremental update ok",
  )
}

// ---------------------------------------------------------------------------
// Price-table provenance in report.json
// ---------------------------------------------------------------------------

///|
test "generate report carries the user price-table provenance additively" {
  let options = rb_with_provenance(
    rb_with_price(base_options(), 0.01),
    ".moonwiki/pricing.toml",
    "1780000000000",
  )
  let report = rb_generate(options)
  let rendered = rb_render_generate(report)
  match rendered.pricing() {
    None => abort("price-table provenance was dropped from the report")
    Some(provenance) => {
      assert_eq(provenance.source(), ".moonwiki/pricing.toml")
      assert_eq(provenance.updated_at(), "1780000000000")
    }
  }
  let json = rendered.to_json()
  assert_true(
    json.contains(
      "\"pricing\":{\"source\":\".moonwiki/pricing.toml\",\"updated_at\":\"1780000000000\"}",
    ),
    msg="report.json names the price table and its update time: " + json,
  )
}

///|
test "price-table provenance is configuration, not report identity" {
  let plain = rb_generate(base_options())
  let priced = rb_generate(
    rb_with_provenance(
      rb_with_price(base_options(), 0.01),
      ".moonwiki/pricing.toml",
      "1780000000000",
    ),
  )
  assert_true(
    rb_render_generate(plain).to_json() != rb_render_generate(priced).to_json(),
    msg="provenance is serialized",
  )
  assert_eq(
    rb_render_generate(plain).report_hash(),
    rb_render_generate(priced).report_hash(),
    msg="reports that differ only in pricing metadata share one identity hash",
  )
}

// ---------------------------------------------------------------------------
// Deterministic 80%-of-cap warning (generate)
// ---------------------------------------------------------------------------

///|
test "generate warns deterministically at 80% of the token cap" {
  let options = with_budget(base_options(), @runner.BudgetCaps::make(3300L, 0L))
  let first = rb_generate_high_usage(options)
  let second = rb_generate_high_usage(options)
  // Same fixture invariant as the existing budget tests: settled tokens are
  // exact, so the warning text is derived from observable usage, not an
  // estimate.
  assert_true(
    first.committed_tokens >= 2640L,
    msg="fixture usage reached 80% of the 3300-token cap: " +
      first.committed_tokens.to_string(),
  )
  let expected = "budget warning: token usage " +
    first.committed_tokens.to_string() +
    " of 3300 reached 80% of --max-tokens"
  assert_true(
    rb_has_warning(first.warnings, expected),
    msg="token-cap warning missing: " + expected,
  )
  let json = rb_render_generate(first).to_json()
  assert_true(
    json.contains(expected),
    msg="report.json carries the token-cap warning",
  )
  // Deterministic: identical inputs produce byte-equal reports, so the warning
  // cannot depend on timestamps, run ids or event order.
  assert_eq(
    rb_render_generate(first).to_json(),
    rb_render_generate(second).to_json(),
    msg="identical runs serialize byte-equal reports",
  )
  // No cost cap is configured, so there must be no cost warning.
  assert_true(
    !rb_has_warning(first.warnings, "of --max-cost"),
    msg="a token-only cap never emits the cost warning",
  )
}

///|
test "generate warns deterministically at 80% of the cost cap" {
  // 10 USD per 1k tokens prices one 150-token page at 150 cents; a 150-cent
  // cap is therefore reached (and exceeded) by the first settled page, while
  // the planner's worst-case estimates (token estimates in cents) keep the page
  // in the plan.
  let options = rb_with_price(
    with_budget(base_options(), @runner.BudgetCaps::make(0L, 3300L)),
    10.0,
  )
  let report = rb_generate_high_usage(options)
  assert_true(
    report.committed_cost_cents >= 2640L,
    msg="fixture cost reached 80% of the 3300-cent cap: " +
      report.committed_cost_cents.to_string(),
  )
  let expected = "budget warning: cost " +
    report.committed_cost_cents.to_string() +
    " cents of 3300 cents reached 80% of --max-cost"
  assert_true(
    rb_has_warning(report.warnings, expected),
    msg="cost-cap warning missing: " + expected,
  )
  assert_true(
    rb_render_generate(report).to_json().contains(expected),
    msg="report.json carries the cost-cap warning",
  )
}

///|
test "generate does not warn below the 80% threshold" {
  let report = rb_generate(
    with_budget(base_options(), @runner.BudgetCaps::make(10_000_000L, 0L)),
  )
  assert_true(
    !rb_has_warning(report.warnings, "budget warning:"),
    msg="a cap far above usage never warns",
  )
  assert_true(
    !rb_render_generate(report).to_json().contains("budget warning:"),
    msg="report.json has no threshold warning below 80%",
  )
}

// ---------------------------------------------------------------------------
// Deterministic 80%-of-cap warning + provenance (update paths)
// ---------------------------------------------------------------------------

///|
test "incremental update report carries provenance and the 80% warning" {
  let base = rb_with_provenance(
    with_budget(base_options(), @runner.BudgetCaps::make(3300L, 0L)),
    ".moonwiki/pricing.toml",
    "1780000000000",
  )
  let report = rb_incremental_update_high_usage(base)
  let rendered = rb_render_update(report)
  match rendered.pricing() {
    None => abort("incremental update dropped the price-table provenance")
    Some(provenance) => {
      assert_eq(provenance.source(), ".moonwiki/pricing.toml")
      assert_eq(provenance.updated_at(), "1780000000000")
    }
  }
  assert_true(
    report.committed_tokens >= 2640L,
    msg="fixture usage reached 80% of the 3300-token cap: " +
      report.committed_tokens.to_string(),
  )
  let expected = "budget warning: token usage " +
    report.committed_tokens.to_string() +
    " of 3300 reached 80% of --max-tokens"
  assert_true(
    rb_has_warning(report.warnings, expected),
    msg="incremental update token-cap warning missing: " + expected,
  )
  let json = rendered.to_json()
  assert_true(
    json.contains(expected),
    msg="incremental update report.json carries the warning",
  )
  assert_true(
    json.contains("\"pricing\":{\"source\":\".moonwiki/pricing.toml\""),
    msg="incremental update report.json names the price table",
  )
}

///|
/// A page state invalidated solely by a fingerprint change, so the legacy
/// update path regenerates exactly one page and renders a report (a no-change
/// run short-circuits with `report = None`, exactly like a dry run).
fn rb_fingerprint_changed_page(page_id : String) -> @change.PageState {
  match
    @change.PageState::make(
      page_id,
      [],
      [],
      None,
      None,
      None,
      None,
      Some("prev-fp"),
      Some("curr-fp"),
    ) {
    Ok(value) => value
    Err(e) => abort("fixture: page state rejected: " + e.message())
  }
}

///|
test "legacy update report also carries the price-table provenance" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  // A dry-run generate is the frozen way to obtain the canonical previous
  // snapshot without spending budget.
  let dry = must(
    @usecases.generate(
      services,
      with_dry_run(base_options()),
      @spi.FakeCancellationToken::make(),
    ),
    "previous dry-run ok",
  )
  let roots : Array[String] = []
  for page in dry.plan.pages() {
    roots.push(page.package_root().to_string())
  }
  if roots.length() == 0 {
    abort("fixture: the previous plan must contain at least one page")
  }
  let base = rb_with_provenance(
    base_options(),
    ".moonwiki/pricing.toml",
    "1780000000000",
  )
  let options = @usecases.UpdateOptions::make(base, dry.snapshot, [
    rb_fingerprint_changed_page(roots[0]),
  ])
  let report = must(
    @usecases.update(services, options, @spi.FakeCancellationToken::make()),
    "legacy update ok",
  )
  assert_true(report.regenerated.length() > 0, msg="one page regenerated")
  let rendered = match report.report {
    Some(value) => value
    None => abort("fixture: a regenerating legacy update renders a report")
  }
  match rendered.pricing() {
    None => abort("legacy update dropped the price-table provenance")
    Some(provenance) => {
      assert_eq(provenance.source(), ".moonwiki/pricing.toml")
      assert_eq(provenance.updated_at(), "1780000000000")
    }
  }
  assert_true(
    rendered
    .to_json()
    .contains("\"pricing\":{\"source\":\".moonwiki/pricing.toml\""),
    msg="legacy update report.json names the price table",
  )
}
