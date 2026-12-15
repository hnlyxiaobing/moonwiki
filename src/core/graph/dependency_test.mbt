// Blackbox L0 tests for dependency edges, fan-in and warnings
// (contract: core:graph@v1).

///|
/// The message of the first warning with this code (empty when absent).
fn warning_message(graph : @graph.PackageGraph, code : String) -> String {
  for warning in graph.warnings() {
    if warning.code() == code {
      return warning.message()
    }
  }
  ""
}

///|
/// The path of the first warning with this code (empty when absent).
fn warning_path(graph : @graph.PackageGraph, code : String) -> String {
  for warning in graph.warnings() {
    if warning.code() == code {
      match warning.path() {
        Some(path) => return path
        None => ()
      }
    }
  }
  ""
}

///|
test "an npm dependency matched by package name becomes an edge" {
  let graph = test_graph(
    ["packages/a/package.json", "packages/b/package.json"],
    [
      test_manifest(
        "packages/a/package.json", "{\n  \"name\": \"a\",\n  \"dependencies\": {\n    \"b\": \"workspace:*\"\n  }\n}\n",
      ),
      test_manifest("packages/b/package.json", "{\n  \"name\": \"b\"\n}\n"),
    ],
  )
  assert_true(test_edges(graph) == ["packages/a->packages/b"], msg="edge")
}

///|
test "an npm file: dependency resolves through the relative path" {
  let graph = test_graph(
    ["packages/a/package.json", "packages/b/package.json"],
    [
      test_manifest(
        "packages/a/package.json", "{\n  \"name\": \"a\",\n  \"dependencies\": {\n    \"b\": \"file:../b\"\n  }\n}\n",
      ),
      test_manifest("packages/b/package.json", "{\n  \"name\": \"b\"\n}\n"),
    ],
  )
  assert_true(test_edges(graph) == ["packages/a->packages/b"], msg="file edge")
}

///|
test "registry dependencies are reported as one external warning" {
  let graph = test_graph(["package.json"], [
    test_manifest(
      "package.json", "{\n  \"name\": \"a\",\n  \"dependencies\": {\n    \"react\": \"^18.0.0\"\n  }\n}\n",
    ),
  ])
  assert_true(has_warning_code(graph, "external_dependencies"), msg="warning")
  assert_true(
    warning_message(graph, "external_dependencies").contains("1 external"),
    msg="count one",
  )
  assert_true(test_edges(graph) == [], msg="no internal edge")
}

///|
test "external warnings aggregate per package" {
  let graph = test_graph(["package.json"], [
    test_manifest(
      "package.json", "{\n  \"name\": \"a\",\n  \"dependencies\": {\n    \"react\": \"^18.0.0\",\n    \"vue\": \"^3.0.0\"\n  }\n}\n",
    ),
  ])
  assert_true(
    warning_message(graph, "external_dependencies").contains("2 external"),
    msg="count two",
  )
}

///|
test "an unresolved relative dependency becomes a warning, not an edge" {
  let graph = test_graph(["packages/a/package.json"], [
    test_manifest(
      "packages/a/package.json", "{\n  \"name\": \"a\",\n  \"dependencies\": {\n    \"b\": \"file:../missing\"\n  }\n}\n",
    ),
  ])
  assert_true(test_edges(graph) == [], msg="no edge")
  assert_true(has_warning_code(graph, "unresolved_dependency"), msg="warning")
  assert_true(
    warning_path(graph, "unresolved_dependency") == "packages/a",
    msg="warning path",
  )
}

///|
test "a Cargo path dependency becomes an edge" {
  let graph = test_graph(["crates/a/Cargo.toml", "crates/b/Cargo.toml"], [
    test_manifest(
      "crates/a/Cargo.toml", "[package]\nname = \"a\"\n\n[dependencies]\nb = { path = \"../b\" }\n",
    ),
    test_manifest("crates/b/Cargo.toml", "[package]\nname = \"b\"\n"),
  ])
  assert_true(test_edges(graph) == ["crates/a->crates/b"], msg="path edge")
}

