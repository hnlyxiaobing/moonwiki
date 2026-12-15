// Blackbox L0 tests for L1-7 role classification.

///|
test "role: classifies product, test, fixture, generated, archive, tooling, config and doc paths" {
  assert_true(
    @graph.classify_path_role("src/core/plan/plan.mbt").label() == "product",
    msg="product source",
  )
  assert_true(
    @graph.classify_path_role("src/core/plan/plan_test.mbt").label() == "test",
    msg="suffix test file",
  )
  assert_true(
    @graph.classify_path_role("tests/a_test.mbt").label() == "test",
    msg="tests directory",
  )
  assert_true(
    @graph.classify_path_role("testdata/fixtures/a.mbt").label() == "fixture",
    msg="testdata fixture",
  )
  assert_true(
    @graph.classify_path_role("src/pkg.generated.mbti").label() == "generated",
    msg="generated interface",
  )
  assert_true(
    @graph.classify_path_role("docs/tasks/old/t1.md").label() == "archive",
    msg="archived tasks",
  )
  assert_true(
    @graph.classify_path_role("scripts/audit_deps.mbtx").label() == "tooling",
    msg="tooling script",
  )
  assert_true(
    @graph.classify_path_role(".github/workflows/ci.yml").label() == "tooling",
    msg="CI workflow is tooling",
  )
  assert_true(
    @graph.classify_path_role("moon.pkg").label() == "config",
    msg="package manifest config",
  )
  assert_true(
    @graph.classify_path_role("docs/architecture.md").label() == "doc",
    msg="docs directory",
  )
  assert_true(
    @graph.classify_path_role("README.md").label() == "doc",
    msg="root markdown doc",
  )
}

///|
test "role: tests may be evidence, fixtures and archives are not" {
  assert_true(
    @graph.is_role_evidence_allowed("tests/a_test.mbt"),
    msg="tests may be evidence",
  )
  assert_true(
    !@graph.is_role_evidence_allowed("fixtures/a.mbt"),
    msg="fixtures never evidence",
  )
  assert_true(
    !@graph.is_role_evidence_allowed("testdata/a.mbt"),
    msg="testdata never evidence",
  )
  assert_true(
    !@graph.is_role_evidence_allowed("docs/tasks/old/a.md"),
    msg="archived tasks not evidence",
  )
  assert_true(
    !@graph.is_skipped_evidence_path("tests/a_test.mbt"),
    msg="test evidence stays available to the context pack",
  )
  assert_true(
    @graph.is_skipped_evidence_path("fixtures/pkg/a.mbt"),
    msg="fixtures remain skipped",
  )
}

///|
test "role: only product packages are page topics" {
  assert_true(@graph.is_role_page_topic("src/core/plan"), msg="product package")
  assert_true(@graph.is_role_page_topic(""), msg="root package is product")
  assert_true(!@graph.is_role_page_topic("tests/pkg"), msg="test package")
  assert_true(!@graph.is_role_page_topic("fixtures/pkg"), msg="fixture package")
  assert_true(!@graph.is_role_page_topic("docs/pkg"), msg="doc package")
  assert_true(!@graph.is_role_page_topic("scripts/pkg"), msg="tooling package")
}
