// Blackbox L0 tests for the reporting-owned validation summary.

///|
test "validation category and severity use canonical spellings" {
  assert_eq(@reporting.ValidationCategory::References.to_string(), "references")
  assert_eq(@reporting.ValidationCategory::Links.to_string(), "links")
  assert_eq(@reporting.ValidationCategory::Mermaid.to_string(), "mermaid")
  assert_eq(
    @reporting.ValidationCategory::Frontmatter.to_string(),
    "frontmatter",
  )
  assert_eq(@reporting.ValidationSeverity::Error.to_string(), "error")
  assert_eq(@reporting.ValidationSeverity::Warning.to_string(), "warning")
}

///|
test "validation item exposes its fields" {
  let value = item(
    @reporting.ValidationCategory::Mermaid,
    @reporting.ValidationSeverity::Warning,
    "mermaid_repair",
    2,
  )
  assert_true(
    value.category() == @reporting.ValidationCategory::Mermaid,
    msg="category",
  )
  assert_true(
    value.severity() == @reporting.ValidationSeverity::Warning,
    msg="severity",
  )
  assert_eq(value.code(), "mermaid_repair")
  assert_eq(value.count(), 2)
}

///|
test "validation item rejects blank and control-character codes" {
  let blank = @reporting.ValidationItem::make(
    @reporting.ValidationCategory::Links,
    @reporting.ValidationSeverity::Error,
    "   ",
    1,
  )
  match blank {
    Ok(_) => abort("fixture: blank code must be rejected")
    Err(e) => assert_eq(e.message(), "field must not be empty: validation.code")
  }
  let control = @reporting.ValidationItem::make(
    @reporting.ValidationCategory::Links,
    @reporting.ValidationSeverity::Error,
    "bad\ncode",
    1,
  )
  match control {
    Ok(_) => abort("fixture: control characters must be rejected")
    Err(e) =>
      assert_eq(
        e.message(),
        "field contains control characters: validation.code",
      )
  }
}

///|
test "validation item rejects zero and negative counts" {
  match
    @reporting.ValidationItem::make(
      @reporting.ValidationCategory::Links,
      @reporting.ValidationSeverity::Error,
      "code",
      0,
    ) {
    Ok(_) => abort("fixture: zero count must be rejected")
    Err(e) => assert_eq(e.message(), "count must be positive: validation.count")
  }
  match
    @reporting.ValidationItem::make(
      @reporting.ValidationCategory::Links,
      @reporting.ValidationSeverity::Error,
      "code",
      -1,
    ) {
    Ok(_) => abort("fixture: negative count must be rejected")
    Err(e) =>
      assert_eq(e.message(), "value must not be negative: validation.count")
  }
}

///|
test "validation counts validate and total" {
  let counts = match @reporting.ValidationCounts::make(2, 3) {
    Ok(value) => value
    Err(e) => abort("fixture: counts rejected: " + e.message())
  }
  assert_eq(counts.errors(), 2)
  assert_eq(counts.warnings(), 3)
  assert_eq(counts.total(), 5)
  match @reporting.ValidationCounts::make(-1, 0) {
    Ok(_) => abort("fixture: negative errors must be rejected")
    Err(e) =>
      assert_eq(e.message(), "value must not be negative: validation.errors")
  }
  match @reporting.ValidationCounts::make(0, -1) {
    Ok(_) => abort("fixture: negative warnings must be rejected")
    Err(e) =>
      assert_eq(e.message(), "value must not be negative: validation.warnings")
  }
}

///|
test "empty validation summary has zero counts and no items" {
  let summary = @reporting.ValidationSummary::empty()
  assert_eq(summary.total_errors(), 0)
  assert_eq(summary.total_warnings(), 0)
  assert_eq(summary.items().length(), 0)
  assert_eq(
    summary.counts(@reporting.ValidationCategory::Frontmatter).total(),
    0,
  )
}

