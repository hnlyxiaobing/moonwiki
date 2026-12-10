// Blackbox L0 tests for graph input validation and deterministic ordering
// (contract: core:graph@v1).

///|
test "repeated analysis of equal input yields an equal graph" {
  let paths = ["packages/a/package.json", "packages/b/package.json"]
  let manifests = [
    test_manifest(
      "packages/a/package.json", "{\n  \"name\": \"a\",\n  \"dependencies\": {\n    \"b\": \"workspace:*\"\n  }\n}\n",
    ),
    test_manifest("packages/b/package.json", "{\n  \"name\": \"b\"\n}\n"),
  ]
  let first = test_graph(paths, manifests)
  let second = test_graph(paths, manifests)
  assert_true(first == second, msg="deterministic graph")
}

///|
test "nodes and fan-in are ordered by package path" {
  let graph = test_graph(["z/package.json", "a/package.json"], [
    test_manifest("z/package.json", "{}"),
    test_manifest("a/package.json", "{}"),
  ])
  assert_true(test_roots(graph) == ["a", "z"], msg="sorted nodes")
  let fan_in_roots : Array[String] = []
  for entry in graph.fan_in() {
    fan_in_roots.push(entry.root().to_string())
  }
  assert_true(fan_in_roots == ["a", "z"], msg="fan-in order")
}

///|
test "find_node returns a node for a known root and none otherwise" {
  let graph = test_graph(["packages/a/package.json"], [
    test_manifest("packages/a/package.json", "{}"),
  ])
  let known = match @graph.PackagePath::parse("packages/a") {
    Ok(path) => path
    Err(_) => abort("known fixture")
  }
  let unknown = match @graph.PackagePath::parse("packages/missing") {
    Ok(path) => path
    Err(_) => abort("unknown fixture")
  }
  assert_true(graph.find_node(known) != None, msg="known root")
  assert_true(graph.find_node(unknown) == None, msg="unknown root")
}

///|
test "node and edge counts reflect the fixture" {
  let graph = test_graph(
    ["packages/a/package.json", "packages/b/package.json"],
    [
      test_manifest(
        "packages/a/package.json", "{\n  \"name\": \"a\",\n  \"dependencies\": {\n    \"b\": \"workspace:*\"\n  }\n}\n",
      ),
      test_manifest("packages/b/package.json", "{\n  \"name\": \"b\"\n}\n"),
    ],
  )
  assert_true(graph.node_count() == 2, msg="two nodes")
  assert_true(graph.edge_count() == 1, msg="one edge")
}

///|
test "GraphInput rejects duplicate manifest paths" {
  let duplicate = test_manifest("package.json", "{}")
  match
    @graph.GraphInput::make(test_snapshot([]), [
      duplicate,
      test_manifest("package.json", "{}"),
    ]) {
    Ok(_) => assert_true(false, msg="duplicate must be rejected")
    Err(error) =>
      assert_true(
        error.message().contains("duplicate manifest text"),
        msg=error.message(),
      )
  }
}

///|
test "GraphInput sorts manifests and leaves the caller array untouched" {
  let manifests = [
    test_manifest("z/package.json", "{}"),
    test_manifest("a/package.json", "{}"),
  ]
  let input = match @graph.GraphInput::make(test_snapshot([]), manifests) {
    Ok(value) => value
    Err(_) => abort("valid input fixture")
  }
  let paths : Array[String] = []
  for manifest in input.manifests() {
    paths.push(manifest.path().to_string())
  }
  assert_true(paths == ["a/package.json", "z/package.json"], msg="sorted")
  assert_true(
    manifests[0].path().to_string() == "z/package.json",
    msg="caller array untouched",
  )
}

///|
test "GraphInput keeps the snapshot identity" {
  let input = test_input([], [])
  assert_true(input.snapshot().snapshot_id() == "snap", msg="snapshot kept")
}

///|
test "degraded warnings expose a stable code and no path" {
  let graph = test_graph(["src/lib.rs"], [])
  let warning = graph.warnings()[0]
  assert_true(warning.code() == "degraded_scope", msg="code")
  assert_true(warning.path() == None, msg="no path")
  assert_true(warning.message().contains("degraded"), msg="message")
}

///|
test "warning codes are deterministic across runs" {
  let paths = ["src/lib.rs", "docs/guide.md"]
  let first = test_warning_codes(test_graph(paths, []))
  let second = test_warning_codes(test_graph(paths, []))
  assert_true(first == second, msg="stable warning order")
}
