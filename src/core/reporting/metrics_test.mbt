// L3-4 package visibility and L3-5 citation quality report metrics tests.

///|
test "package_visibility serializes deterministically and participates in hash" {
  let partial = match @reporting.PackageVisibilitySummary::make(4, 2, 1) {
    Ok(v) => v
    Err(_) => abort("valid visibility rejected")
  }
  assert_eq(partial.recognized(), 4)
  assert_eq(partial.deep(), 2)
  assert_eq(partial.thin(), 1)
  assert_eq(partial.visible(), 3)
  assert_eq(partial.percent_bps(), 7500)
  assert_true(!partial.is_complete())
  let complete = match @reporting.PackageVisibilitySummary::make(2, 2, 0) {
    Ok(v) => v
    Err(_) => abort("valid visibility rejected")
  }
  assert_eq(complete.percent_bps(), 10_000)
  assert_true(complete.is_complete())
  let empty = match @reporting.PackageVisibilitySummary::make(0, 0, 0) {
    Ok(v) => v
    Err(_) => abort("empty visibility rejected")
  }
  assert_eq(empty.percent_bps(), 10_000)
  assert_true(empty.is_complete())
  let report = report_on(
    base_input().with_package_visibility(partial),
    sample_snapshot(),
  )
  let json = report.to_json()
  assert_true(
    json.contains(
      // ADR-015 adds the additive `listed` member (0 for the 3-arg make).
      "\"package_visibility\":{\"recognized\":4,\"deep\":2,\"thin\":1,\"listed\":0,\"visible\":3,\"percent_bps\":7500,\"complete\":false}",
    ),
    msg=json,
  )
  let bare = report_on(base_input(), sample_snapshot())
  assert_true(
    bare.to_json().contains("\"package_visibility\":null"),
    msg=bare.to_json(),
  )
  assert_true(
    report.report_hash() != bare.report_hash(),
    msg="visibility summary participates in the hash",
  )
  match @reporting.PackageVisibilitySummary::make(2, 2, 1) {
    Err(_) => ()
    Ok(_) => abort("visible > recognized rejected")
  }
  match @reporting.PackageVisibilitySummary::make(-1, 0, 0) {
    Err(_) => ()
    Ok(_) => abort("negative rejected")
  }
}

///|
test "citation_quality serializes per-page metrics and aggregate basis points" {
  let page_a = match
    @reporting.CitationPageMetrics::make("overview", 2, 4, 3, 1, 2, 1, 1) {
    Ok(v) => v
    Err(_) => abort("valid page metrics rejected")
  }
  let page_b = match
    @reporting.CitationPageMetrics::make("modules/a", 1, 1, 1, 0, 1, 1, 0) {
    Ok(v) => v
    Err(_) => abort("valid page metrics rejected")
  }
  assert_eq(page_a.valid_citations(), 3)
  assert_eq(page_a.dangling_evidence_ids(), 1)
  let summary = match
    @reporting.CitationQualitySummary::from_pages([page_b, page_a]) {
    Ok(v) => v
    Err(_) => abort("valid citation summary rejected")
  }
  assert_eq(summary.total_citations(), 5)
  assert_eq(summary.valid_citations(), 4)
  assert_eq(summary.dangling_evidence_ids(), 1)
  assert_eq(summary.source_citations(), 3)
  assert_eq(summary.valid_rate_bps(), 8000)
  assert_eq(summary.source_ratio_bps(), 6000)
  assert_eq(summary.diagrams(), 2)
  assert_eq(summary.sourced_diagrams(), 1)
  assert_eq(summary.diagram_source_coverage_bps(), 5000)
  let pages = summary.pages()
  assert_eq(pages[0].page_id(), "modules/a")
  assert_eq(pages[1].page_id(), "overview")
  let report = report_on(
    base_input().with_citation_quality(summary),
    sample_snapshot(),
  )
  let json = report.to_json()
  assert_true(
    json.contains(
      // ADR-017 adds the additive `citation_quality.gate` member (null when no
      // gate was attached); the pre-existing fields and order are unchanged.
      "\"citation_quality\":{\"pages\":[{\"page_id\":\"modules/a\",\"distinct_sources\":1,\"citations\":1,\"valid_citations\":1,\"dangling_evidence_ids\":0,\"source_citations\":1,\"diagrams\":1,\"sourced_diagrams\":0},{\"page_id\":\"overview\",\"distinct_sources\":2,\"citations\":4,\"valid_citations\":3,\"dangling_evidence_ids\":1,\"source_citations\":2,\"diagrams\":1,\"sourced_diagrams\":1}],\"total_citations\":5,\"valid_citations\":4,\"valid_citation_rate_bps\":8000,\"dangling_evidence_ids\":1,\"source_citations\":3,\"source_citation_ratio_bps\":6000,\"diagrams\":2,\"sourced_diagrams\":1,\"diagram_source_coverage_bps\":5000,\"gate\":null}",
    ),
    msg=json,
  )
  let empty = match @reporting.CitationQualitySummary::from_pages([]) {
    Ok(v) => v
    Err(_) => abort("empty summary rejected")
  }
  assert_eq(empty.valid_rate_bps(), 0)
  assert_eq(empty.diagram_source_coverage_bps(), 10_000)
  match @reporting.CitationQualitySummary::from_pages([page_a, page_a]) {
    Err(_) => ()
    Ok(_) => abort("duplicate page id rejected")
  }
  match @reporting.CitationPageMetrics::make("x", 0, 2, 2, 1, 0, 0, 0) {
    Err(_) => ()
    Ok(_) => abort("inconsistent citation sum rejected")
  }
  let bare = report_on(base_input(), sample_snapshot())
  assert_true(
    bare.to_json().contains("\"citation_quality\":null"),
    msg=bare.to_json(),
  )
  assert_true(
    report.report_hash() != bare.report_hash(),
    msg="citation quality participates in the hash",
  )
}

