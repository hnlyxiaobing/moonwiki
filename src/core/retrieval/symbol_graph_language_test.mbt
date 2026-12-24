// L0 tests for ADR-042 `symbol_graph_language_supported` denominator helper.

///|
test "symbol_graph_language_supported matches sg language families" {
  // ADR-051/053: python, java and vue join the supported subset; equal-or-stronger
  // coverage keeps rust/c/markdown/text negative cases and adds case checks.
  for
    supported in [
      "moonbit", "MoonBit", " go ", "go", "javascript", "js", "typescript", "ts",
      "python", "Python", " java ", "Java", "vue", "Vue", " vue ",
    ] {
    assert_true(
      @retrieval.symbol_graph_language_supported(supported),
      msg="expected supported: " + supported,
    )
  }
  for unsupported in ["rust", "text", "", "c", "markdown", "svelte"] {
    assert_true(
      !@retrieval.symbol_graph_language_supported(unsupported),
      msg="expected unsupported: " + unsupported,
    )
  }
}
