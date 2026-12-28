///|
fn ut_report_outcome_token(
  report : @usecases.IncrementalUpdateReport,
  page_id : String,
) -> String? {
  match report.report {
    Some(rendered) => {
      for outcome in rendered.pages().page_outcomes() {
        if outcome.page_id() == page_id {
          return Some(outcome.status().token())
        }
      }
      None
    }
    None => None
  }
}

///|
fn ut_top_outcome_token(
  report : @usecases.IncrementalUpdateReport,
  page_id : String,
) -> String? {
  for outcome in report.page_outcomes {
    if outcome.page_id == page_id {
      return Some(outcome.status_token)
    }
  }
  None
}

///|
test "incremental update: model failure is a failed terminal state in report, outcomes and partial" {
  let prev_services = inc_services(inc_git("export const a = 1;\n"), [])
  let cancel = @spi.FakeCancellationToken::make()
  let prev = must(
    @usecases.generate(prev_services, with_dry_run(base_options()), cancel),
    "prev dry-run",
  )
  let provenance = provenance_from_plan(prev, "h-generated", "h-generated")
  let services = inc_services(inc_git("export const a = 2;\n"), [])
  let options = @usecases.IncrementalUpdateOptions::make(
    base_options(),
    provenance,
    Some(@usecases.plan_structural_hash(prev.plan)),
    true,
    false,
  )
  let report = must(
    @usecases.update_incremental(services, options, cancel),
    "failed model update",
  )
  assert_true(report.partial, msg="a failed page makes the run partial")
  assert_true(
    report.failed.contains("packages/a"),
    msg="failed list names packages/a: " + report.failed.join(","),
  )
  assert_true(
    report.preserved.contains("packages/b"),
    msg="unchanged packages/b is preserved: " + report.preserved.join(","),
  )
  let mut placeholder_seen = false
  for page in report.regenerated {
    if page.page_id == "packages/a" {
      assert_true(!page.success, msg="failed page is not successful")
      assert_true(
        page.markdown.has_prefix("<!-- generation failed:"),
        msg="failed page keeps the placeholder body: " + page.markdown,
      )
      placeholder_seen = true
    }
  }
  assert_true(placeholder_seen, msg="regenerated carries the failed page entry")
  assert_eq(report.regenerated_count(), 0)
  assert_eq(ut_report_outcome_token(report, "packages/a"), Some("failed"))
  assert_eq(ut_report_outcome_token(report, "packages/b"), Some("preserved"))
  assert_eq(ut_top_outcome_token(report, "packages/a"), Some("failed"))
  assert_eq(ut_top_outcome_token(report, "packages/b"), Some("generated"))
  match report.report {
    Some(rendered) => assert_true(rendered.partial(), msg="report partial true")
    None => abort("expected rendered report")
  }
}

///|
test "incremental update: budget exhaustion records failed terminal state and partial cost cap" {
  let prev_services = inc_services(
    inc_git_ab("export const a = 1;\n", "export const b = 2;\n"),
    [],
  )
  let cancel = @spi.FakeCancellationToken::make()
  let prev = must(
    @usecases.generate(prev_services, with_dry_run(base_options()), cancel),
    "prev dry-run",
  )
  let mut plan_tokens : Int64 = 0L
  for page in prev.plan.pages() {
    if page.included() {
      plan_tokens = plan_tokens + page.token_estimate()
    }
  }
  assert_true(
    plan_tokens > 0L,
    msg="fixture plan has a positive token estimate",
  )
  let provenance = provenance_from_plan(prev, "h-generated", "h-generated")
  let services = inc_services(
    inc_git_ab("export const a = 2;\n", "export const b = 3;\n"),
    [model_resp("# A\n\nbody"), model_resp("# B\n\nbody")],
  )
  let budget_options = with_budget(
    base_options(),
    @runner.BudgetCaps::make(plan_tokens, 0L),
  )
  let options = @usecases.IncrementalUpdateOptions::make(
    budget_options,
    provenance,
    Some(@usecases.plan_structural_hash(prev.plan)),
    true,
    false,
  )
  let report = must(
    @usecases.update_incremental(services, options, cancel),
    "budget-capped update",
  )
  assert_true(report.partial, msg="budget-capped run is partial")
  assert_true(
    has_warning(report, "budget exhausted"),
    msg="budget exhaustion warning present: " + report.warnings.join(" | "),
  )
  assert_true(
    report.failed.length() > 0,
    msg="budget-exhausted page is listed in failed",
  )
  for page_id in report.failed {
    assert_eq(ut_report_outcome_token(report, page_id), Some("failed"))
    assert_eq(ut_top_outcome_token(report, page_id), Some("failed"))
    let mut has_placeholder = false
    for page in report.regenerated {
      if page.page_id == page_id && !page.success {
        has_placeholder = true
      }
    }
    assert_true(
      has_placeholder,
      msg="budget-failed page has a failed entry in regenerated: " + page_id,
    )
  }
  match report.report {
    Some(rendered) => {
      assert_true(rendered.partial(), msg="report partial true")
      assert_true(rendered.cost_capped(), msg="report cost_capped true")
    }
    None => abort("expected rendered report")
  }
}