///|
/// Build a gate page input, aborting on unreachable fixture errors.
fn gate_page(
  id : String,
  package_identity : Bool,
  has_source_evidence : Bool,
  valid : Int32,
  source : Int32,
) -> @reporting.CitationGatePage {
  match
    @reporting.CitationGatePage::make(
      id, package_identity, has_source_evidence, valid, source,
    ) {
    Ok(page) => page
    Err(e) => abort("gate fixture rejected: " + e.message())
  }
}

///|
test "ADR-017 gate: >=60% passes, <60% blocks, exact threshold passes" {
  let exact_pages = [
    gate_page("modules/a", true, true, 6, 4),
    gate_page("modules/b", true, true, 4, 2),
  ]
  let exact = match
    @reporting.CitationSourceGate::evaluate(6_000, exact_pages) {
    Ok(v) => v
    Err(e) => abort("gate rejected: " + e.message())
  }
  assert_eq(exact.ratio_bps(), 6_000)
  assert_true(exact.passed(), msg="exact threshold passes")
  assert_true(!exact.waived(), msg="denominator 10 is not waived")
  assert_eq(exact.eligible_pages(), 2)
  assert_eq(exact.numerator(), 6)
  assert_eq(exact.denominator(), 10)
  assert_eq(exact.code(), "")

  let low_pages = [gate_page("modules/a", true, true, 10, 5)]
  let low = match @reporting.CitationSourceGate::evaluate(6_000, low_pages) {
    Ok(v) => v
    Err(e) => abort("gate rejected: " + e.message())
  }
  assert_true(!low.passed(), msg="50% is below 60%")
  assert_eq(low.code(), "citation_source_ratio_low")
  assert_true(
    low.failure_detail().contains("citation_source_ratio_low at aggregate:"),
    msg=low.failure_detail(),
  )
  assert_true(low.failure_detail().contains("numerator=5"), msg="numerator")
  assert_true(low.failure_detail().contains("denominator=10"), msg="denom")

  let high_pages = [gate_page("modules/a", true, true, 10, 8)]
  let high = match @reporting.CitationSourceGate::evaluate(6_000, high_pages) {
    Ok(v) => v
    Err(e) => abort("gate rejected: " + e.message())
  }
  assert_true(high.passed(), msg="80% passes")
  assert_eq(high.ratio_bps(), 8_000)
}

