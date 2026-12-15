// Blackbox L0 tests for package recognition, skipping, workspaces and
// degradation (contract: core:graph@v1).

///|
test "an npm manifest at the repository root is recognised" {
  let graph = test_graph(["package.json"], [
    test_manifest("package.json", "{\n  \"name\": \"root\"\n}\n"),
  ])
  assert_true(graph.node_count() == 1, msg="one node")
  match test_node(graph, "") {
    Some(node) => {
      assert_true(node.kind() == @graph.PackageKind::Manifest, msg="manifest")
      assert_true(
        node.manifest() == Some(@graph.ManifestKind::Npm),
        msg="npm dialect",
      )
      assert_true(node.confidence() == @graph.Confidence::Medium, msg="medium")
    }
    None => assert_true(false, msg="root node missing")
  }
}

///|
test "a cargo manifest in a subdirectory is recognised at its depth" {
  let graph = test_graph(["crates/a/Cargo.toml"], [
    test_manifest("crates/a/Cargo.toml", "[package]\nname = \"a\"\n"),
  ])
  assert_true(test_roots(graph) == ["crates/a"], msg="root path")
}

///|
test "an unknown manifest file never creates a package" {
  let graph = test_graph(["setup.cfg", "src/lib.rs"], [])
  assert_true(test_roots(graph) == ["src"], msg="degraded to src")
  match test_node(graph, "src") {
    Some(node) =>
      assert_true(
        node.kind() == @graph.PackageKind::Directory,
        msg="directory node",
      )
    None => assert_true(false, msg="src node missing")
  }
}

///|
test "a manifest at recognition depth 4 is accepted" {
  let graph = test_graph(["a/b/c/d/package.json"], [
    test_manifest("a/b/c/d/package.json", "{}"),
  ])
  assert_true(test_roots(graph) == ["a/b/c/d"], msg="depth 4")
}

///|
test "a manifest deeper than recognition depth 4 is ignored" {
  let graph = test_graph(["package.json", "a/b/c/d/e/package.json"], [
    test_manifest("package.json", "{}"),
    test_manifest("a/b/c/d/e/package.json", "{}"),
  ])
  assert_true(test_roots(graph) == [""], msg="deep manifest ignored")
}

///|
test "manifests inside node_modules are skipped" {
  let graph = test_graph(["package.json", "node_modules/dep/package.json"], [
    test_manifest("package.json", "{}"),
    test_manifest("node_modules/dep/package.json", "{}"),
  ])
  assert_true(test_roots(graph) == [""], msg="only the root package")
}

///|
test "manifests inside vendor are skipped" {
  let graph = test_graph(["pkg/vendor/dep/Cargo.toml"], [])
  assert_true(test_roots(graph) == ["pkg"], msg="vendor not a package")
  match test_node(graph, "pkg") {
    Some(node) =>
      assert_true(
        node.confidence() == @graph.Confidence::Low,
        msg="degraded low",
      )
    None => assert_true(false, msg="pkg node missing")
  }
}

///|
test "manifests inside dist are skipped" {
  let graph = test_graph(["package.json", "dist/package.json"], [
    test_manifest("package.json", "{}"),
    test_manifest("dist/package.json", "{}"),
  ])
  assert_true(test_roots(graph) == [""], msg="dist skipped")
}

///|
test "manifests inside build output directories are skipped" {
  let graph = test_graph(["build/package.json", "README.md"], [])
  assert_true(test_roots(graph) == [""], msg="build skipped, root file scope")
  match test_node(graph, "") {
    Some(node) =>
      assert_true(node.kind() == @graph.PackageKind::Directory, msg="degraded")
    None => assert_true(false, msg="root node missing")
  }
}

