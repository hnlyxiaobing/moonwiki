// Blackbox L0 tests for impact propagation and page invalidation
// (contract: core:change@v1).

// ---------------------------------------------------------------------------
// Graph fixtures
// ---------------------------------------------------------------------------

///|
/// Two packages where `packages/a` depends on `packages/b`.
fn test_graph_a_depends_b() -> @graph.PackageGraph {
  test_graph(
    [
      "packages/a/package.json", "packages/b/package.json", "packages/a/src/a.ts",
      "packages/b/src/b.ts",
    ],
    [
      test_manifest(
        "packages/a/package.json", "{\n  \"name\": \"a\",\n  \"dependencies\": {\n    \"b\": \"workspace:*\"\n  }\n}\n",
      ),
      test_manifest("packages/b/package.json", "{\n  \"name\": \"b\"\n}\n"),
    ],
  )
}

///|
/// A dependency chain `packages/a -> packages/b -> packages/c`.
fn test_graph_chain() -> @graph.PackageGraph {
  test_graph(
    [
      "packages/a/package.json", "packages/b/package.json", "packages/c/package.json",
      "packages/a/src/a.ts", "packages/b/src/b.ts", "packages/c/src/c.ts",
    ],
    [
      test_manifest(
        "packages/a/package.json", "{\n  \"name\": \"a\",\n  \"dependencies\": {\n    \"b\": \"workspace:*\"\n  }\n}\n",
      ),
      test_manifest(
        "packages/b/package.json", "{\n  \"name\": \"b\",\n  \"dependencies\": {\n    \"c\": \"workspace:*\"\n  }\n}\n",
      ),
      test_manifest("packages/c/package.json", "{\n  \"name\": \"c\"\n}\n"),
    ],
  )
}

///|
/// Two packages that depend on each other (a dependency cycle).
fn test_graph_cycle() -> @graph.PackageGraph {
  test_graph(
    [
      "packages/a/package.json", "packages/b/package.json", "packages/a/src/a.ts",
      "packages/b/src/b.ts",
    ],
    [
      test_manifest(
        "packages/a/package.json", "{\n  \"name\": \"a\",\n  \"dependencies\": {\n    \"b\": \"workspace:*\"\n  }\n}\n",
      ),
      test_manifest(
        "packages/b/package.json", "{\n  \"name\": \"b\",\n  \"dependencies\": {\n    \"a\": \"workspace:*\"\n  }\n}\n",
      ),
    ],
  )
}

///|
/// A repository-root package plus a nested package.
fn test_graph_nested() -> @graph.PackageGraph {
  test_graph(
    ["package.json", "packages/a/package.json", "packages/a/src/x.ts"],
    [
      test_manifest("package.json", "{\n  \"name\": \"root\"\n}\n"),
      test_manifest("packages/a/package.json", "{\n  \"name\": \"a\"\n}\n"),
    ],
  )
}

///|
/// A graph whose only dependency cannot be resolved to a package.
fn test_graph_unresolved() -> @graph.PackageGraph {
  test_graph(["packages/a/package.json", "packages/a/src/a.ts"], [
    test_manifest(
      "packages/a/package.json", "{\n  \"name\": \"a\",\n  \"dependencies\": {\n    \"b\": \"file:../missing\"\n  }\n}\n",
    ),
  ])
}

// ---------------------------------------------------------------------------
// Propagation tests
// ---------------------------------------------------------------------------

///|
test "a changed dependency file invalidates the page for that file" {
  let graph = test_graph_a_depends_b()
  let previous = test_snapshot("old", [
    test_entry("packages/a/src/a.ts", "h-1"),
    test_entry("packages/b/src/b.ts", "h-1"),
  ])
  let current = test_snapshot("new", [
    test_entry("packages/a/src/a.ts", "h-2"),
    test_entry("packages/b/src/b.ts", "h-1"),
  ])
  let page = test_page("page-a", ["packages/a/src/a.ts"], [])
  match @change.compute_changes(previous, current, graph, [page]) {
    Ok(report) => {
      assert_true(!report.no_change(), msg="file changed")
      assert_true(report.invalidations().length() == 1, msg="one page")
      let invalidation = report.invalidations()[0]
      assert_true(invalidation.page_id() == "page-a", msg="page id")
      assert_true(
        test_reason_codes(invalidation) == ["file_changed"],
        msg="file reason",
      )
      assert_true(
        test_package_strings(report.affected_packages()) == ["packages/a"],
        msg="affected a only",
      )
    }
    Err(error) => assert_true(false, msg=error.message())
  }
}

