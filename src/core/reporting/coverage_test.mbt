// Blackbox L0 tests for the coverage aggregation.
//
// `@model.sample_snapshot()` has four eligible entries (README.md,
// src/Util.mbt, src/lib.mbt, src/util_test.mbt) and one ineligible entry
// (docs/notes.md).

///|
test "empty coverage input leaves every eligible path uncovered" {
  let summary = match
    @reporting.CoverageSummary::from_input(
      sample_snapshot(),
      @reporting.CoverageInput::empty(),
    ) {
    Ok(value) => value
    Err(e) => abort("fixture: coverage rejected: " + e.message())
  }
  assert_eq(summary.eligible(), 4)
  assert_eq(summary.analyzed(), 0)
  assert_eq(summary.skipped(), 0)
  assert_eq(summary.uncovered(), 4)
  assert_eq(summary.analyzed_paths().length(), 0)
  assert_eq(summary.skipped_entries().length(), 0)
  assert_eq(summary.skipped_reasons().length(), 0)
}

///|
test "coverage counts distinct analyzed eligible paths" {
  let input = @reporting.CoverageInput::make(
    [path("src/lib.mbt"), path("README.md")],
    [],
  )
  let summary = match
    @reporting.CoverageSummary::from_input(sample_snapshot(), input) {
    Ok(value) => value
    Err(e) => abort("fixture: coverage rejected: " + e.message())
  }
  assert_eq(summary.eligible(), 4)
  assert_eq(summary.analyzed(), 2)
  assert_eq(summary.skipped(), 0)
  assert_eq(summary.uncovered(), 2)
  assert_eq(summary.analyzed_paths()[0].to_string(), "README.md")
  assert_eq(summary.analyzed_paths()[1].to_string(), "src/lib.mbt")
}

///|
test "coverage collapses duplicate analyzed paths" {
  let input = @reporting.CoverageInput::make(
    [path("src/lib.mbt"), path("src/lib.mbt"), path("src/Util.mbt")],
    [],
  )
  let summary = match
    @reporting.CoverageSummary::from_input(sample_snapshot(), input) {
    Ok(value) => value
    Err(e) => abort("fixture: coverage rejected: " + e.message())
  }
  assert_eq(summary.analyzed(), 2)
  assert_eq(summary.uncovered(), 2)
}

///|
test "coverage counts skipped eligible paths and exposes records" {
  let input = @reporting.CoverageInput::make([path("src/lib.mbt")], [
    skip("src/Util.mbt", "low value"),
  ])
  let summary = match
    @reporting.CoverageSummary::from_input(sample_snapshot(), input) {
    Ok(value) => value
    Err(e) => abort("fixture: coverage rejected: " + e.message())
  }
  assert_eq(summary.skipped(), 1)
  assert_eq(summary.uncovered(), 2)
  let entries = summary.skipped_entries()
  assert_eq(entries.length(), 1)
  assert_eq(entries[0].path().to_string(), "src/Util.mbt")
  assert_eq(entries[0].reason(), "low value")
}

///|
test "an analyzed path wins over a skip record for the same path" {
  let input = @reporting.CoverageInput::make([path("src/lib.mbt")], [
    skip("src/lib.mbt", "duplicate"),
    skip("src/Util.mbt", "low value"),
  ])
  let summary = match
    @reporting.CoverageSummary::from_input(sample_snapshot(), input) {
    Ok(value) => value
    Err(e) => abort("fixture: coverage rejected: " + e.message())
  }
  assert_eq(summary.analyzed(), 1)
  assert_eq(summary.skipped(), 1)
  assert_eq(summary.uncovered(), 2)
  assert_eq(summary.skipped_reasons().length(), 1)
  assert_eq(summary.skipped_reasons()[0].reason(), "low value")
}

///|
test "identical duplicate skip records collapse" {
  let input = @reporting.CoverageInput::make([], [
    skip("src/Util.mbt", "low value"),
    skip("src/Util.mbt", "low value"),
  ])
  let summary = match
    @reporting.CoverageSummary::from_input(sample_snapshot(), input) {
    Ok(value) => value
    Err(e) => abort("fixture: coverage rejected: " + e.message())
  }
  assert_eq(summary.skipped(), 1)
  assert_eq(summary.skipped_reasons()[0].count(), 1)
}

///|
test "conflicting skip reasons for one path are rejected" {
  let input = @reporting.CoverageInput::make([], [
    skip("src/Util.mbt", "low value"),
    skip("src/Util.mbt", "generated"),
  ])
  match @reporting.CoverageSummary::from_input(sample_snapshot(), input) {
    Ok(_) => abort("fixture: conflicting reasons must be rejected")
    Err(e) =>
      assert_eq(e.message(), "path has conflicting skip reasons: src/Util.mbt")
  }
}

