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

// ADR-022: contract-driven output budget and unknown-capability handling.

///|
test "ADR-022/ADR-026 contract output budget derives from page contract and language" {
  assert_eq(
    @document.page_contract_output_tokens(@document.DocKind::Architecture, "zh"),
    10_400,
  )
  assert_eq(
    @document.page_contract_output_tokens(@document.DocKind::Architecture, "en"),
    5_200,
  )
  assert_eq(
    @document.page_contract_output_tokens(@document.DocKind::Module, "zh"),
    6_400,
  )
  assert_eq(
    @document.page_preferred_output_tokens(
      @document.DocKind::Architecture,
      "zh",
    ),
    13_000,
  )
  assert_eq(
    @document.page_preferred_output_tokens(@document.DocKind::Module, "zh"),
    8_000,
  )
  // ADR-026: Flow/Api pages must not be left on the old 2750-token budget;
  // strict PageJson structure needs at least the 4096-token preferred floor.
  assert_true(
    @document.page_preferred_output_tokens(@document.DocKind::Flow, "zh") >=
    4_096,
    msg="Flow preferred budget covers strict PageJson structure",
  )
  assert_true(
    @document.page_preferred_output_tokens(@document.DocKind::Api, "zh") >=
    4_096,
    msg="Api preferred budget covers strict PageJson structure",
  )
}

///|
test "ADR-022 output plan: unknown capability is not a 2048 hard cap" {
  let arch = @document.plan_page_output_tokens(
    @document.DocKind::Architecture,
    "zh",
    0,
    0,
  )
  assert_true(arch.capability_unknown())
  assert_eq(arch.required_tokens(), 10_400)
  assert_eq(arch.preferred_tokens(), 13_000)
  assert_eq(arch.request_tokens(), 8_192)
  assert_true(
    arch.compact(),
    msg="required 10400 exceeds unknown fallback 8192",
  )
  let module_plan = @document.plan_page_output_tokens(
    @document.DocKind::Module,
    "zh",
    0,
    0,
  )
  assert_eq(module_plan.request_tokens(), 8_000)
  assert_true(
    !module_plan.compact(),
    msg="module preferred 8000 fits the fallback",
  )
}

///|
test "ADR-022 output plan: declared capability and explicit override precedence" {
  let cap_low = @document.plan_page_output_tokens(
    @document.DocKind::Module,
    "zh",
    0,
    2_048,
  )
  assert_eq(cap_low.request_tokens(), 2_048)
  assert_true(cap_low.compact(), msg="declared 2048 is below module minimum")
  let cap_mid = @document.plan_page_output_tokens(
    @document.DocKind::Architecture,
    "zh",
    0,
    10_500,
  )
  assert_eq(cap_mid.request_tokens(), 10_500)
  assert_true(!cap_mid.compact(), msg="10500 covers 10400 minimum")
  let cap_high = @document.plan_page_output_tokens(
    @document.DocKind::Architecture,
    "zh",
    0,
    16_384,
  )
  assert_eq(cap_high.request_tokens(), 13_000)
  let override_ok = @document.plan_page_output_tokens(
    @document.DocKind::Module,
    "zh",
    7_000,
    2_048,
  )
  assert_eq(override_ok.request_tokens(), 7_000)
  assert_true(!override_ok.compact())
  let override_low = @document.plan_page_output_tokens(
    @document.DocKind::Module,
    "zh",
    3_000,
    0,
  )
  assert_eq(override_low.request_tokens(), 3_000)
  assert_true(override_low.compact())
  let override_clamped = @document.plan_page_output_tokens(
    @document.DocKind::Module,
    "zh",
    99_999,
    0,
  )
  assert_eq(override_clamped.request_tokens(), @document.PAGE_OUTPUT_TOKENS_MAX)
}

///|
test "ADR-022 completeness advisory classification keeps trust codes blocking" {
  assert_true(
    @document.ValidationCode::ContractTooShort.is_completeness_advisory(),
  )
  assert_true(
    @document.ValidationCode::ContractSectionTooShort.is_completeness_advisory(),
  )
  assert_true(
    @document.ValidationCode::ContractInsufficientSources.is_completeness_advisory(),
  )
  assert_true(
    @document.ValidationCode::ContractMissingDiagram.is_completeness_advisory(),
  )
  assert_true(
    @document.ValidationCode::ContractPlaceholderSections.is_completeness_advisory(),
  )
  assert_true(
    !@document.ValidationCode::CitationMismatch.is_completeness_advisory(),
  )
  assert_true(
    !@document.ValidationCode::ContractPlaceholderRatio.is_completeness_advisory(),
  )
  assert_true(
    !@document.ValidationCode::ContractMissingSystemDiagram.is_completeness_advisory(),
  )
  assert_true(
    !@document.ValidationCode::ContractDiagramWithoutEvidence.is_completeness_advisory(),
  )
  assert_true(
    !@document.ValidationCode::UnknownEvidenceId.is_completeness_advisory(),
  )
}
// ADR-027: compact contract floor derived from the granted output budget.

///|
test "ADR-027 compact min chars derives from granted budget and the 50% floor" {
  assert_eq(
    @document.page_compact_min_chars(
      @document.DocKind::Architecture,
      "zh",
      8_192,
    ),
    5_792,
  )
  assert_eq(
    @document.page_compact_min_chars(
      @document.DocKind::Architecture,
      "en",
      8_192,
    ),
    8_000,
  )
  assert_eq(
    @document.page_compact_min_chars(@document.DocKind::Module, "zh", 3_072),
    2_000,
  )
  assert_eq(
    @document.page_compact_min_chars(
      @document.DocKind::Architecture,
      "zh",
      4_096,
    ),
    4_000,
  )
  assert_eq(
    @document.page_compact_min_chars(
      @document.DocKind::Architecture,
      "zh",
      13_000,
    ),
    8_000,
  )
  assert_eq(
    @document.page_compact_min_chars(@document.DocKind::Module, "zh", 8_192),
    4_000,
  )
}
