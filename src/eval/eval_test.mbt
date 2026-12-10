// L0 test for the eval package (milestone 1: compile + idiom check).
//
// Blackbox: symbols of the package under test are referenced as @eval.*,
// mirroring src/api/session/session_test.mbt (@session.*). Unqualified
// self-package references would trigger warning [0025] under `moon check -d`.

///|
test "eval smoke: report carries its fields" {
  let r = @eval.EvalReport::make(true, 3)
  assert_true(r.passed, msg="passed flag is preserved")
  assert_true(r.page_count == 3, msg="page_count is preserved")
}