///|
test "coverage rejects paths outside the snapshot" {
  let analyzed = @reporting.CoverageInput::make([path("missing.mbt")], [])
  match @reporting.CoverageSummary::from_input(sample_snapshot(), analyzed) {
    Ok(_) => abort("fixture: unknown analyzed path must be rejected")
    Err(e) =>
      assert_eq(
        e.message(),
        "coverage path is not in the snapshot: missing.mbt",
      )
  }
  let skipped = @reporting.CoverageInput::make([], [skip("missing.mbt", "x")])
  match @reporting.CoverageSummary::from_input(sample_snapshot(), skipped) {
    Ok(_) => abort("fixture: unknown skipped path must be rejected")
    Err(e) =>
      assert_eq(
        e.message(),
        "coverage path is not in the snapshot: missing.mbt",
      )
  }
}

///|
test "coverage rejects inventory-ineligible paths" {
  let analyzed = @reporting.CoverageInput::make([path("docs/notes.md")], [])
  match @reporting.CoverageSummary::from_input(sample_snapshot(), analyzed) {
    Ok(_) => abort("fixture: ineligible analyzed path must be rejected")
    Err(e) =>
      assert_eq(e.message(), "coverage path is not eligible: docs/notes.md")
  }
  let skipped = @reporting.CoverageInput::make([], [
    skip("docs/notes.md", "out of scope"),
  ])
  match @reporting.CoverageSummary::from_input(sample_snapshot(), skipped) {
    Ok(_) => abort("fixture: ineligible skipped path must be rejected")
    Err(e) =>
      assert_eq(e.message(), "coverage path is not eligible: docs/notes.md")
  }
}

///|
test "skip reasons aggregate and sort deterministically" {
  let input = @reporting.CoverageInput::make([path("README.md")], [
    skip("src/lib.mbt", "vendored"),
    skip("src/Util.mbt", "low value"),
    skip("src/util_test.mbt", "low value"),
  ])
  let summary = match
    @reporting.CoverageSummary::from_input(sample_snapshot(), input) {
    Ok(value) => value
    Err(e) => abort("fixture: coverage rejected: " + e.message())
  }
  assert_eq(summary.skipped(), 3)
  assert_eq(summary.uncovered(), 0)
  let reasons = summary.skipped_reasons()
  assert_eq(reasons.length(), 2)
  assert_eq(reasons[0].reason(), "low value")
  assert_eq(reasons[0].count(), 2)
  assert_eq(reasons[1].reason(), "vendored")
  assert_eq(reasons[1].count(), 1)
}

///|
test "coverage input keeps its own view and does not alias caller arrays" {
  let analyzed : Array[@model.RepoPath] = [path("src/lib.mbt")]
  let input = @reporting.CoverageInput::make(analyzed, [])
  analyzed.push(path("README.md"))
  assert_eq(input.analyzed().length(), 1)
  assert_eq(input.skipped().length(), 0)
}

///|
test "coverage skip validates its reason" {
  match @reporting.CoverageSkip::make(path("src/lib.mbt"), "  ") {
    Ok(_) => abort("fixture: blank reason must be rejected")
    Err(e) => assert_eq(e.message(), "field must not be empty: coverage.reason")
  }
  match @reporting.CoverageSkip::make(path("src/lib.mbt"), "bad\nreason") {
    Ok(_) => abort("fixture: control characters must be rejected")
    Err(e) =>
      assert_eq(
        e.message(),
        "field contains control characters: coverage.reason",
      )
  }
}

///|
test "documented coverage tracks distinct cited sources separately" {
  let input = @reporting.CoverageInput::make([path("src/lib.mbt")], []).with_documented([
      path("src/lib.mbt"),
      path("README.md"),
      path("src/lib.mbt"),
    ],
  )
  let summary = match
    @reporting.CoverageSummary::from_input(sample_snapshot(), input) {
    Ok(value) => value
    Err(e) => abort("fixture: coverage rejected: " + e.message())
  }
  assert_eq(summary.documented(), 2)
  assert_eq(summary.documented_paths()[0].to_string(), "README.md")
  assert_eq(summary.documented_paths()[1].to_string(), "src/lib.mbt")
  assert_true(summary.is_documented(path("README.md")), msg="README cited")
  assert_true(!summary.is_documented(path("src/Util.mbt")), msg="not unsaid")
  assert_eq(summary.analyzed(), 1)
  assert_eq(summary.indexed(), 0)
}

///|
test "documented coverage rejects unknown and ineligible paths" {
  let unknown = @reporting.CoverageInput::empty().with_documented([
    path("missing.mbt"),
  ])
  match @reporting.CoverageSummary::from_input(sample_snapshot(), unknown) {
    Ok(_) => abort("unknown documented path must be rejected")
    Err(e) =>
      assert_eq(
        e.message(),
        "coverage path is not in the snapshot: missing.mbt",
      )
  }
  let ineligible = @reporting.CoverageInput::empty().with_documented([
    path("docs/notes.md"),
  ])
  match @reporting.CoverageSummary::from_input(sample_snapshot(), ineligible) {
    Ok(_) => abort("ineligible documented path must be rejected")
    Err(e) =>
      assert_eq(e.message(), "coverage path is not eligible: docs/notes.md")
  }
}

