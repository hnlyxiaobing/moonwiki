// Blackbox L0 tests for the report contract and deterministic serialization.

///|
test "report binds identity and snapshot fields" {
  let report = base_report()
  assert_eq(report.schema_version(), 1)
  assert_eq(report.tool_version(), "moonwiki 0.1.0")
  assert_eq(report.model(), "gpt-test")
  assert_eq(report.provider(), "fake-provider")
  assert_eq(report.language(), "zh")
  assert_eq(report.snapshot_id(), "snap-1")
  assert_eq(report.generated_at(), "2026-01-01T00:00:00Z")
  assert_eq(report.run_id(), "run-1")
  assert_eq(report.pages().planned().length(), 2)
  assert_eq(report.pages().written().length(), 1)
  assert_eq(report.pages().failed().length(), 0)
  match report.commit() {
    Some(value) => assert_eq(value, "abc123def456")
    None => abort("fixture: sample snapshot has a commit")
  }
}

///|
test "local-directory report serializes a null commit" {
  let report = report_on(base_input(), local_snapshot())
  match report.commit() {
    Some(_) => abort("fixture: local snapshot has no commit")
    None => ()
  }
  assert_true(report.to_json().contains("\"commit\":null"), msg="null commit")
  // ADR-015: the absent commit is explained explicitly (never fabricated).
  match report.commit_reason() {
    Some(reason) =>
      assert_true(
        reason == "local-directory-no-commit",
        msg="commit reason: " + reason,
      )
    None => abort("fixture: local report must carry commit_reason")
  }
}

///|
test "report hash uses the documented non-cryptographic format" {
  let hash = base_report().report_hash()
  assert_true(hash.has_prefix("fnv1a32:"), msg="algorithm prefix")
  assert_eq(hash.length(), 16)
}

///|
test "same input serializes to byte-equal JSON" {
  let first = base_report()
  let second = report_of(base_input())
  assert_eq(first.to_json(), second.to_json())
  assert_eq(first.report_hash(), second.report_hash())
}

///|
test "generated_at changes JSON but not the report hash" {
  let first = report_of(input_with(generated_at="2026-01-01T00:00:00Z"))
  let second = report_of(input_with(generated_at="2030-12-31T23:59:59Z"))
  assert_true(first.to_json() != second.to_json(), msg="timestamp serialized")
  assert_eq(first.report_hash(), second.report_hash())
}

///|
test "run id changes JSON but not the report hash" {
  let first = report_of(input_with(run_id="run-a"))
  let second = report_of(input_with(run_id="run-b"))
  assert_true(first.to_json() != second.to_json(), msg="run id serialized")
  assert_eq(first.report_hash(), second.report_hash())
}

///|
test "phase timing changes JSON but not the report hash" {
  let first = report_of(input_with(phases=[phase("plan", 10L)]))
  let second = report_of(input_with(phases=[phase("plan", 999L)]))
  assert_true(first.to_json() != second.to_json(), msg="phase serialized")
  assert_eq(first.report_hash(), second.report_hash())
  assert_eq(first.phases()[0].millis(), 10L)
}

///|
test "estimated cost changes JSON but not the report hash" {
  let cheap = match @reporting.Usage::make(10L, 20L, 1L) {
    Ok(value) => value
    Err(e) => abort("fixture: usage rejected: " + e.message())
  }
  let expensive = match @reporting.Usage::make(10L, 20L, 999999L) {
    Ok(value) => value
    Err(e) => abort("fixture: usage rejected: " + e.message())
  }
  let first = report_of(input_with(usage=cheap))
  let second = report_of(input_with(usage=expensive))
  assert_true(first.to_json() != second.to_json(), msg="cost serialized")
  assert_eq(first.report_hash(), second.report_hash())
}

///|
test "token totals are semantic and change the report hash" {
  let low = match @reporting.Usage::make(10L, 20L, 0L) {
    Ok(value) => value
    Err(e) => abort("fixture: usage rejected: " + e.message())
  }
  let high = match @reporting.Usage::make(11L, 20L, 0L) {
    Ok(value) => value
    Err(e) => abort("fixture: usage rejected: " + e.message())
  }
  let first = report_of(input_with(usage=low))
  let second = report_of(input_with(usage=high))
  assert_true(first.report_hash() != second.report_hash(), msg="tokens hashed")
  assert_eq(first.usage().input_tokens(), 10L)
  assert_eq(first.usage().output_tokens(), 20L)
}

