///|
fn contract_check_fields(
  label : String,
  text : String,
  required : Array[String],
) -> Unit {
  if text.contains("\r") {
    abort(label + " must use LF only")
  }
  let parsed = @json.parse(text) catch {
    _ => abort(label + " must parse as JSON: " + text)
  }
  let fields = match parsed {
    @json.Json::Object(map) => map
    _ => abort(label + " must be a JSON object")
  }
  for key in required {
    if fields.get(key) is None {
      abort(label + " missing required field " + key + ": " + text)
    }
  }
  match fields.get("schema_version") {
    Some(@json.Json::Number(value, ..)) =>
      if value != 1.0 {
        abort(label + " schema_version must be 1")
      }
    _ => abort(label + " schema_version must be a number")
  }
}

///|
test "artifact contract: report/coverage/scope/index manifest expose schema v1 public fields" {
  let report = base_report().to_json()
  assert_eq(report, base_report().to_json())
  contract_check_fields("report.json", report, [
    "schema_version", "report_hash", "tool_version", "model", "provider", "language",
    "commit", "snapshot_id", "run_id", "generated_at", "pages", "phases", "usage",
    "validation", "coverage", "warnings", "warning_groups", "errors", "cost_capped",
    "partial", "pricing", "sensitive_scan", "package_visibility", "citation_quality",
    "symbols", "legacy_layout_detected", "commit_reason", "scope_contracted", "deep_packages",
    "thin_packages", "listed_packages", "usage_accounting",
  ])
  let coverage = match
    @reporting.CoverageSummary::from_input(
      sample_snapshot(),
      @reporting.CoverageInput::empty(),
    ) {
    Ok(value) => value
    Err(e) => abort("coverage fixture: " + e.message())
  }
  let coverage_json = coverage.to_json()
  assert_eq(coverage_json, coverage.to_json())
  contract_check_fields("coverage.json", coverage_json, [
    "schema_version", "eligible", "analyzed", "skipped", "uncovered", "skipped_reasons",
    "skipped_files", "analyzed_files", "indexed", "indexed_files", "uncovered_files",
    "documented", "documented_files", "graph_analyzed", "graph_analyzed_files",
  ])
  let scope = base_scope().to_json()
  assert_eq(scope, base_scope().to_json())
  contract_check_fields("scope.json", scope, [
    "schema_version", "mode", "selected_packages", "excluded_packages", "deep_packages",
    "thin_packages", "scores", "budget_pages", "contracted",
  ])
  let manifest = bm25_manifest().to_json()
  assert_eq(manifest, bm25_manifest().to_json())
  contract_check_fields("index/manifest.json", manifest, [
    "schema_version", "repo_url", "commit", "generated_at", "file_count", "chunk_count",
    "languages", "index_mode", "embedding_model", "complete", "bm25_index", "commit_reason",
    "skipped_files", "skipped_reasons",
  ])
}