///|
test "a Cargo version dependency matched by package name becomes an edge" {
  let graph = test_graph(["crates/a/Cargo.toml", "crates/b/Cargo.toml"], [
    test_manifest(
      "crates/a/Cargo.toml", "[package]\nname = \"a\"\n\n[dependencies]\nb = \"0.1.0\"\n",
    ),
    test_manifest("crates/b/Cargo.toml", "[package]\nname = \"b\"\n"),
  ])
  assert_true(test_edges(graph) == ["crates/a->crates/b"], msg="name edge")
}

///|
test "a go.mod require matched by module name becomes an edge" {
  let graph = test_graph(["services/a/go.mod", "services/b/go.mod"], [
    test_manifest(
      "services/a/go.mod", "module example.com/a\n\ngo 1.21\n\nrequire (\n\texample.com/b v1.0.0\n)\n",
    ),
    test_manifest("services/b/go.mod", "module example.com/b\n\ngo 1.21\n"),
  ])
  assert_true(test_edges(graph) == ["services/a->services/b"], msg="go edge")
}

///|
test "a go.mod replace with a local path becomes an edge" {
  let graph = test_graph(["services/a/go.mod", "services/b/go.mod"], [
    test_manifest(
      "services/a/go.mod", "module example.com/a\n\nrequire example.com/b v1.0.0\n\nreplace example.com/b => ../b\n",
    ),
    test_manifest("services/b/go.mod", "module example.com/b\n"),
  ])
  assert_true(test_edges(graph) == ["services/a->services/b"], msg="replace")
}

///|
test "a maven module becomes an edge" {
  let graph = test_graph(["pom.xml", "lib/pom.xml"], [
    test_manifest(
      "pom.xml", "<project>\n  <modules>\n    <module>lib</module>\n  </modules>\n</project>\n",
    ),
    test_manifest("lib/pom.xml", "<project>\n</project>\n"),
  ])
  assert_true(test_edges(graph) == ["->lib"], msg="module edge")
}

///|
test "a csproj project reference becomes an edge" {
  let graph = test_graph(["apps/A/A.csproj", "Lib/Lib.csproj"], [
    test_manifest(
      "apps/A/A.csproj", "<Project Sdk=\"Microsoft.NET.Sdk\">\n  <ItemGroup>\n    <ProjectReference Include=\"..\\..\\Lib\\Lib.csproj\" />\n  </ItemGroup>\n</Project>\n",
    ),
    test_manifest("Lib/Lib.csproj", "<Project Sdk=\"Microsoft.NET.Sdk\" />\n"),
  ])
  assert_true(test_edges(graph) == ["apps/A->Lib"], msg="project reference")
}

///|
test "a pyproject path dependency becomes an edge" {
  let graph = test_graph(
    ["python/a/pyproject.toml", "python/b/pyproject.toml"],
    [
      test_manifest(
        "python/a/pyproject.toml", "[project]\nname = \"a\"\ndependencies = [\n  { path = \"../b\" },\n]\n",
      ),
      test_manifest("python/b/pyproject.toml", "[project]\nname = \"b\"\n"),
    ],
  )
  assert_true(test_edges(graph) == ["python/a->python/b"], msg="python edge")
}

///|
test "a composer require matched by package name becomes an edge" {
  let graph = test_graph(["php/a/composer.json", "php/b/composer.json"], [
    test_manifest(
      "php/a/composer.json", "{\n  \"name\": \"acme/a\",\n  \"require\": {\n    \"acme/b\": \"*\"\n  }\n}\n",
    ),
    test_manifest("php/b/composer.json", "{\n  \"name\": \"acme/b\"\n}\n"),
  ])
  assert_true(test_edges(graph) == ["php/a->php/b"], msg="composer edge")
}

///|
test "a Gemfile path dependency becomes an edge" {
  let graph = test_graph(["ruby/a/Gemfile", "ruby/b/Gemfile"], [
    test_manifest("ruby/a/Gemfile", "gem \"b\", path: \"../b\"\n"),
    test_manifest("ruby/b/Gemfile", "source \"https://rubygems.org\"\n"),
  ])
  assert_true(test_edges(graph) == ["ruby/a->ruby/b"], msg="gem edge")
}