///|
test "warning and error order is normalized and order-independent" {
  let first = report_of(input_with(warnings=["beta", "alpha"], errors=["z"]))
  let second = report_of(input_with(warnings=["alpha", "beta"], errors=["z"]))
  assert_eq(first.to_json(), second.to_json())
  assert_eq(first.report_hash(), second.report_hash())
  assert_eq(first.warnings()[0], "alpha")
  assert_eq(first.warnings()[1], "beta")
}

///|
test "blank and duplicate warnings produce no fake entries" {
  let report = report_of(input_with(warnings=["", "  ", "beta", "beta"]))
  assert_eq(report.warnings().length(), 1)
  assert_eq(report.warnings()[0], "beta")
  assert_true(
    report.to_json().contains("\"warnings\":[\"beta\"]"),
    msg="canonical warnings",
  )
}

///|
test "empty pages warnings and errors serialize as empty arrays" {
  let pages = match @reporting.PageReport::make([], [], []) {
    Ok(value) => value
    Err(e) => abort("fixture: pages rejected: " + e.message())
  }
  let report = report_of(input_with(pages~, warnings=[], errors=[]))
  let json = report.to_json()
  // Additive schema-v1 field (audit P0-4): the pages object also carries
  // the structured per-page dispositions. Empty here because the fixture
  // attaches none.
  assert_true(
    json.contains(
      "\"pages\":{\"planned\":[],\"written\":[],\"failed\":[],\"page_outcomes\":[]}",
    ),
    msg="empty pages",
  )
  assert_true(json.contains("\"warnings\":[]"), msg="empty warnings")
  assert_true(json.contains("\"errors\":[]"), msg="empty errors")
}

///|
test "page lists are sorted and de-duplicated" {
  let pages = match
    @reporting.PageReport::make(
      ["modules/z", "00-overview", "modules/z"],
      ["modules/z", "modules/z"],
      [],
    ) {
    Ok(value) => value
    Err(e) => abort("fixture: pages rejected: " + e.message())
  }
  assert_eq(pages.planned().length(), 2)
  assert_eq(pages.planned()[0], "00-overview")
  assert_eq(pages.written().length(), 1)
  assert_eq(pages.failed().length(), 0)
}

///|
/// Build a validated page outcome for the P0-4 fixture.
fn page_outcome(
  page_id : String,
  status : @reporting.PageOutcomeStatus,
) -> @reporting.PageOutcome {
  match @reporting.PageOutcome::make(page_id, status) {
    Ok(value) => value
    Err(e) => abort("fixture: outcome rejected: " + e.message())
  }
}

///|
/// P0-4: structured per-page dispositions serialize into `pages.page_outcomes`
/// and are covered by `report_hash` (they are semantic content).
test "page outcomes serialize and are hashed" {
  let pages = match @reporting.PageReport::make([], [], []) {
    Ok(value) => value
    Err(e) => abort("fixture: pages rejected: " + e.message())
  }
  let outcomes : Array[@reporting.PageOutcome] = [
    page_outcome("modules/b", @reporting.PageOutcomeStatus::Failed),
    page_outcome("modules/a", @reporting.PageOutcomeStatus::Preserved),
  ]
  let with_outcomes = match pages.with_page_outcomes(outcomes) {
    Ok(value) => value
    Err(e) => abort("fixture: outcomes rejected: " + e.message())
  }
  assert_eq(with_outcomes.page_outcomes().length(), 2)
  // Sorted by page id.
  assert_eq(with_outcomes.page_outcomes()[0].page_id(), "modules/a")
  assert_eq(with_outcomes.page_outcomes()[0].status().token(), "preserved")
  let json = report_of(input_with(pages=with_outcomes)).to_json()
  assert_true(
    json.contains(
      "\"page_outcomes\":[{\"page_id\":\"modules/a\",\"status\":\"preserved\"},{\"page_id\":\"modules/b\",\"status\":\"failed\"}]",
    ),
    msg=json,
  )
  // Same pages, different disposition => different report identity.
  let other = match
    pages.with_page_outcomes([
      page_outcome("modules/a", @reporting.PageOutcomeStatus::Generated),
    ]) {
    Ok(value) => value
    Err(e) => abort("fixture: outcomes rejected: " + e.message())
  }
  assert_true(
    report_of(input_with(pages=with_outcomes)).report_hash() !=
    report_of(input_with(pages=other)).report_hash(),
    msg="page_outcomes are hashed",
  )
}

