// Blackbox L0 tests for the ADR-014 symbol graph consumption in generate and
// update reports. Offline only: spi fakes, no network, no clock.

///|
fn sr_run_generate(files : Array[@spi.FakeFile]) -> @usecases.GenerateReport {
  let source = must_spi(@spi.Source::make_local("/tmp/repo", ""), "source")
  let policy = must_spi(
    @spi.InventoryPolicy::make([], [], 100, 1_000_000),
    "policy",
  )
  let options = @usecases.GenerateOptions::default(
    "run-sym", source, policy, "model-x", "provider-x", "en", "2026-01-01T00:00:00Z",
  )
  let services = @usecases.Services::make(
    gen_git(files),
    CompatModel::make(model_caps(), gen_script("# Page\n\nbody", 8)),
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  must(
    @usecases.generate(services, options, @spi.FakeCancellationToken::make()),
    "generate ok",
  )
}

///|
test "generate report symbols match the fixture graph and repeat byte-identically" {
  let files : Array[@spi.FakeFile] = [
    gen_file("README.md", "# Demo\n\nHello."),
    gen_file(
      "src/main.mbt", "import { \"sample/app/src/model\" @model }\n\npub fn main() -> Int {\n  @model.value()\n}",
    ),
    gen_file("src/model/core.mbt", "pub fn value() -> Int {\n  1\n}"),
  ]
  let first_report = sr_run_generate(files)
  let second_report = sr_run_generate(files)
  let rendered = rb_render_generate(first_report)
  let repeated = rb_render_generate(second_report)
  match rendered.symbols() {
    None => abort("generate report must carry the symbols summary")
    Some(summary) => {
      assert_eq(summary.files_parsed(), 2)
      assert_eq(summary.symbols(), 2)
      assert_eq(summary.reference_edges(), 1)
      assert_eq(summary.unresolved_imports(), 0)
      let warnings = summary.warnings()
      assert_eq(warnings.length(), 1)
      assert_eq(warnings[0], "symbol-extract:unsupported:markdown")
    }
  }
  let coverage = rendered.coverage()
  assert_eq(coverage.graph_analyzed(), 2)
  assert_eq(coverage.graph_analyzed_ratio_bps(), 6_666)
  let json = rendered.to_json()
  assert_true(
    json.contains("\"graph_analyzed_ratio_bps\":6666"),
    msg="report carries independent graph analysis ratio: " + json,
  )
  assert_true(
    json.contains(
      "\"symbols\":{\"files_parsed\":2,\"symbols\":2,\"reference_edges\":1,\"unresolved_imports\":0,\"warnings\":[\"symbol-extract:unsupported:markdown\"]}",
    ),
    msg=json,
  )
  assert_eq(json, repeated.to_json())
  assert_eq(rendered.report_hash(), repeated.report_hash())
}

///|
test "incremental update report carries symbols from the same extractor" {
  let update = rb_incremental_update(base_options())
  let rendered = rb_render_update(update)
  match rendered.symbols() {
    None => abort("table-driven update report must carry symbols")
    Some(summary) => {
      assert_eq(summary.files_parsed(), 1)
      assert_eq(summary.symbols(), 1)
      assert_eq(summary.reference_edges(), 0)
      assert_eq(summary.unresolved_imports(), 0)
      let warnings = summary.warnings()
      assert_eq(warnings.length(), 1)
      assert_eq(warnings[0], "symbol-extract:unsupported:markdown")
    }
  }
  assert_true(
    rendered.to_json().contains("\"symbols\":{\"files_parsed\":1"),
    msg=rendered.to_json(),
  )
}