///|
test "validation summary computes per-family counts from injected items" {
  let summary = match
    @reporting.ValidationSummary::make([
      item(
        @reporting.ValidationCategory::References,
        @reporting.ValidationSeverity::Error,
        "unknown_evidence",
        2,
      ),
      item(
        @reporting.ValidationCategory::References,
        @reporting.ValidationSeverity::Warning,
        "sources_waived",
        1,
      ),
      item(
        @reporting.ValidationCategory::Mermaid,
        @reporting.ValidationSeverity::Warning,
        "mermaid_repair",
        3,
      ),
    ]) {
    Ok(value) => value
    Err(e) => abort("fixture: summary rejected: " + e.message())
  }
  assert_eq(
    summary.counts(@reporting.ValidationCategory::References).errors(),
    2,
  )
  assert_eq(
    summary.counts(@reporting.ValidationCategory::References).warnings(),
    1,
  )
  assert_eq(
    summary.counts(@reporting.ValidationCategory::Mermaid).warnings(),
    3,
  )
  assert_eq(summary.counts(@reporting.ValidationCategory::Links).total(), 0)
  assert_eq(summary.total_errors(), 2)
  assert_eq(summary.total_warnings(), 4)
}

///|
test "validation summary sorts items independent of injection order" {
  let summary = match
    @reporting.ValidationSummary::make([
      item(
        @reporting.ValidationCategory::Mermaid,
        @reporting.ValidationSeverity::Error,
        "z",
        1,
      ),
      item(
        @reporting.ValidationCategory::References,
        @reporting.ValidationSeverity::Warning,
        "b",
        1,
      ),
      item(
        @reporting.ValidationCategory::References,
        @reporting.ValidationSeverity::Error,
        "a",
        1,
      ),
    ]) {
    Ok(value) => value
    Err(e) => abort("fixture: summary rejected: " + e.message())
  }
  let items = summary.items()
  assert_true(
    items[0].category() == @reporting.ValidationCategory::References,
    msg="references first",
  )
  assert_true(
    items[0].severity() == @reporting.ValidationSeverity::Error,
    msg="errors before warnings",
  )
  assert_eq(items[0].code(), "a")
  assert_eq(items[1].code(), "b")
  assert_true(
    items[2].category() == @reporting.ValidationCategory::Mermaid,
    msg="mermaid last",
  )
}

///|
test "validation summary merges identical item keys" {
  let summary = match
    @reporting.ValidationSummary::make([
      item(
        @reporting.ValidationCategory::Links,
        @reporting.ValidationSeverity::Error,
        "unsafe_link",
        2,
      ),
      item(
        @reporting.ValidationCategory::Links,
        @reporting.ValidationSeverity::Error,
        "unsafe_link",
        3,
      ),
    ]) {
    Ok(value) => value
    Err(e) => abort("fixture: summary rejected: " + e.message())
  }
  assert_eq(summary.items().length(), 1)
  assert_eq(summary.items()[0].count(), 5)
  assert_eq(summary.counts(@reporting.ValidationCategory::Links).errors(), 5)
}

///|
test "validation summary keeps different codes and severities separate" {
  let summary = match
    @reporting.ValidationSummary::make([
      item(
        @reporting.ValidationCategory::Links,
        @reporting.ValidationSeverity::Error,
        "unsafe_link",
        1,
      ),
      item(
        @reporting.ValidationCategory::Links,
        @reporting.ValidationSeverity::Warning,
        "unsafe_link",
        1,
      ),
    ]) {
    Ok(value) => value
    Err(e) => abort("fixture: summary rejected: " + e.message())
  }
  assert_eq(summary.items().length(), 2)
  assert_eq(summary.total_errors(), 1)
  assert_eq(summary.total_warnings(), 1)
}

///|
test "validation summary rejects per-family count overflow" {
  let summary = @reporting.ValidationSummary::make([
    item(
      @reporting.ValidationCategory::Links,
      @reporting.ValidationSeverity::Error,
      "first",
      2147483647,
    ),
    item(
      @reporting.ValidationCategory::Links,
      @reporting.ValidationSeverity::Error,
      "second",
      1,
    ),
  ])
  match summary {
    Ok(_) => abort("fixture: family overflow must be rejected")
    Err(e) =>
      assert_eq(e.message(), "validation count exceeds the supported range")
  }
}

///|
test "validation summary rejects aggregated count overflow" {
  let summary = @reporting.ValidationSummary::make([
    item(
      @reporting.ValidationCategory::References,
      @reporting.ValidationSeverity::Error,
      "overflow",
      2147483647,
    ),
    item(
      @reporting.ValidationCategory::References,
      @reporting.ValidationSeverity::Error,
      "overflow",
      1,
    ),
  ])
  match summary {
    Ok(_) => abort("fixture: overflow must be rejected")
    Err(e) =>
      assert_eq(e.message(), "validation count exceeds the supported range")
  }
}
