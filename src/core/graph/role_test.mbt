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
test "P-23 table: evidence skip and role classification for excluded directories" {
  // ADR-014 P-23 regression table. Columns:
  // (path, is_skipped_evidence_path, role label, role is_evidence, role is_page_topic).
  //
  // Actual semantics fixed here (no behaviour change in this task):
  //   * testdata/ fixtures/ -> role fixture, skipped, not evidence;
  //   * tests/ test/        -> L1-7: tests may be evidence, so
  //                            is_skipped_evidence_path is false; the role is
  //                            still `test` (not product, not a page topic);
  //   * docs/tasks/         -> role archive, skipped, not evidence;
  //   * benchmarks/ .github/ .dsh/ .trae/ .qoder/ -> role tooling, skipped from
  //                            evidence by is_skipped_evidence_path;
  //   * examples/ samples/  -> skipped from evidence by the legacy directory
  //                            list in is_skipped_evidence_path; note that
  //                            classify_path_role itself returns `product`
  //                            for these two directories (asserted as-is).
  let rows : Array[(String, Bool, String, Bool, Bool)] = [
    ("testdata/sample.mbt", true, "fixture", false, false),
    ("fixtures/pkg/a.mbt", true, "fixture", false, false),
    ("tests/pkg/a_test.mbt", false, "test", true, false),
    ("test/pkg/a_test.mbt", false, "test", true, false),
    ("examples/demo/a.mbt", true, "product", true, true),
    ("samples/demo/a.mbt", true, "product", true, true),
    ("docs/tasks/old/t1.md", true, "archive", false, false),
    ("benchmarks/bench/a.mbt", true, "tooling", true, false),
    (".github/workflows/ci.yml", true, "tooling", true, false),
    (".dsh/skills/x/SKILL.md", true, "tooling", true, false),
    (".trae/skills/x/SKILL.md", true, "tooling", true, false),
    (".qoder/repowiki/zh/content/a.md", true, "tooling", true, false),
  ]
  for row in rows {
    let (path, skipped, role_label, evidence_ok, page_topic) = row
    assert_true(
      @graph.is_skipped_evidence_path(path) == skipped,
      msg="is_skipped_evidence_path mismatch for " + path,
    )
    let role = @graph.classify_path_role(path)
    assert_true(
      role.label() == role_label,
      msg="role label mismatch for " + path + ": got " + role.label(),
    )
    assert_true(
      role.is_evidence() == evidence_ok,
      msg="role evidence mismatch for " + path,
    )
    assert_true(
      role.is_page_topic() == page_topic,
      msg="role page-topic mismatch for " + path,
    )
  }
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
