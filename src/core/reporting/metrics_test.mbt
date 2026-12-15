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
      "\"package_visibility\":{\"recognized\":4,\"deep\":2,\"thin\":1,\"visible\":3,\"percent_bps\":7500,\"complete\":false}",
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
      "\"citation_quality\":{\"pages\":[{\"page_id\":\"modules/a\",\"distinct_sources\":1,\"citations\":1,\"valid_citations\":1,\"dangling_evidence_ids\":0,\"source_citations\":1,\"diagrams\":1,\"sourced_diagrams\":0},{\"page_id\":\"overview\",\"distinct_sources\":2,\"citations\":4,\"valid_citations\":3,\"dangling_evidence_ids\":1,\"source_citations\":2,\"diagrams\":1,\"sourced_diagrams\":1}],\"total_citations\":5,\"valid_citations\":4,\"valid_citation_rate_bps\":8000,\"dangling_evidence_ids\":1,\"source_citations\":3,\"source_citation_ratio_bps\":6000,\"diagrams\":2,\"sourced_diagrams\":1,\"diagram_source_coverage_bps\":5000}",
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
