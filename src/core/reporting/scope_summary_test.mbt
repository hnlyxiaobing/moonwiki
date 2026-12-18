// ADR-015 coverage/report scope-summary tests: additive listed visibility,
// scope_contracted/deep/thin/listed report fields, coverage.json/md scope
// explanation and report-hash participation.

///|
test "ADR-015: package visibility listed counts toward visible and serializes" {
  let complete = match
    @reporting.PackageVisibilitySummary::make_with_listed(5, 2, 0, 3) {
    Ok(value) => value
    Err(e) => abort("visible with listed rejected: " + e.message())
  }
  assert_eq(complete.listed(), 3)
  assert_eq(complete.visible(), 5)
  assert_eq(complete.percent_bps(), 10_000)
  assert_true(complete.is_complete(), msg="listed fills visibility to 100%")
  let partial = match
    @reporting.PackageVisibilitySummary::make_with_listed(5, 2, 1, 1) {
    Ok(value) => value
    Err(e) => abort("partial visibility rejected: " + e.message())
  }
  assert_eq(partial.listed(), 1)
  assert_eq(partial.visible(), 4)
  assert_eq(partial.percent_bps(), 8000)
  assert_true(!partial.is_complete(), msg="still incomplete")
  let report = report_on(
    base_input().with_package_visibility(partial),
    sample_snapshot(),
  )
  let json = report.to_json()
  assert_true(
    json.contains(
      // ADR-015 adds the additive `listed` member after `thin`.
      "\"package_visibility\":{\"recognized\":5,\"deep\":2,\"thin\":1,\"listed\":1,\"visible\":4,\"percent_bps\":8000,\"complete\":false}",
    ),
    msg=json,
  )
  match @reporting.PackageVisibilitySummary::make_with_listed(2, 1, 1, 1) {
    Err(_) => ()
    Ok(_) => abort("visible > recognized must be rejected with listed")
  }
  match @reporting.PackageVisibilitySummary::make_with_listed(2, 1, 0, -1) {
    Err(_) => ()
    Ok(_) => abort("negative listed must be rejected")
  }
}

///|
test "ADR-015: report scope fields serialize deterministically and join the hash" {
  let scoped = report_on(
    base_input().with_scope_summary(
      true,
      ["packages/p2", "packages/p1"],
      ["packages/tiny"],
      ["packages/p4", "packages/p3"],
    ),
    sample_snapshot(),
  )
  let json = scoped.to_json()
  assert_true(
    json.contains("\"scope_contracted\":true"),
    msg="scope_contracted serialized: " + json,
  )
  assert_true(
    json.contains("\"deep_packages\":[\"packages/p1\",\"packages/p2\"]"),
    msg="deep_packages sorted: " + json,
  )
  assert_true(
    json.contains("\"thin_packages\":[\"packages/tiny\"]"),
    msg="thin_packages serialized: " + json,
  )
  assert_true(
    json.contains("\"listed_packages\":[\"packages/p3\",\"packages/p4\"]"),
    msg="listed_packages sorted: " + json,
  )
  let bare = report_on(base_input(), sample_snapshot())
  assert_true(
    bare
    .to_json()
    .contains(
      "\"scope_contracted\":false,\"deep_packages\":[],\"thin_packages\":[],\"listed_packages\":[]",
    ),
    msg="default scope fields present and empty: " + bare.to_json(),
  )
  assert_true(
    scoped.report_hash() != bare.report_hash(),
    msg="scope summary participates in report_hash",
  )
  let repeat = report_on(
    base_input().with_scope_summary(
      true,
      ["packages/p2", "packages/p1"],
      ["packages/tiny"],
      ["packages/p4", "packages/p3"],
    ),
    sample_snapshot(),
  )
  assert_eq(scoped.report_hash(), repeat.report_hash())
  assert_eq(scoped.to_json(), repeat.to_json())
}

///|
test "ADR-015: coverage json/markdown scope summary only appears when contracted" {
  let summary = match
    @reporting.CoverageSummary::from_input(
      sample_snapshot(),
      @reporting.CoverageInput::empty(),
    ) {
    Ok(value) => value
    Err(e) => abort("coverage fixture: " + e.message())
  }
  let plain_md = @reporting.coverage_markdown_with_scope_summary(
    summary,
    None,
    false,
    2,
    0,
    ["packages/p4"],
  )
  assert_eq(plain_md, @reporting.coverage_markdown(summary, None))
  assert_true(!plain_md.contains("范围说明"), msg="no contraction noise")
  let contracted_md = @reporting.coverage_markdown_with_scope_summary(
    summary,
    None,
    true,
    2,
    1,
    ["packages/p4", "packages/p5"],
  )
  assert_true(
    contracted_md.has_prefix("# Coverage\n\n## 范围说明\n"),
    msg=contracted_md,
  )
  assert_true(
    contracted_md.contains("- scope_contracted: true"),
    msg=contracted_md,
  )
  assert_true(contracted_md.contains("- deep_packages: 2"), msg=contracted_md)
  assert_true(contracted_md.contains("- thin_packages: 1"), msg=contracted_md)
  assert_true(contracted_md.contains("- listed_packages: 2"), msg=contracted_md)
  assert_true(
    contracted_md.contains(
      "- `packages/p4`: mw generate . --package 'packages/p4'",
    ),
    msg=contracted_md,
  )
  assert_true(
    contracted_md.contains(
      "- `packages/p5`: mw generate . --package 'packages/p5'",
    ),
    msg=contracted_md,
  )
  // The original coverage body stays present after the scope section.
  assert_true(contracted_md.contains("- eligible: 4"), msg=contracted_md)
  assert_true(contracted_md.contains("## Uncovered files"), msg=contracted_md)
  let contracted_json = summary.to_json_with_scope(
    None,
    Some(false),
    true,
    ["packages/p1", "packages/p2"],
    ["packages/tiny"],
    ["packages/p4", "packages/p5"],
  )
  assert_true(
    contracted_json.contains(
      "\"scope_contracted\":true,\"deep_packages\":[\"packages/p1\",\"packages/p2\"],\"thin_packages\":[\"packages/tiny\"],\"listed_packages\":[\"packages/p4\",\"packages/p5\"]",
    ),
    msg=contracted_json,
  )
  assert_true(
    contracted_json.contains("\"legacy_layout_detected\":false"),
    msg=contracted_json,
  )
}