///|
test "ADR-017 gate exemptions: doc pages, source-less pools, sample floor, no-citation" {
  // Documentation-signal pages never enter numerator/denominator; pages whose
  // evidence pool has no source-code path are exempt; the remaining page has
  // source evidence but no citations and stays eligible (existing contract /
  // audit gates handle empty pages — it is not waived as exempt).
  let pages = [
    gate_page("config/config", false, true, 10, 0),
    gate_page("docs/guide", true, false, 10, 0),
    gate_page("modules/empty", true, true, 0, 0),
  ]
  let gate = match @reporting.CitationSourceGate::evaluate(6_000, pages) {
    Ok(v) => v
    Err(e) => abort("gate rejected: " + e.message())
  }
  assert_eq(gate.eligible_pages(), 1)
  assert_eq(gate.exempt_pages(), 1)
  assert_eq(gate.numerator(), 0)
  assert_eq(gate.denominator(), 0)
  assert_true(gate.waived(), msg="denominator 0 is below the sample floor")
  assert_true(gate.passed(), msg="sample floor waives the gate")

  // Denominator 9 is below the sample floor: waived even at 0%.
  let small = [gate_page("modules/a", true, true, 9, 0)]
  let small_gate = match @reporting.CitationSourceGate::evaluate(6_000, small) {
    Ok(v) => v
    Err(e) => abort("gate rejected: " + e.message())
  }
  assert_true(small_gate.waived(), msg="9 valid citations waived")
  assert_true(small_gate.passed(), msg="waived gate does not block")
  assert_eq(small_gate.code(), "")

  // A source-less pure-doc repository: every page exempt, denominator 0.
  let pure_doc = [
    gate_page("modules/a", true, false, 20, 0),
    gate_page("modules/b", true, false, 12, 0),
  ]
  let doc_gate = match
    @reporting.CitationSourceGate::evaluate(6_000, pure_doc) {
    Ok(v) => v
    Err(e) => abort("gate rejected: " + e.message())
  }
  assert_eq(doc_gate.exempt_pages(), 2)
  assert_eq(doc_gate.eligible_pages(), 0)
  assert_true(doc_gate.passed(), msg="pure-doc repository is exempt")

  // Threshold 0 explicitly disables the gate.
  let disabled = match
    @reporting.CitationSourceGate::evaluate(0, [
      gate_page("modules/a", true, true, 10, 0),
    ]) {
    Ok(v) => v
    Err(e) => abort("gate rejected: " + e.message())
  }
  assert_true(disabled.passed(), msg="threshold 0 disables the gate")
  assert_eq(disabled.threshold_bps(), 0)
  assert_eq(disabled.ratio_bps(), 0)
}

///|
test "ADR-017 gate serialization is deterministic, hashed, and leaks no page text" {
  let low = match
    @reporting.CitationSourceGate::evaluate(6_000, [
      gate_page("src/secret-token-path", true, true, 10, 5),
    ]) {
    Ok(v) => v
    Err(e) => abort("gate rejected: " + e.message())
  }
  assert_true(
    !low.failure_detail().contains("secret-token-path") &&
    !low.failure_detail().contains("src/"),
    msg="failure detail carries aggregate numbers only: " + low.failure_detail(),
  )
  let summary = match
    @reporting.CitationQualitySummary::from_pages([
      match
        @reporting.CitationPageMetrics::make("modules/a", 1, 10, 10, 0, 5, 0, 0) {
        Ok(v) => v
        Err(e) => abort(e.message())
      },
    ]) {
    Ok(v) => v
    Err(e) => abort(e.message())
  }
  let gated = summary.with_gate(low)
  let a = report_on(
    base_input().with_citation_quality(gated),
    sample_snapshot(),
  )
  let b = report_on(
    base_input().with_citation_quality(gated),
    sample_snapshot(),
  )
  assert_eq(a.to_json(), b.to_json())
  assert_true(
    a
    .to_json()
    .contains(
      "\"gate\":{\"threshold_bps\":6000,\"eligible_pages\":1,\"exempt_pages\":0,\"numerator\":5,\"denominator\":10,\"ratio_bps\":5000,\"waived\":false,\"passed\":false,\"code\":\"citation_source_ratio_low\"}",
    ),
    msg=a.to_json(),
  )
  let ungated = report_on(
    base_input().with_citation_quality(summary),
    sample_snapshot(),
  )
  assert_true(
    a.report_hash() != ungated.report_hash(),
    msg="gate participates in report hash",
  )
  match gated.gate() {
    Some(value) => assert_eq(value.code(), "citation_source_ratio_low")
    None => abort("attached gate missing")
  }
  // Duplicate page ids and out-of-range thresholds are rejected.
  let dup = [
    gate_page("modules/a", true, true, 1, 1),
    gate_page("modules/a", true, true, 1, 1),
  ]
  match @reporting.CitationSourceGate::evaluate(6_000, dup) {
    Err(_) => ()
    Ok(_) => abort("duplicate gate page id rejected")
  }
  match
    @reporting.CitationSourceGate::evaluate(10_001, [
      gate_page("modules/a", true, true, 1, 1),
    ]) {
    Err(_) => ()
    Ok(_) => abort("out-of-range threshold rejected")
  }
}
