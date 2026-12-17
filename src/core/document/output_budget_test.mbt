// L0 tests for the per-page output budget (ADR-012 §A).

///|
test "output budget: base scales with evidence and stays inside bounds" {
  assert_true(
    @document.page_output_token_budget(@document.DocKind::Module, 0) == 5_000,
    msg="module base",
  )
  assert_true(
    @document.page_output_token_budget(@document.DocKind::Module, 8_000) ==
    6_000,
    msg="evidence adds chars/8 tokens",
  )
  assert_true(
    @document.page_output_token_budget(@document.DocKind::Index, 0) ==
    @document.PAGE_OUTPUT_TOKENS_MIN,
    msg="tiny kind is clamped up to the minimum",
  )
  assert_true(
    @document.page_output_token_budget(
      @document.DocKind::Architecture,
      10_000_000,
    ) ==
    @document.PAGE_OUTPUT_TOKENS_MAX,
    msg="huge evidence is clamped to the maximum",
  )
  assert_true(
    @document.page_output_token_budget(@document.DocKind::Module, -5) == 5_000,
    msg="negative evidence is treated as zero",
  )
}

///|
test "output budget: explicit override is clamped and zero means derive" {
  assert_true(
    @document.resolve_page_output_token_budget(
      @document.DocKind::Module,
      0,
      0,
      0,
    ) ==
    5_000,
    msg="zero derives",
  )
  assert_true(
    @document.resolve_page_output_token_budget(
      @document.DocKind::Module,
      0,
      10,
      0,
    ) ==
    @document.PAGE_OUTPUT_TOKENS_OVERRIDE_MIN,
    msg="small override clamps up",
  )
  assert_true(
    @document.resolve_page_output_token_budget(
      @document.DocKind::Module,
      0,
      99_999,
      0,
    ) ==
    @document.PAGE_OUTPUT_TOKENS_MAX,
    msg="large override clamps down",
  )
  assert_true(
    @document.resolve_page_output_token_budget(
      @document.DocKind::Module,
      0,
      7_000,
      0,
    ) ==
    7_000,
    msg="in-range override is honoured",
  )
}

///|
test "output budget: provider capability caps derived budgets only" {
  assert_true(
    @document.resolve_page_output_token_budget(
      @document.DocKind::Architecture,
      10_000_000,
      0,
      2_048,
    ) ==
    2_048,
    msg="derived budget is capped by the provider capability",
  )
  assert_true(
    @document.resolve_page_output_token_budget(
      @document.DocKind::Module,
      0,
      7_000,
      2_048,
    ) ==
    7_000,
    msg="an explicit override is trusted input, not a derived budget",
  )
  assert_true(
    @document.resolve_page_output_token_budget(
      @document.DocKind::Module,
      0,
      99_999,
      2_048,
    ) ==
    @document.PAGE_OUTPUT_TOKENS_MAX,
    msg="an explicit override still respects the product ceiling",
  )
  assert_true(
    @document.resolve_page_output_token_budget(
      @document.DocKind::Module,
      0,
      0,
      0,
    ) ==
    5_000,
    msg="zero capability means no provider limit",
  )
  assert_true(
    @document.resolve_page_output_token_budget(
      @document.DocKind::Module,
      0,
      0,
      100_000,
    ) ==
    5_000,
    msg="a high capability never raises our own budget",
  )
  assert_true(
    @document.resolve_page_output_token_budget(
      @document.DocKind::Module,
      0,
      0,
      500,
    ) ==
    500,
    msg="provider cap below the floor is still honoured for derived budgets",
  )
}