///|
test "a mix path dependency becomes an edge" {
  let graph = test_graph(["elixir/a/mix.exs", "elixir/b/mix.exs"], [
    test_manifest(
      "elixir/a/mix.exs", "defp deps do\n  [\n    {:b, path: \"../b\"},\n  ]\nend\n",
    ),
    test_manifest("elixir/b/mix.exs", "defp deps do\n  []\nend\n"),
  ])
  assert_true(test_edges(graph) == ["elixir/a->elixir/b"], msg="mix edge")
}

///|
test "duplicate dependency declarations collapse to one edge" {
  let graph = test_graph(
    ["packages/a/package.json", "packages/b/package.json"],
    [
      test_manifest(
        "packages/a/package.json", "{\n  \"name\": \"a\",\n  \"dependencies\": {\n    \"b\": \"workspace:*\"\n  },\n  \"devDependencies\": {\n    \"b\": \"workspace:*\"\n  }\n}\n",
      ),
      test_manifest("packages/b/package.json", "{\n  \"name\": \"b\"\n}\n"),
    ],
  )
  assert_true(graph.edge_count() == 1, msg="deduplicated")
}

///|
test "a self dependency is dropped without an external warning" {
  let graph = test_graph(["package.json"], [
    test_manifest(
      "package.json", "{\n  \"name\": \"a\",\n  \"dependencies\": {\n    \"a\": \"*\"\n  }\n}\n",
    ),
  ])
  assert_true(graph.edge_count() == 0, msg="no self edge")
  assert_true(
    !has_warning_code(graph, "external_dependencies"),
    msg="self is not external",
  )
}

///|
test "fan-in counts distinct incoming edges and keeps zero entries" {
  let graph = test_graph(
    [
      "packages/a/package.json", "packages/b/package.json", "packages/c/package.json",
    ],
    [
      test_manifest(
        "packages/a/package.json", "{\n  \"name\": \"a\",\n  \"dependencies\": {\n    \"b\": \"workspace:*\"\n  }\n}\n",
      ),
      test_manifest("packages/b/package.json", "{\n  \"name\": \"b\"\n}\n"),
      test_manifest(
        "packages/c/package.json", "{\n  \"name\": \"c\",\n  \"dependencies\": {\n    \"b\": \"workspace:*\"\n  }\n}\n",
      ),
    ],
  )
  assert_true(test_fan_in(graph, "packages/b") == 2, msg="b fan-in")
  assert_true(test_fan_in(graph, "packages/a") == 0, msg="a fan-in zero")
  assert_true(test_fan_in(graph, "packages/c") == 0, msg="c fan-in zero")
  assert_true(graph.fan_in().length() == 3, msg="one fan-in per node")
}

///|
test "dependency edges are sorted by from then to" {
  let graph = test_graph(
    [
      "packages/a/package.json", "packages/b/package.json", "packages/c/package.json",
    ],
    [
      test_manifest(
        "packages/a/package.json", "{\n  \"name\": \"a\",\n  \"dependencies\": {\n    \"b\": \"workspace:*\",\n    \"c\": \"workspace:*\"\n  }\n}\n",
      ),
      test_manifest(
        "packages/b/package.json", "{\n  \"name\": \"b\",\n  \"dependencies\": {\n    \"c\": \"workspace:*\"\n  }\n}\n",
      ),
      test_manifest("packages/c/package.json", "{\n  \"name\": \"c\"\n}\n"),
    ],
  )
  assert_true(
    test_edges(graph) ==
    [
      "packages/a->packages/b", "packages/a->packages/c", "packages/b->packages/c",
    ],
    msg="sorted edges",
  )
}

///|
test "a recognised manifest without text yields a missing-text warning" {
  let graph = test_graph(["package.json"], [])
  assert_true(has_warning_code(graph, "missing_manifest_text"), msg="warning")
  assert_true(
    warning_path(graph, "missing_manifest_text") == "package.json",
    msg="manifest path",
  )
}

///|
test "maven dependency elements are counted as external" {
  let graph = test_graph(["pom.xml"], [
    test_manifest(
      "pom.xml", "<project>\n  <dependencies>\n    <dependency>\n    </dependency>\n  </dependencies>\n</project>\n",
    ),
  ])
  assert_true(
    warning_message(graph, "external_dependencies").contains("1 external"),
    msg="maven external count",
  )
}