///|
test "a page cannot be both written and failed" {
  match
    @reporting.PageReport::make(["modules/auth"], ["modules/auth"], [
      "modules/auth",
    ]) {
    Ok(_) => abort("fixture: status conflict must be rejected")
    Err(e) =>
      assert_eq(e.message(), "page is both written and failed: modules/auth")
  }
}

///|
test "duplicate phase names are rejected" {
  match
    @reporting.ReportInput::make(
      "moonwiki 0.1.0",
      "gpt-test",
      "fake-provider",
      "zh",
      "2026-01-01T00:00:00Z",
      "run-1",
      default_pages(),
      [phase("plan", 1L), phase("plan", 2L)],
      empty_usage(),
      @reporting.ValidationSummary::empty(),
      @reporting.CoverageInput::empty(),
      [],
      [],
      false,
      false,
    ) {
    Ok(_) => abort("fixture: duplicate phase must be rejected")
    Err(e) => assert_eq(e.message(), "duplicate phase entry: plan")
  }
}

///|
test "phase timings are sorted by phase name" {
  let report = report_of(
    input_with(phases=[phase("write", 2L), phase("plan", 1L)]),
  )
  assert_eq(report.phases()[0].phase(), "plan")
  assert_eq(report.phases()[1].phase(), "write")
}

///|
test "blank identity fields are rejected" {
  match
    @reporting.ReportInput::make(
      " ",
      "gpt-test",
      "fake-provider",
      "zh",
      "2026-01-01T00:00:00Z",
      "run-1",
      default_pages(),
      [],
      empty_usage(),
      @reporting.ValidationSummary::empty(),
      @reporting.CoverageInput::empty(),
      [],
      [],
      false,
      false,
    ) {
    Ok(_) => abort("fixture: blank tool version must be rejected")
    Err(e) => assert_eq(e.message(), "field must not be empty: tool_version")
  }
}

///|
test "control characters in the run id are rejected" {
  match
    @reporting.ReportInput::make(
      "moonwiki 0.1.0",
      "gpt-test",
      "fake-provider",
      "zh",
      "2026-01-01T00:00:00Z",
      "run\n1",
      default_pages(),
      [],
      empty_usage(),
      @reporting.ValidationSummary::empty(),
      @reporting.CoverageInput::empty(),
      [],
      [],
      false,
      false,
    ) {
    Ok(_) => abort("fixture: control characters must be rejected")
    Err(e) =>
      assert_eq(e.message(), "field contains control characters: run_id")
  }
}

///|
test "cost cap and partial flags round-trip" {
  let report = report_of(input_with(cost_capped=true, partial=true))
  assert_true(report.cost_capped(), msg="cost capped")
  assert_true(report.partial(), msg="partial")
  let json = report.to_json()
  assert_true(json.contains("\"cost_capped\":true"), msg="cost flag")
  assert_true(json.contains("\"partial\":true"), msg="partial flag")
}

///|
test "report JSON contains every section required by the report contract" {
  let json = base_report().to_json()
  let keys : Array[String] = [
    "\"schema_version\"", "\"report_hash\"", "\"tool_version\"", "\"model\"", "\"provider\"",
    "\"language\"", "\"commit\"", "\"snapshot_id\"", "\"run_id\"", "\"generated_at\"",
    "\"pages\"", "\"phases\"", "\"usage\"", "\"validation\"", "\"coverage\"", "\"warnings\"",
    "\"errors\"", "\"cost_capped\"", "\"partial\"",
  ]
  for key in keys {
    assert_true(json.contains(key), msg="missing key " + key)
  }
}

///|
test "report JSON keeps a fixed field order" {
  let json = base_report().to_json()
  let ordered : Array[String] = [
    "\"schema_version\":", ",\"report_hash\":", ",\"tool_version\":", ",\"model\":",
    ",\"provider\":", ",\"language\":", ",\"commit\":", ",\"snapshot_id\":", ",\"run_id\":",
    ",\"generated_at\":", ",\"pages\":{", ",\"phases\":[", ",\"usage\":{", ",\"validation\":{",
    ",\"coverage\":{", ",\"warnings\":[", ",\"errors\":[", ",\"cost_capped\":", ",\"partial\":",
  ]
  let mut previous = -1
  for key in ordered {
    let position = index_of(json, key)
    assert_true(position > previous, msg="field out of order: " + key)
    previous = position
  }
}