///|
test "a changed file invalidates pages depending on its package" {
  let graph = test_graph_a_depends_b()
  let previous = test_snapshot("old", [
    test_entry("packages/a/src/a.ts", "h-1"),
    test_entry("packages/b/src/b.ts", "h-1"),
  ])
  let current = test_snapshot("new", [
    test_entry("packages/a/src/a.ts", "h-1"),
    test_entry("packages/b/src/b.ts", "h-2"),
  ])
  let page = test_page("page-b", [], ["packages/b"])
  match @change.compute_changes(previous, current, graph, [page]) {
    Ok(report) => {
      assert_true(report.invalidations().length() == 1, msg="one page")
      assert_true(
        test_reason_codes(report.invalidations()[0]) == ["package_changed"],
        msg="package reason",
      )
      assert_true(
        test_package_strings(report.affected_packages()) ==
        ["packages/a", "packages/b"],
        msg="reverse dependency closure",
      )
    }
    Err(error) => assert_true(false, msg=error.message())
  }
}

///|
test "reverse dependency edges propagate changes to indirect pages" {
  let graph = test_graph_chain()
  let previous = test_snapshot("old", [
    test_entry("packages/a/src/a.ts", "h-1"),
    test_entry("packages/b/src/b.ts", "h-1"),
    test_entry("packages/c/src/c.ts", "h-1"),
  ])
  let current = test_snapshot("new", [
    test_entry("packages/a/src/a.ts", "h-1"),
    test_entry("packages/b/src/b.ts", "h-1"),
    test_entry("packages/c/src/c.ts", "h-2"),
  ])
  let page = test_page("page-a", [], ["packages/a"])
  match @change.compute_changes(previous, current, graph, [page]) {
    Ok(report) => {
      assert_true(report.invalidations().length() == 1, msg="indirect page")
      assert_true(
        test_reason_codes(report.invalidations()[0]) == ["package_changed"],
        msg="package reason",
      )
      assert_true(
        test_package_strings(report.affected_packages()) ==
        ["packages/a", "packages/b", "packages/c"],
        msg="full reverse closure",
      )
    }
    Err(error) => assert_true(false, msg=error.message())
  }
}

///|
test "a dependency cycle terminates and invalidates a page once" {
  let graph = test_graph_cycle()
  let previous = test_snapshot("old", [
    test_entry("packages/a/src/a.ts", "h-1"),
    test_entry("packages/b/src/b.ts", "h-1"),
  ])
  let current = test_snapshot("new", [
    test_entry("packages/a/src/a.ts", "h-2"),
    test_entry("packages/b/src/b.ts", "h-1"),
  ])
  let page = test_page("page-b", [], ["packages/b"])
  match @change.compute_changes(previous, current, graph, [page]) {
    Ok(report) => {
      assert_true(report.invalidations().length() == 1, msg="one invalidation")
      assert_true(
        test_reason_codes(report.invalidations()[0]) == ["package_changed"],
        msg="reason once",
      )
      assert_true(
        test_package_strings(report.affected_packages()) ==
        ["packages/a", "packages/b"],
        msg="cycle closure",
      )
    }
    Err(error) => assert_true(false, msg=error.message())
  }
}

///|
test "a file in several packages invalidates every dependent page" {
  let graph = test_graph_nested()
  let previous = test_snapshot("old", [test_entry("packages/a/src/x.ts", "h-1")])
  let current = test_snapshot("new", [test_entry("packages/a/src/x.ts", "h-2")])
  let root_page = test_page("page-root", [], [""])
  let nested_page = test_page("page-a", [], ["packages/a"])
  match
    @change.compute_changes(previous, current, graph, [root_page, nested_page]) {
    Ok(report) => {
      assert_true(report.invalidations().length() == 2, msg="both pages")
      assert_true(
        test_package_strings(report.affected_packages()) == ["", "packages/a"],
        msg="root and nested package",
      )
    }
    Err(error) => assert_true(false, msg=error.message())
  }
}

///|
test "a removed file invalidates pages depending on its package" {
  let graph = test_graph_a_depends_b()
  let previous = test_snapshot("old", [
    test_entry("packages/a/src/a.ts", "h-1"),
    test_entry("packages/b/src/b.ts", "h-1"),
  ])
  let current = test_snapshot("new", [test_entry("packages/a/src/a.ts", "h-1")])
  let page = test_page("page-b", [], ["packages/b"])
  match @change.compute_changes(previous, current, graph, [page]) {
    Ok(report) => {
      assert_true(
        test_paths(report.change_set().removed()) == ["packages/b/src/b.ts"],
        msg="removed",
      )
      assert_true(report.invalidations().length() == 1, msg="page invalidated")
      assert_true(
        test_reason_codes(report.invalidations()[0]) == ["package_changed"],
        msg="package reason",
      )
    }
    Err(error) => assert_true(false, msg=error.message())
  }
}