///|
test "a pnpm workspace marker groups children without duplicate counting" {
  let graph = test_graph(
    [
      "pnpm-workspace.yaml", "packages/a/package.json", "packages/b/package.json",
    ],
    [
      test_manifest("packages/a/package.json", "{\n  \"name\": \"a\"\n}\n"),
      test_manifest("packages/b/package.json", "{\n  \"name\": \"b\"\n}\n"),
    ],
  )
  assert_true(graph.node_count() == 2, msg="workspace root not counted")
  assert_true(
    test_roots(graph) == ["packages/a", "packages/b"],
    msg="children only",
  )
  for root in ["packages/a", "packages/b"] {
    match test_node(graph, root) {
      Some(node) =>
        match node.workspace() {
          Some(workspace) =>
            assert_true(workspace.to_string() == "", msg="workspace root")
          None => assert_true(false, msg="workspace missing for " + root)
        }
      None => assert_true(false, msg="node missing for " + root)
    }
  }
}

///|
test "a cargo workspace table groups member crates" {
  let graph = test_graph(["Cargo.toml", "crates/core/Cargo.toml"], [
    test_manifest("Cargo.toml", "[workspace]\nmembers = [\"crates/core\"]\n"),
    test_manifest("crates/core/Cargo.toml", "[package]\nname = \"core\"\n"),
  ])
  assert_true(test_roots(graph) == ["", "crates/core"], msg="cargo nodes")
  match test_node(graph, "crates/core") {
    Some(node) =>
      match node.workspace() {
        Some(workspace) =>
          assert_true(workspace.to_string() == "", msg="cargo workspace root")
        None => assert_true(false, msg="cargo workspace missing")
      }
    None => assert_true(false, msg="crate node missing")
  }
}

///|
test "no manifest degrades to top-level directories with low confidence" {
  let graph = test_graph(["src/main.rs", "docs/guide.md"], [])
  assert_true(test_roots(graph) == ["docs", "src"], msg="top-level scopes")
  assert_true(has_warning_code(graph, "degraded_scope"), msg="warning")
  match test_node(graph, "src") {
    Some(node) => {
      assert_true(
        node.confidence() == @graph.Confidence::Low,
        msg="low confidence",
      )
      assert_true(node.manifest() == None, msg="no manifest")
      match node.entry() {
        Some(entry) => {
          assert_true(entry.kind() == @graph.EntryKind::Main, msg="main")
          assert_true(entry.path() == "src/main.rs", msg="entry path")
        }
        None => assert_true(false, msg="entry missing")
      }
    }
    None => assert_true(false, msg="src node missing")
  }
}

///|
test "an empty snapshot yields an empty graph with a warning" {
  let graph = test_graph([], [])
  assert_true(graph.node_count() == 0, msg="no nodes")
  assert_true(graph.edge_count() == 0, msg="no edges")
  assert_true(has_warning_code(graph, "empty_snapshot"), msg="warning")
}

///|
test "several manifests in one directory count as one package" {
  let graph = test_graph(["package.json", "Cargo.toml"], [
    test_manifest("package.json", "{}"),
    test_manifest("Cargo.toml", "[package]\nname = \"a\"\n"),
  ])
  assert_true(graph.node_count() == 1, msg="single node")
  match test_node(graph, "") {
    Some(node) =>
      assert_true(
        node.manifest() == Some(@graph.ManifestKind::Cargo),
        msg="cargo wins precedence",
      )
    None => assert_true(false, msg="node missing")
  }
}

///|
test "moon.pkg directories are package roots sharing one module identity" {
  let graph = test_graph(
    [
      "moon.mod", "src/core/graph/moon.pkg", "src/core/graph/analyze.mbt", "src/app/usecases/moon.pkg",
      "src/app/usecases/generate.mbt",
    ],
    [
      test_manifest("moon.mod", "name = \"demo/engine\"\n"),
      test_manifest("src/core/graph/moon.pkg", ""),
      test_manifest("src/app/usecases/moon.pkg", ""),
    ],
  )
  assert_true(
    test_roots(graph) == ["", "src/app/usecases", "src/core/graph"],
    msg="module root plus moon.pkg package roots",
  )
  for root in ["", "src/app/usecases", "src/core/graph"] {
    match test_node(graph, root) {
      Some(node) =>
        assert_true(
          node.module_id() == Some("demo/engine"),
          msg="shared moon module identity for " + root,
        )
      None => assert_true(false, msg="node missing for " + root)
    }
  }
  match test_node(graph, "src/core/graph") {
    Some(node) =>
      assert_true(
        node.manifest() == Some(@graph.ManifestKind::MoonPkg),
        msg="nested node uses moon.pkg dialect",
      )
    None => assert_true(false, msg="nested node missing")
  }
}