///|
test "report embeds aggregated coverage counts" {
  let coverage = @reporting.CoverageInput::make([path("src/lib.mbt")], [
    skip("src/Util.mbt", "low value"),
  ])
  let report = report_of(input_with(coverage~))
  let summary = report.coverage()
  assert_eq(summary.eligible(), 4)
  assert_eq(summary.analyzed(), 1)
  assert_eq(summary.skipped(), 1)
  assert_eq(summary.uncovered(), 2)
  let json = report.to_json()
  assert_true(json.contains("\"eligible\":4"), msg="eligible")
  assert_true(json.contains("\"analyzed\":1"), msg="analyzed")
  assert_true(json.contains("\"skipped\":1"), msg="skipped")
  assert_true(json.contains("\"uncovered\":2"), msg="uncovered")
  assert_true(json.contains("\"reason\":\"low value\""), msg="reason")
}

///|
test "page ids must be repository-relative path identities" {
  let valid = @reporting.PageReport::make(["modules/auth", "00-overview"], [], [])
  match valid {
    Ok(_) => ()
    Err(e) => abort("fixture: valid page ids rejected: " + e.message())
  }
  let invalid : Array[String] = [
    "../escape", "/absolute", "a\\b", "a//b", "C:/drive", "a<b",
  ]
  for value in invalid {
    match @reporting.PageReport::make([value], [], []) {
      Ok(_) => abort("fixture: invalid page id accepted: " + value)
      Err(e) =>
        assert_eq(
          e.message(),
          "page id is not a repository-relative path: " + value,
        )
    }
  }
}

///|
test "report hash covers coverage path identity, not only counts" {
  let first = report_of(
    input_with(coverage=@reporting.CoverageInput::make([path("README.md")], [])),
  )
  let second = report_of(
    input_with(
      coverage=@reporting.CoverageInput::make([path("src/lib.mbt")], []),
    ),
  )
  assert_eq(first.coverage().analyzed(), 1)
  assert_eq(second.coverage().analyzed(), 1)
  assert_eq(first.coverage().uncovered(), 3)
  assert_eq(second.coverage().uncovered(), 3)
  assert_true(
    first.report_hash() != second.report_hash(),
    msg="different analyzed paths must hash differently",
  )
}

///|
test "report embeds the four validation families and items" {
  let summary = match
    @reporting.ValidationSummary::make([
      item(
        @reporting.ValidationCategory::References,
        @reporting.ValidationSeverity::Error,
        "unknown_evidence",
        2,
      ),
      item(
        @reporting.ValidationCategory::Frontmatter,
        @reporting.ValidationSeverity::Warning,
        "missing_field",
        1,
      ),
    ]) {
    Ok(value) => value
    Err(e) => abort("fixture: summary rejected: " + e.message())
  }
  let report = report_of(input_with(validation=summary))
  assert_eq(report.validation().total_errors(), 2)
  assert_eq(report.validation().total_warnings(), 1)
  let json = report.to_json()
  assert_true(
    json.contains("\"references\":{\"errors\":2,\"warnings\":0}"),
    msg="references",
  )
  assert_true(
    json.contains("\"links\":{\"errors\":0,\"warnings\":0}"),
    msg="links",
  )
  assert_true(
    json.contains("\"mermaid\":{\"errors\":0,\"warnings\":0}"),
    msg="mermaid",
  )
  assert_true(
    json.contains("\"frontmatter\":{\"errors\":0,\"warnings\":1}"),
    msg="frontmatter",
  )
  assert_true(json.contains("\"category\":\"references\""), msg="item")
  assert_true(json.contains("\"severity\":\"warning\""), msg="severity")
}

///|
test "report coverage rejects unknown paths at construction" {
  let coverage = @reporting.CoverageInput::make([path("missing.mbt")], [])
  match @reporting.Report::make(input_with(coverage~), sample_snapshot()) {
    Ok(_) => abort("fixture: unknown path must be rejected")
    Err(e) =>
      assert_eq(
        e.message(),
        "coverage path is not in the snapshot: missing.mbt",
      )
  }
}

///|
test "page report rejects blank page ids" {
  match @reporting.PageReport::make(["  "], [], []) {
    Ok(_) => abort("fixture: blank page id must be rejected")
    Err(e) => assert_eq(e.message(), "field must not be empty: pages.planned")
  }
}

