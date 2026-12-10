// Blackbox L0 tests for the stable reporting error diagnostics.

///|
test "reporting error messages are stable and field-specific" {
  match
    @reporting.ValidationItem::make(
      @reporting.ValidationCategory::References,
      @reporting.ValidationSeverity::Error,
      "",
      1,
    ) {
    Ok(_) => abort("fixture: empty code must be rejected")
    Err(e) => assert_eq(e.message(), "field must not be empty: validation.code")
  }
  match @reporting.Usage::make(-1L, 0L, 0L) {
    Ok(_) => abort("fixture: negative tokens must be rejected")
    Err(e) =>
      assert_eq(e.message(), "value must not be negative: usage.input_tokens")
  }
  match
    @reporting.IndexManifest::make(
      2,
      "https://example.com/repo",
      Some("abc"),
      "2026-01-01T00:00:00Z",
      1,
      1,
      ["moonbit"],
      @reporting.IndexMode::Bm25,
      None,
      true,
    ) {
    Ok(_) => abort("fixture: version 2 must be rejected")
    Err(e) => assert_eq(e.message(), "unsupported schema_version: 2")
  }
  match
    @reporting.IndexManifest::make(
      1,
      "https://user:token@example.com/repo",
      Some("abc"),
      "2026-01-01T00:00:00Z",
      1,
      1,
      ["moonbit"],
      @reporting.IndexMode::Bm25,
      None,
      true,
    ) {
    Ok(_) => abort("fixture: credentialed URL must be rejected")
    Err(e) => {
      assert_eq(e.message(), "repo_url must not contain credentials")
      assert_true(!e.message().contains("token"), msg="must not echo secret")
    }
  }
}