///|
test "a moon.mod manifest without dependencies produces no warnings" {
  let graph = test_graph(["moon.mod"], [
    test_manifest("moon.mod", "name = \"hnlyxiaobing/moonwiki\"\n"),
  ])
  assert_true(graph.node_count() == 1, msg="one node")
  assert_true(graph.edge_count() == 0, msg="no edges")
  assert_true(graph.warnings().length() == 0, msg="no warnings")
  match test_node(graph, "") {
    Some(node) =>
      assert_true(
        node.manifest() == Some(@graph.ManifestKind::MoonMod),
        msg="moon.mod dialect",
      )
    None => assert_true(false, msg="node missing")
  }
}

///|
test "moon.pkg internal imports create edges and skip conditional blocks" {
  let graph = test_graph(
    [
      "moon.mod", "src/core/model/moon.pkg", "src/core/graph/moon.pkg", "src/core/graph/analyze.mbt",
    ],
    [
      test_manifest("moon.mod", "name = \"demo/engine\"\n"),
      test_manifest("src/core/model/moon.pkg", ""),
      test_manifest(
        "src/core/graph/moon.pkg", "// package dependencies\nimport {\n  \"demo/engine/src/core/model\", // model package\n  \"moonbitlang/core/encoding/utf8\" @encoding/utf8,\n}\n\nimport {\n  \"demo/engine/src/missing\"\n} for \"test\"\n",
      ),
    ],
  )
  assert_true(
    test_edges(graph) == ["src/core/graph->src/core/model"],
    msg="only the runtime internal import is an edge",
  )
  assert_true(
    has_warning_code(graph, "external_dependencies"),
    msg="stdlib import counted external",
  )
  assert_true(
    !has_warning_code(graph, "unresolved_dependency"),
    msg="conditional test import is not resolved",
  )
  assert_true(
    !has_warning_code(graph, "malformed_manifest"),
    msg="valid import syntax",
  )
}

///|
test "moon.pkg import of an unknown package in the module is unresolved" {
  let graph = test_graph(["moon.mod", "src/a/moon.pkg"], [
    test_manifest("moon.mod", "name = \"demo/engine\"\n"),
    test_manifest(
      "src/a/moon.pkg", "import {\n  \"demo/engine/src/missing\"\n}\n",
    ),
  ])
  assert_true(graph.edge_count() == 0, msg="no edge")
  assert_true(
    has_warning_code(graph, "unresolved_dependency"),
    msg="unresolved internal import",
  )
  let message = warning_message(graph, "unresolved_dependency")
  assert_true(
    message.contains("demo/engine/src/missing"),
    msg="unresolved reference named",
  )
  assert_true(
    warning_path(graph, "unresolved_dependency") == "src/a",
    msg="warning points at the importing package root",
  )
}

///|
test "moon.pkg malformed import syntax emits a malformed_manifest warning" {
  let graph = test_graph(["moon.mod", "src/a/moon.pkg"], [
    test_manifest("moon.mod", "name = \"demo/engine\"\n"),
    test_manifest("src/a/moon.pkg", "import \"demo/engine/src/b\"\n"),
  ])
  assert_true(graph.edge_count() == 0, msg="no edge")
  assert_true(
    has_warning_code(graph, "malformed_manifest"),
    msg="malformed manifest warning",
  )
  assert_true(
    warning_path(graph, "malformed_manifest") == "src/a/moon.pkg",
    msg="warning path",
  )
  assert_true(
    warning_message(graph, "malformed_manifest").contains(
      "import must be followed by `{`",
    ),
    msg="reason names the missing brace",
  )
}

///|
test "moon.pkg unterminated import block emits a malformed_manifest warning" {
  let graph = test_graph(["moon.mod", "src/a/moon.pkg"], [
    test_manifest("moon.mod", "name = \"demo/engine\"\n"),
    test_manifest("src/a/moon.pkg", "import {\n  \"demo/engine/src/b\"\n"),
  ])
  assert_true(graph.edge_count() == 0, msg="no edge")
  assert_true(
    warning_message(graph, "malformed_manifest").contains(
      "unterminated import block",
    ),
    msg="unterminated block named",
  )
}
