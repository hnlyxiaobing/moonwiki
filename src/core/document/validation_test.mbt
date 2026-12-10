// Blackbox L0 tests for the graded validation report.

///|
test "empty validation report has no errors, warnings or exemption" {
  let report = @document.ValidationReport::empty()
  assert_true(report.is_ok(), msg="empty report must be ok")
  assert_true(report.errors().length() == 0, msg="no errors")
  assert_true(report.warnings().length() == 0, msg="no warnings")
  assert_true(report.source_exemption() is None, msg="no exemption")
  assert_true(report.render() == "", msg=report.render())
}

///|
test "validation codes carry fixed severities and stable spellings" {
  assert_true(
    @document.ValidationCode::FactWithoutEvidence.severity() ==
    @document.ValidationSeverity::Blocking,
    msg="reference errors are blocking",
  )
  assert_true(
    @document.ValidationCode::SourcesWaived.severity() ==
    @document.ValidationSeverity::Warning,
    msg="source waiver is a warning",
  )
  assert_true(
    @document.ValidationCode::UnsafeLink.severity() ==
    @document.ValidationSeverity::Blocking,
    msg="unsafe links are blocking",
  )
  assert_true(
    @document.ValidationCode::FrontmatterSystemOverride.to_string() ==
    "frontmatter_system_override",
    msg="stable code spelling",
  )
  assert_true(
    @document.ValidationSeverity::Blocking.to_string() == "blocking",
    msg="stable severity spelling",
  )
}

///|
/// A blocking issue and a warning issue, used to exercise merge determinism.
fn fixture_graded_report() -> @document.ValidationReport {
  let errors = [
    @document.ValidationIssue::make(
      @document.ValidationCode::FactWithoutEvidence,
      "blocks[0]",
      "fact claim has no evidence id",
    ),
  ]
  let warnings = [
    @document.ValidationIssue::make(
      @document.ValidationCode::SourcesWaived,
      "page",
      "only 2 distinct sources found",
    ),
  ]
  @document.ValidationReport::make(
    errors,
    warnings,
    source_exemption=@document.SourceExemption::make(2, 5, 2),
  )
}

///|
test "validation issue renders severity, code, location and detail" {
  let report = fixture_graded_report()
  assert_true(!report.is_ok(), msg="blocking error present")
  assert_true(report.errors().length() == 1, msg="one error")
  assert_true(report.warnings().length() == 1, msg="one warning")
  let issue = report.errors()[0]
  assert_true(
    issue.severity() == @document.ValidationSeverity::Blocking,
    msg="severity",
  )
  assert_true(
    issue.code() == @document.ValidationCode::FactWithoutEvidence,
    msg="code",
  )
  assert_true(issue.location() == "blocks[0]", msg="location")
  assert_true(
    issue.render() ==
    "blocking[fact_without_evidence] blocks[0]: fact claim has no evidence id",
    msg=issue.render(),
  )
}

///|
test "validation report render is stable and lists errors before warnings" {
  let report = fixture_graded_report()
  let expected = "blocking[fact_without_evidence] blocks[0]: fact claim has no evidence id\n" +
    "warning[sources_waived] page: only 2 distinct sources found\n" +
    "exemption[sources] cited=2 required=5 available=2\n"
  assert_true(report.render() == expected, msg=report.render())
  assert_true(report.render() == report.render(), msg="render is deterministic")
}

///|
test "validation report merge concatenates in argument order" {
  let first = fixture_graded_report()
  let second = fixture_graded_report()
  let merged = first.merge(second)
  assert_true(merged.errors().length() == 2, msg="errors concatenated")
  assert_true(merged.warnings().length() == 2, msg="warnings concatenated")
  assert_true(
    merged.errors()[0] == merged.errors()[1],
    msg="same input issues are equal",
  )
  assert_true(
    merged.source_exemption() is Some(_),
    msg="first exemption is preserved",
  )
  assert_true(
    merged != @document.ValidationReport::empty(),
    msg="merged report is not empty",
  )
}

///|
test "same issue constructed twice is Eq and the report is reproducible" {
  let first = fixture_graded_report()
  let second = fixture_graded_report()
  assert_true(first == second, msg="same input yields an Eq report")
}