///|
test "moon.pkg wins same-directory precedence and keeps the module identity" {
  let graph = test_graph(["moon.mod", "moon.pkg"], [
    test_manifest("moon.mod", "name = \"demo/rootpkg\"\n"),
    test_manifest("moon.pkg", ""),
  ])
  assert_true(test_roots(graph) == [""], msg="one root package")
  match test_node(graph, "") {
    Some(node) => {
      assert_true(
        node.manifest() == Some(@graph.ManifestKind::MoonPkg),
        msg="moon.pkg outranks moon.mod in one directory",
      )
      assert_true(
        node.module_id() == Some("demo/rootpkg"),
        msg="module identity read from the sibling moon.mod",
      )
    }
    None => assert_true(false, msg="root node missing")
  }
}

///|
test "moon.pkg and nested moon.mod under fixtures are skipped" {
  let paths = [
    "moon.mod", "src/lib/moon.pkg", "testdata/demo/moon.mod", "testdata/demo/a/moon.pkg",
    ".dsh/demo/moon.pkg",
  ]
  let graph = test_graph(paths, [
    test_manifest("moon.mod", "name = \"demo/product\"\n"),
    test_manifest("src/lib/moon.pkg", ""),
    test_manifest("testdata/demo/moon.mod", "name = \"demo/fixture\"\n"),
    test_manifest("testdata/demo/a/moon.pkg", ""),
    test_manifest(".dsh/demo/moon.pkg", ""),
  ])
  assert_true(test_roots(graph) == ["", "src/lib"], msg="only product packages")
  match test_node(graph, "src/lib") {
    Some(node) =>
      assert_true(
        node.module_id() == Some("demo/product"),
        msg="fixture module never leaks into the product module",
      )
    None => assert_true(false, msg="src/lib missing")
  }
  let skipped = @graph.skipped_package_manifests(test_snapshot(paths))
  assert_true(skipped.length() == 3, msg="three skipped fixture roots")
  assert_true(
    skipped[0].0 == ".dsh/demo" &&
    skipped[1].0 == "testdata/demo" &&
    skipped[2].0 == "testdata/demo/a",
    msg="fixture and tool roots listed in sorted order",
  )
}

///|
test "manifests in testdata, fixture, archive and tool directories are skipped" {
  let paths = [
    "package.json", "scripts/testdata/audit_deps/package.json", "fixtures/demo/package.json",
    "docs/tasks/old/Cargo.toml", ".dsh/skills/demo/package.json",
  ]
  let graph = test_graph(paths, [
    test_manifest("package.json", "{}"),
    test_manifest("scripts/testdata/audit_deps/package.json", "{}"),
    test_manifest("fixtures/demo/package.json", "{}"),
    test_manifest("docs/tasks/old/Cargo.toml", "[package]\nname = \"old\"\n"),
    test_manifest(".dsh/skills/demo/package.json", "{}"),
  ])
  assert_true(
    test_roots(graph) == [""],
    msg="only the root manifest is a package candidate",
  )
  let skipped = @graph.skipped_package_manifests(test_snapshot(paths))
  assert_true(skipped.length() == 4, msg="four skipped manifest roots")
  let expected = [
    ".dsh/skills/demo", "docs/tasks/old", "fixtures/demo", "scripts/testdata/audit_deps",
  ]
  let mut i = 0
  while i < expected.length() {
    assert_true(skipped[i].0 == expected[i], msg="skipped root " + expected[i])
    assert_true(
      skipped[i].1 ==
      "test/fixture/archive directory excluded from package recognition",
      msg="stable exclusion reason",
    )
    i = i + 1
  }
}