///|
test "phase timing rejects negative durations and blank names" {
  match @reporting.PhaseTiming::make("plan", -1L) {
    Ok(_) => abort("fixture: negative duration must be rejected")
    Err(e) => assert_eq(e.message(), "value must not be negative: phase.millis")
  }
  match @reporting.PhaseTiming::make("", 1L) {
    Ok(_) => abort("fixture: blank phase must be rejected")
    Err(e) => assert_eq(e.message(), "field must not be empty: phase")
  }
}

///|
test "usage rejects negative totals" {
  match @reporting.Usage::make(0L, -1L, 0L) {
    Ok(_) => abort("fixture: negative output tokens must be rejected")
    Err(e) =>
      assert_eq(e.message(), "value must not be negative: usage.output_tokens")
  }
  match @reporting.Usage::make(0L, 0L, -1L) {
    Ok(_) => abort("fixture: negative cost must be rejected")
    Err(e) =>
      assert_eq(
        e.message(),
        "value must not be negative: usage.estimated_cost_micros",
      )
  }
}

// ---------------------------------------------------------------------------
// Task-14: additive price-table provenance (product-spec §10.2)
// ---------------------------------------------------------------------------

///|
fn priced_provenance() -> @reporting.PricingProvenance {
  match
    @reporting.PricingProvenance::make(
      ".moonwiki/pricing.toml", "1780000000000",
    ) {
    Ok(value) => value
    Err(e) => abort("fixture: provenance rejected: " + e.message())
  }
}

///|
test "price-table provenance is additive and appended after the v1 keys" {
  let provenance = priced_provenance()
  assert_eq(provenance.source(), ".moonwiki/pricing.toml")
  assert_eq(provenance.updated_at(), "1780000000000")
  let report = report_of(base_input().with_pricing(provenance))
  match report.pricing() {
    Some(value) => {
      assert_eq(value.source(), ".moonwiki/pricing.toml")
      assert_eq(value.updated_at(), "1780000000000")
    }
    None => abort("fixture: attached provenance was dropped")
  }
  let json = report.to_json()
  assert_true(
    json.contains(
      "\"pricing\":{\"source\":\".moonwiki/pricing.toml\",\"updated_at\":\"1780000000000\"}",
    ),
    msg="pricing provenance serialized: " + json,
  )
  // Additive: every pre-existing key keeps its place; pricing is appended last.
  let partial_position = index_of(json, ",\"partial\":")
  let pricing_position = index_of(json, ",\"pricing\":")
  assert_true(partial_position >= 0, msg="existing partial key present")
  assert_true(
    pricing_position > partial_position,
    msg="pricing appended after the schema-v1 members",
  )
}

///|
test "report without a price table serializes an explicit null provenance" {
  let report = base_report()
  match report.pricing() {
    None => ()
    Some(_) => abort("fixture: the base report must not claim a price table")
  }
  assert_true(
    report.to_json().contains("\"pricing\":null"),
    msg="absent provenance is an explicit null, never a fabricated source",
  )
}

///|
test "price-table provenance changes JSON but not the report hash" {
  let plain = base_report()
  let priced = report_of(base_input().with_pricing(priced_provenance()))
  assert_true(
    plain.to_json() != priced.to_json(),
    msg="provenance is serialized",
  )
  assert_eq(
    plain.report_hash(),
    priced.report_hash(),
    msg="configuration provenance is excluded from the report identity hash",
  )
}

///|
test "price-table provenance rejects blank sources and control characters" {
  match @reporting.PricingProvenance::make(" ", "") {
    Ok(_) => abort("fixture: blank source must be rejected")
    Err(e) => assert_eq(e.message(), "field must not be empty: pricing.source")
  }
  match
    @reporting.PricingProvenance::make(".moonwiki/pricing.toml", "bad\nvalue") {
    Ok(_) => abort("fixture: control characters must be rejected")
    Err(e) =>
      assert_eq(
        e.message(),
        "field contains control characters: pricing.updated_at",
      )
  }
  // The update time may be empty (a user never set it) but the source may not.
  match @reporting.PricingProvenance::make(".moonwiki/pricing.toml", "") {
    Ok(_) => ()
    Err(e) =>
      abort("fixture: empty updated_at must be accepted: " + e.message())
  }
}