///|
test "coverage markdown lists uncovered and reasons without full file dumps" {
  let input = @reporting.CoverageInput::make([path("README.md")], [
      skip("src/util_test.mbt", "test only"),
    ])
    .with_indexed([path("README.md"), path("src/lib.mbt")])
    .with_documented([path("README.md")])
  let summary = match
    @reporting.CoverageSummary::from_input(sample_snapshot(), input) {
    Ok(value) => value
    Err(e) => abort("fixture: coverage rejected: " + e.message())
  }
  let markdown = @reporting.coverage_markdown(summary, None)
  assert_true(markdown.contains("- documented: 1"), msg=markdown)
  assert_true(markdown.contains("- indexed: 2"), msg=markdown)
  assert_true(markdown.contains("## Uncovered files"), msg=markdown)
  assert_true(markdown.contains("`src/Util.mbt`:"), msg=markdown)
  assert_true(!markdown.contains("## Analyzed files"), msg=markdown)
  assert_true(!markdown.contains("## Skipped files"), msg=markdown)
  let json = summary.to_json()
  assert_true(json.contains("\"documented\":1"), msg=json)
  assert_true(json.contains("\"documented_files\":[\"README.md\"]"), msg=json)
}

///|
test "ADR-028 coverage ratios expose explicit eligible denominators" {
  let input = @reporting.CoverageInput::make([path("src/lib.mbt")], [])
    .with_indexed([path("src/lib.mbt"), path("README.md")])
    .with_documented([path("src/lib.mbt")])
    .with_graph_analyzed([path("src/lib.mbt"), path("README.md")])
  let summary = match
    @reporting.CoverageSummary::from_input(sample_snapshot(), input) {
    Ok(value) => value
    Err(e) => abort("fixture: coverage rejected: " + e.message())
  }
  assert_eq(summary.eligible(), 4)
  assert_eq(summary.analyzed_ratio_bps(), 2_500)
  assert_eq(summary.indexed_ratio_bps(), 5_000)
  assert_eq(summary.documented_ratio_bps(), 2_500)
  assert_eq(summary.graph_analyzed(), 2)
  assert_eq(summary.graph_analyzed_ratio_bps(), 5_000)
  assert_eq(summary.graph_analyzed_paths()[0].to_string(), "README.md")
  assert_eq(summary.graph_analyzed_paths()[1].to_string(), "src/lib.mbt")
  let json = summary.to_json()
  assert_true(
    json.contains("\"analyzed_ratio_bps\":2500"),
    msg="coverage JSON exposes analyzed ratio: " + json,
  )
  assert_true(
    json.contains("\"indexed_ratio_bps\":5000"),
    msg="coverage JSON exposes indexed ratio: " + json,
  )
  assert_true(
    json.contains("\"documented_ratio_bps\":2500"),
    msg="coverage JSON exposes documented ratio: " + json,
  )
  assert_true(
    json.contains("\"graph_analyzed\":2") &&
    json.contains("\"graph_analyzed_ratio_bps\":5000"),
    msg="coverage JSON exposes graph analysis ratio: " + json,
  )
}

///|
test "coverage graph_analyzed rejects unknown and ineligible paths" {
  let unknown = @reporting.CoverageInput::empty().with_graph_analyzed([
    path("missing.mbt"),
  ])
  match @reporting.CoverageSummary::from_input(sample_snapshot(), unknown) {
    Ok(_) => abort("unknown graph_analyzed path must be rejected")
    Err(e) =>
      assert_eq(
        e.message(),
        "coverage path is not in the snapshot: missing.mbt",
      )
  }
  let ineligible = @reporting.CoverageInput::empty().with_graph_analyzed([
    path("docs/notes.md"),
  ])
  match @reporting.CoverageSummary::from_input(sample_snapshot(), ineligible) {
    Ok(_) => abort("ineligible graph_analyzed path must be rejected")
    Err(e) =>
      assert_eq(e.message(), "coverage path is not eligible: docs/notes.md")
  }
}

///|
test "ADR-028 coverage JSON with documented files is valid JSON" {
  let input = @reporting.CoverageInput::make([path("src/lib.mbt")], []).with_documented([
      path("src/lib.mbt"),
    ],
  )
  let summary = match
    @reporting.CoverageSummary::from_input(sample_snapshot(), input) {
    Ok(value) => value
    Err(e) => abort("fixture: coverage rejected: " + e.message())
  }
  let parsed = @json.parse(summary.to_json()) catch {
    e => abort("coverage JSON must parse: " + e.to_string())
  }
  let _ = parsed
}