///|
test "one page merges and de-duplicates all invalidation reasons" {
  let graph = test_graph_a_depends_b()
  let previous = test_snapshot("old", [
    test_entry("packages/a/src/a.ts", "h-1"),
    test_entry("packages/b/src/b.ts", "h-1"),
  ])
  let current = test_snapshot("new", [
    test_entry("packages/a/src/a.ts", "h-2"),
    test_entry("packages/b/src/b.ts", "h-1"),
  ])
  let page = test_page_state(
    "page-a",
    ["packages/a/src/a.ts", "packages/a/src/a.ts"],
    ["packages/a"],
    Some("generated"),
    Some("edited"),
    Some("plan-1"),
    Some("plan-2"),
    Some("fp-1"),
    Some("fp-2"),
  )
  match @change.compute_changes(previous, current, graph, [page]) {
    Ok(report) => {
      assert_true(report.invalidations().length() == 1, msg="one entry")
      assert_true(
        test_reason_codes(report.invalidations()[0]) ==
        [
          "file_changed", "package_changed", "manual_edit", "plan_changed", "fingerprint_changed",
        ],
        msg="merged canonical reasons",
      )
    }
    Err(error) => assert_true(false, msg=error.message())
  }
}

///|
test "a manual edit alone invalidates a page" {
  let graph = test_graph_a_depends_b()
  let snapshot = test_snapshot("same", [
    test_entry("packages/a/src/a.ts", "h-1"),
  ])
  let page = test_page_state(
    "page-a",
    [],
    [],
    Some("generated"),
    Some("edited"),
    None,
    None,
    None,
    None,
  )
  match @change.compute_changes(snapshot, snapshot, graph, [page]) {
    Ok(report) => {
      assert_true(!report.no_change(), msg="changed")
      assert_true(
        test_reason_codes(report.invalidations()[0]) == ["manual_edit"],
        msg="manual edit reason",
      )
    }
    Err(error) => assert_true(false, msg=error.message())
  }
}

///|
test "a plan change alone invalidates a page" {
  let graph = test_graph_a_depends_b()
  let snapshot = test_snapshot("same", [
    test_entry("packages/a/src/a.ts", "h-1"),
  ])
  let page = test_page_state(
    "page-a",
    [],
    [],
    None,
    None,
    Some("plan-1"),
    Some("plan-2"),
    None,
    None,
  )
  match @change.compute_changes(snapshot, snapshot, graph, [page]) {
    Ok(report) =>
      assert_true(
        test_reason_codes(report.invalidations()[0]) == ["plan_changed"],
        msg="plan reason",
      )
    Err(error) => assert_true(false, msg=error.message())
  }
}

///|
test "a fingerprint change alone invalidates a page" {
  let graph = test_graph_a_depends_b()
  let snapshot = test_snapshot("same", [
    test_entry("packages/a/src/a.ts", "h-1"),
  ])
  let page = test_page_state(
    "page-a",
    [],
    [],
    None,
    None,
    None,
    None,
    Some("fp-1"),
    Some("fp-2"),
  )
  match @change.compute_changes(snapshot, snapshot, graph, [page]) {
    Ok(report) =>
      assert_true(
        test_reason_codes(report.invalidations()[0]) == ["fingerprint_changed"],
        msg="fingerprint reason",
      )
    Err(error) => assert_true(false, msg=error.message())
  }
}

///|
test "no change yields an empty invalidation set and no_change" {
  let graph = test_graph_a_depends_b()
  let snapshot = test_snapshot("same", [
    test_entry("packages/a/src/a.ts", "h-1"),
    test_entry("packages/b/src/b.ts", "h-1"),
  ])
  let page = test_page("page-a", ["packages/a/src/a.ts"], ["packages/a"])
  match @change.compute_changes(snapshot, snapshot, graph, [page]) {
    Ok(report) => {
      assert_true(report.no_change(), msg="no change")
      assert_true(report.invalidations().length() == 0, msg="no invalidations")
      assert_true(!report.has_invalidations(), msg="no invalidations flag")
      assert_true(report.change_set().is_empty(), msg="empty change set")
      assert_true(report.affected_packages().length() == 0, msg="no packages")
    }
    Err(error) => assert_true(false, msg=error.message())
  }
}

