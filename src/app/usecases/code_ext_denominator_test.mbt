// L1 offline regression: ESM/CJS TypeScript/JavaScript module extensions
// (.mjs/.cjs/.mts/.cts) are source code and belong to the JavaScript/TypeScript
// symbol-graph language family (not "text").

///|
test "ESM/CJS module extensions count in code denominators and symbol graph" {
  let files : Array[@spi.FakeFile] = [
    gen_file("README.md", "# Demo\n\nProject overview.\n"),
    gen_file(
      "pkg/a.mjs", "export function alphaMjs(x) {\n  return x + 1\n}\n\nexport function runMjs() {\n  return alphaMjs(1)\n}\n",
    ),
    gen_file(
      "pkg/b.cjs", "function betaCjs() {\n  return 2\n}\n\nmodule.exports = { betaCjs }\n",
    ),
    gen_file(
      "pkg/c.mts", "export function gammaMts(x: number): number {\n  return x * 2\n}\n",
    ),
    gen_file(
      "pkg/d.cts", "export function deltaCts(x: number): number {\n  return gammaMts(x)\n}\n",
    ),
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
    "generate for ESM/CJS code denominators",
  )
  let coverage = report.coverage
  assert_eq(coverage.eligible(), 5)
  assert_eq(coverage.eligible_code(), Some(4))
  assert_eq(coverage.eligible_supported_code(), Some(4))
  assert_eq(coverage.graph_analyzed(), 4)
  let graph_paths : Array[String] = []
  for p in coverage.graph_analyzed_paths() {
    graph_paths.push(p.to_string())
  }
  for expected in ["pkg/a.mjs", "pkg/b.cjs", "pkg/c.mts", "pkg/d.cts"] {
    assert_true(
      graph_paths.contains(expected),
      msg="missing " + expected + " in " + graph_paths.join(","),
    )
  }
  assert_true(!graph_paths.contains("README.md"))
  assert_eq(coverage.graph_analyzed_code_ratio_bps(), Some(10_000))
}

///|
test "empty supported source files count as graph-analyzed while staying empty-text skips" {
  let files : Array[@spi.FakeFile] = [
    gen_file("README.md", "# Demo\n\nProject overview.\n"),
    gen_file("pkg/mod.py", "def alpha():\n    return 1\n"),
    gen_file("pkg/empty_mod.py", ""),
    gen_file("pkg/empty.sh", ""),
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
    "generate for empty supported source files",
  )
  let coverage = report.coverage
  assert_eq(coverage.eligible(), 4)
  assert_eq(coverage.eligible_code(), Some(3))
  assert_eq(coverage.eligible_supported_code(), Some(2))
  // The empty Python file has a trivially empty symbol set, so it counts as
  // graph-analyzed; the empty .sh has no supported extractor and does not.
  assert_eq(coverage.graph_analyzed(), 2)
  assert_eq(coverage.graph_analyzed_code_ratio_bps(), Some(6666))
  let graph_paths : Array[String] = []
  for p in coverage.graph_analyzed_paths() {
    graph_paths.push(p.to_string())
  }
  assert_true(graph_paths.contains("pkg/mod.py"))
  assert_true(graph_paths.contains("pkg/empty_mod.py"))
  assert_true(!graph_paths.contains("pkg/empty.sh"))
  let mut saw_empty_skip = false
  for skip in coverage.skipped_entries() {
    if skip.path().to_string() == "pkg/empty_mod.py" &&
      skip.reason() == "empty-text" {
      saw_empty_skip = true
    }
  }
  assert_true(
    saw_empty_skip,
    msg="empty file remains an explicit empty-text skip",
  )
}
