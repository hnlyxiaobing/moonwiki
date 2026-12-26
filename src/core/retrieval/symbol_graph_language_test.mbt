///|
test "symbol_graph_language_supported matches sg language families" {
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