///|
test "PageInvalidation exposes its reasons" {
  let graph = test_graph_a_depends_b()
  let previous = test_snapshot("old", [test_entry("packages/a/src/a.ts", "h-1")])
  let current = test_snapshot("new", [test_entry("packages/a/src/a.ts", "h-2")])
  let page = test_page("page-a", ["packages/a/src/a.ts"], [])
  match @change.compute_changes(previous, current, graph, [page]) {
    Ok(report) => {
      assert_true(report.has_invalidations(), msg="has invalidations")
      let invalidation = report.invalidations()[0]
      assert_true(
        invalidation.has_reason(@change.InvalidationReason::FileChanged),
        msg="file reason present",
      )
      assert_true(
        !invalidation.has_reason(@change.InvalidationReason::ManualEdit),
        msg="manual reason absent",
      )
    }
    Err(error) => assert_true(false, msg=error.message())
  }
}

///|
test "a change no page depends on is not a no-change run" {
  let graph = test_graph_a_depends_b()
  let previous = test_snapshot("old", [test_entry("packages/a/src/a.ts", "h-1")])
  let current = test_snapshot("new", [test_entry("packages/a/src/a.ts", "h-2")])
  let page = test_page("page-x", ["docs/readme.md"], [])
  match @change.compute_changes(previous, current, graph, [page]) {
    Ok(report) => {
      assert_true(!report.no_change(), msg="file changed")
      assert_true(
        report.invalidations().length() == 0,
        msg="nothing invalidated",
      )
    }
    Err(error) => assert_true(false, msg=error.message())
  }
}

///|
test "invalidations are sorted by page id" {
  let graph = test_graph_a_depends_b()
  let previous = test_snapshot("old", [test_entry("packages/a/src/a.ts", "h-1")])
  let current = test_snapshot("new", [test_entry("packages/a/src/a.ts", "h-2")])
  let page_z = test_page("z-page", ["packages/a/src/a.ts"], [])
  let page_a = test_page("a-page", ["packages/a/src/a.ts"], [])
  match @change.compute_changes(previous, current, graph, [page_z, page_a]) {
    Ok(report) => {
      assert_true(report.invalidations().length() == 2, msg="two pages")
      assert_true(
        report.invalidations()[0].page_id() == "a-page",
        msg="a first",
      )
      assert_true(
        report.invalidations()[1].page_id() == "z-page",
        msg="z second",
      )
    }
    Err(error) => assert_true(false, msg=error.message())
  }
}

///|
test "duplicate page ids are rejected" {
  let graph = test_graph_a_depends_b()
  let snapshot = test_snapshot("same", [])
  let first = test_page("same-page", [], [])
  let second = test_page("same-page", [], [])
  match @change.compute_changes(snapshot, snapshot, graph, [first, second]) {
    Ok(_) => assert_true(false, msg="duplicate ids must be rejected")
    Err(error) =>
      assert_true(error.message().contains("duplicate"), msg=error.message())
  }
}

///|
test "unresolved graph dependencies are recorded, not dropped" {
  let graph = test_graph_unresolved()
  let snapshot = test_snapshot("same", [
    test_entry("packages/a/src/a.ts", "h-1"),
  ])
  match @change.compute_changes(snapshot, snapshot, graph, []) {
    Ok(report) => {
      assert_true(report.warnings().length() > 0, msg="warning forwarded")
      let mut found = false
      for warning in report.warnings() {
        if warning.code() == "unresolved_dependency" {
          found = true
        }
      }
      assert_true(found, msg="unresolved dependency visible")
      assert_true(report.no_change(), msg="warnings alone are not a change")
    }
    Err(error) => assert_true(false, msg=error.message())
  }
}

///|
test "repeated analysis of equal input yields an equal report" {
  let graph = test_graph_a_depends_b()
  let previous = test_snapshot("old", [test_entry("packages/a/src/a.ts", "h-1")])
  let current = test_snapshot("new", [test_entry("packages/a/src/a.ts", "h-2")])
  let page = test_page("page-a", ["packages/a/src/a.ts"], ["packages/a"])
  match
    (
      @change.compute_changes(previous, current, graph, [page]),
      @change.compute_changes(previous, current, graph, [page]),
    ) {
    (Ok(first), Ok(second)) =>
      assert_true(first == second, msg="deterministic report")
    _ => assert_true(false, msg="reports should build")
  }
}
