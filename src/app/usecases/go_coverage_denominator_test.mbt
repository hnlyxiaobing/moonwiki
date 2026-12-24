// L1 offline regression for T4/ADR-042/048 Go symbol graph and code
// denominators (ADR-051 updated: Python/Java also count in supported_code):
// Go and Python files count in eligible_code, eligible_supported_code and
// graph_analyzed; C code counts in eligible_code only; docs count in
// neither code denominator; graph_analyzed_code_ratio_bps uses eligible_code
// (denominator definition unchanged by ADR-051) while
// graph_analyzed_ratio_bps keeps the legacy all-eligible denominator.
// Offline fake git and model only; no network or clock.

///|
test "T4 Go denominator: eligible_code vs eligible_supported_code vs graph_analyzed" {
  let files : Array[@spi.FakeFile] = [
    gen_file("README.md", "# Demo\n\nProject overview.\n"),
    gen_file(
      "pkg/a.go", "package a\n\nfunc Alpha(x int) int {\n\tif x > 0 {\n\t\treturn x\n\t}\n\treturn 0\n}\n",
    ),
    gen_file(
      "pkg/b.go", "package b\n\nfunc Beta() int {\n\treturn Alpha(1)\n}\n",
    ),
    gen_file("tools/run.py", "def run():\n    return 1\n"),
    gen_file("native/helper.c", "int helper(void) { return 1; }\n"),
  ]
  let model = LegacyBlocksModel::make(model_caps(), [])
  let services = @usecases.Services::make(
    gen_git(files),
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
    "generate for Go code denominators",
  )
  let coverage = report.coverage
  assert_eq(coverage.eligible(), 5)
  assert_eq(coverage.eligible_code(), Some(4))
  assert_eq(coverage.eligible_supported_code(), Some(3))
  assert_eq(coverage.graph_analyzed(), 3)
  let graph_paths : Array[String] = []
  for p in coverage.graph_analyzed_paths() {
    graph_paths.push(p.to_string())
  }
  assert_true(graph_paths.contains("pkg/a.go"), msg=graph_paths.join(","))
  assert_true(graph_paths.contains("pkg/b.go"), msg=graph_paths.join(","))
  assert_true(graph_paths.contains("tools/run.py"), msg=graph_paths.join(","))
  assert_true(!graph_paths.contains("native/helper.c"))
  assert_true(!graph_paths.contains("README.md"))
  assert_eq(coverage.graph_analyzed_code_ratio_bps(), Some(7_500))
  assert_eq(coverage.graph_analyzed_ratio_bps(), 6_000)
  assert_true(coverage.graph_analyzed_ratio_bps() != 7_500)
  let cov_json = coverage.to_json()
  assert_true(cov_json.contains("\"eligible_code\":4"), msg=cov_json)
  assert_true(cov_json.contains("\"eligible_supported_code\":3"), msg=cov_json)
  assert_true(
    cov_json.contains("\"graph_analyzed_code_ratio_bps\":7500"),
    msg=cov_json,
  )
  match report.report {
    Some(r) => {
      let report_json = r.to_json()
      assert_true(!report_json.contains("eligible_code"))
      assert_true(!report_json.contains("graph_analyzed_code_ratio_bps"))
      assert_true(report_json.contains("\"graph_analyzed_ratio_bps\":6000"))
    }
    None => abort("expected committed report for Go denominator run")
  }
}
