// L0 tests for the ADR-027 compact page contract.

///|
fn cc_arch_page_json(per_section : Int32) -> String {
  let mut blocks = "{\"type\":\"heading\",\"level\":1,\"text\":\"架构\"},{\"type\":\"toc\"}"
  let sections = [
    "架构概览", "组件边界", "依赖方向", "关键流程",
  ]
  let mut si = 0
  while si < sections.length() {
    let section = sections[si]
    blocks = blocks +
      ",{\"type\":\"heading\",\"level\":2,\"text\":\"" +
      section +
      "\"}"
    if si == 0 {
      blocks = blocks +
        ",{\"type\":\"mermaid\",\"source\":\"flowchart TD\\n  A --> B\",\"evidence_ids\":[\"ev_1\"]}"
    }
    let mut pad = ""
    let mut i = 0
    while i < per_section {
      pad = pad + "文"
      i = i + 1
    }
    blocks = blocks + ",{\"type\":\"paragraph\",\"text\":\"" + pad + "\"}"
    si = si + 1
  }
  let mut cited = 0
  while cited < 5 {
    blocks = blocks +
      ",{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"来源 " +
      (cited + 1).to_string() +
      "。\",\"evidence_ids\":[\"ev_" +
      (cited + 1).to_string() +
      "\"]}"
    cited = cited + 1
  }
  "{\"schema_version\":1,\"page_id\":\"modules/arch\",\"confidence\":\"high\",\"blocks\":[" +
  blocks +
  "]}"
}

///|
fn cc_arch_report(
  per_section : Int32,
  compact : Int32?,
) -> @document.ValidationReport {
  let page = match
    @document.PageIr::parse_json(cc_arch_page_json(per_section)) {
    Ok(page) => page
    Err(e) =>
      abort("test fixture: compact architecture page rejected: " + e.message())
  }
  match compact {
    Some(value) =>
      @document.validate_page_contract(
        page,
        @document.DocKind::Architecture,
        evidence=pc_pool(),
        available_sources=5,
        compact_min_chars=value,
      )
    None =>
      @document.validate_page_contract(
        page,
        @document.DocKind::Architecture,
        evidence=pc_pool(),
        available_sources=5,
      )
  }
}

///|
fn cc_too_short_detail(report : @document.ValidationReport) -> String? {
  for issue in report.errors() {
    if issue.code() == @document.ValidationCode::ContractTooShort {
      return Some(issue.detail())
    }
  }
  None
}

///|
test "ADR-027 compact contract accepts a zh architecture page above the budget floor" {
  let full = cc_arch_report(1500, None)
  assert_true(
    cc_too_short_detail(full) is Some(_),
    msg="full contract still requires 8000 chars",
  )
  let compact = cc_arch_report(1500, Some(5_792))
  assert_true(compact.is_ok(), msg=compact.render())
}

///|
test "ADR-027 compact contract still rejects a page below the budget floor" {
  let report = cc_arch_report(1000, Some(5_792))
  match cc_too_short_detail(report) {
    Some(detail) =>
      assert_true(
        detail.contains("5792"),
        msg="detail names the compact floor: " + detail,
      )
    None => abort("compact page below the floor must fail contract_too_short")
  }
}

///|
test "ADR-027 compact floor is clamped so a tampered value cannot make the contract vacuous" {
  let report = cc_arch_report(850, Some(10))
  match cc_too_short_detail(report) {
    Some(detail) =>
      assert_true(
        detail.contains("4000"),
        msg="clamped floor is 50% of 8000: " + detail,
      )
    None => abort("tampered compact floor must stay clamped at the 50% floor")
  }
}
