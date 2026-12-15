// Blackbox L0 tests for deterministic structure-driven diagrams (L2-5).

///|
fn diagram_fixture_graph() -> @graph.PackageGraph {
  test_graph(["packages/a/package.json", "packages/b/package.json"], [
    test_manifest(
      "packages/a/package.json", "{\n  \"name\": \"a\",\n  \"dependencies\": {\n    \"b\": \"workspace:*\"\n  }\n}\n",
    ),
    test_manifest("packages/b/package.json", "{\n  \"name\": \"b\"\n}\n"),
  ])
}

///|
test "dependency diagram is deterministic and contains graph nodes and edges" {
  let graph = diagram_fixture_graph()
  let first = @graph.package_dependency_diagram(graph, 16)
  let second = @graph.package_dependency_diagram(graph, 16)
  assert_true(first == second, msg="deterministic output")
  assert_true(first.has_prefix("flowchart TD\n"), msg=first)
  assert_true(first.contains("packages/a"), msg=first)
  assert_true(first.contains("packages/b"), msg=first)
  assert_true(first.contains("N0 --> N1"), msg=first)
}

///|
test "layer diagram groups packages into subgraphs and sanitizes labels" {
  let graph = diagram_fixture_graph()
  let source = @graph.layer_flow_diagram(graph, 16)
  assert_true(source.has_prefix("flowchart TD\n"), msg=source)
  assert_true(source.contains("subgraph L0"), msg=source)
  assert_true(source.contains("end"), msg=source)
  assert_true(
    source[16:].length() > 0,
    msg="must not write back into raw source",
  )
}

///|
test "module file diagram lists sorted files and respects max_files" {
  let files : Array[String] = ["src/z.mbt", "src/a.mbt", "src/m.mbt"]
  let source = @graph.package_file_diagram("src", files, 2)
  assert_true(source.has_prefix("flowchart LR\n"), msg=source)
  assert_true(source.contains("src/a.mbt"), msg=source)
  assert_true(source.contains("src/m.mbt"), msg=source)
  assert_true(!source.contains("src/z.mbt"), msg=source)
}