///|
/// ADR-019 cost/usage accounting: committed, estimated and unknown are
/// distinguishable; unknown attempts never serialize as a zero-cost success and
/// the breakdown does not change the report identity hash.
test "usage accounting serializes committed/estimated/unknown and is excluded from hash" {
  let committed = match
    @reporting.UsageAccounting::make(150L, 20L, 200000L, 0L, 0L, 0L, false) {
    Ok(value) => value
    Err(e) => abort("fixture: accounting rejected: " + e.message())
  }
  assert_true(committed.complete(), msg="complete without unknown attempts")
  assert_eq(committed.cost_status(), "committed")
  let estimated = match
    @reporting.UsageAccounting::make(150L, 20L, 200000L, 0L, 0L, 0L, true) {
    Ok(value) => value
    Err(e) => abort("fixture: accounting rejected: " + e.message())
  }
  assert_eq(estimated.cost_status(), "estimated")
  let unknown = match
    @reporting.UsageAccounting::make(150L, 20L, 200000L, 2L, 900L, 120L, true) {
    Ok(value) => value
    Err(e) => abort("fixture: accounting rejected: " + e.message())
  }
  assert_true(!unknown.complete(), msg="unknown attempts mean incomplete")
  assert_eq(unknown.cost_status(), "unknown")
  assert_eq(unknown.unknown_attempts(), 2L)
  assert_eq(unknown.unknown_reserved_tokens(), 900L)
  assert_eq(unknown.unknown_reserved_cost_cents(), 120L)
  let with_unknown = report_of(base_input().with_usage_accounting(unknown))
  let json = with_unknown.to_json()
  assert_true(
    json.contains(
      "\"usage_accounting\":{\"committed_tokens\":150,\"committed_cost_cents\":20,\"estimated_cost_micros\":200000,\"unknown_attempts\":2,\"unknown_reserved_tokens\":900,\"unknown_reserved_cost_cents\":120,\"complete\":false,\"cost_status\":\"unknown\"}",
    ),
    msg="unknown accounting serialized explicitly: " + json,
  )
  match with_unknown.usage_accounting() {
    Some(value) => assert_eq(value.cost_status(), "unknown")
    None => abort("fixture: accounting missing from report")
  }
  let plain = report_of(base_input())
  assert_true(
    plain.to_json().contains("\"usage_accounting\":null"),
    msg="absent accounting is explicit null",
  )
  // Cost/accounting metadata is excluded from the semantic report hash.
  assert_eq(with_unknown.report_hash(), plain.report_hash())
  assert_eq(
    report_of(base_input().with_usage_accounting(committed)).report_hash(),
    report_of(base_input().with_usage_accounting(estimated)).report_hash(),
  )
  // Negative values are rejected.
  match @reporting.UsageAccounting::make(-1L, 0L, 0L, 0L, 0L, 0L, false) {
    Ok(_) => abort("negative committed tokens must be rejected")
    Err(e) =>
      assert_true(e.message().contains("committed_tokens"), msg=e.message())
  }
  match @reporting.UsageAccounting::make(0L, 0L, 0L, -1L, 0L, 0L, false) {
    Ok(_) => abort("negative unknown attempts must be rejected")
    Err(e) =>
      assert_true(e.message().contains("unknown_attempts"), msg=e.message())
  }
}

///|
test "ADR-028 report serialization is valid JSON with coverage ratios" {
  let report = base_report()
  let json = report.to_json()
  let parsed = @json.parse(json) catch {
    e => abort("report JSON must parse: " + e.to_string())
  }
  let _ = parsed
  assert_true(
    json.contains("\"analyzed_ratio_bps\"") &&
    json.contains("\"indexed_ratio_bps\"") &&
    json.contains("\"documented_ratio_bps\""),
    msg="coverage ratios are serialized: " + json,
  )
}

///|
test "manual_edit_preserved is an additive pages member and stays absent when empty" {
  let pages = match
    default_pages().with_manual_edit_preserved(["modules/auth"]) {
    Ok(value) => value
    Err(e) => abort("fixture manual_edit_preserved: " + e.message())
  }
  assert_eq(pages.manual_edit_preserved().length(), 1)
  assert_eq(pages.manual_edit_preserved()[0], "modules/auth")
  let report = report_of(input_with(pages~))
  assert_true(
    report.to_json().contains("\"manual_edit_preserved\":[\"modules/auth\"]"),
    msg="manual_edit_preserved serialized inside pages: " + report.to_json(),
  )
  assert_true(
    !base_report().to_json().contains("manual_edit_preserved"),
    msg="empty manual_edit_preserved keeps existing report bytes",
  )
  match default_pages().with_manual_edit_preserved(["../bad"]) {
    Ok(_) => abort("invalid manual_edit_preserved page id must be rejected")
    Err(_) => ()
  }
}
