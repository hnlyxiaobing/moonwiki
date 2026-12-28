///|
test "update outcome policy keeps budget partial separate from all-failed provider errors" {
  let budget_ok = @cli.classify_generate_outcome(
    true,
    ["budget exhausted: packages/a (tokens)"],
    2,
    2,
    false,
  )
  assert_true(
    @cli.exit_code_of(budget_ok) == 5,
    msg="budget partial maps to exit 5",
  )
  assert_true(
    !@cli.update_needs_all_failed_provider(budget_ok, false, 2, 0, 0, 0),
    msg="budget partial must not be overridden to exit 7",
  )
  let partial_ok = @cli.classify_generate_outcome(true, [], 2, 2, false)
  assert_true(
    @cli.exit_code_of(partial_ok) == 0,
    msg="non-budget partial stays Ok and relies on explicit outcomes",
  )
  assert_true(
    @cli.update_needs_all_failed_provider(partial_ok, false, 2, 0, 0, 0),
    msg="all pages failed with nothing preserved becomes provider error (exit 7)",
  )
  assert_true(
    !@cli.update_needs_all_failed_provider(partial_ok, true, 2, 0, 0, 0),
    msg="dry-run never becomes exit 7",
  )
  assert_true(
    !@cli.update_needs_all_failed_provider(partial_ok, false, 1, 0, 1, 0),
    msg="a preserved unchanged page means the run is not a total failure",
  )
  assert_true(
    !@cli.update_needs_all_failed_provider(partial_ok, false, 1, 0, 0, 1),
    msg="a manual-preserved page means the run is not a total failure",
  )
  assert_true(
    !@cli.update_needs_all_failed_provider(partial_ok, false, 1, 1, 0, 0),
    msg="a successful regenerated page means the run is not a total failure",
  )
}
