// L0 tests for ADR-042 `symbol_graph_language_supported` denominator helper.

///|
test "symbol_graph_language_supported matches sg language families" {
  for
    supported in [
      "moonbit", "MoonBit", " go ", "go", "javascript", "js", "typescript", "ts",
    ] {
    assert_true(
      @retrieval.symbol_graph_language_supported(supported),
      msg="expected supported: " + supported,
    )
  }
  for unsupported in ["python", "rust", "java", "text", "", "c", "markdown"] {
    assert_true(
      !@retrieval.symbol_graph_language_supported(unsupported),
      msg="expected unsupported: " + unsupported,
    )
  }
}
