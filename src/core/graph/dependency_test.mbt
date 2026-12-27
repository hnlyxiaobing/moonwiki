///|
fn warning_message(graph : @graph.PackageGraph, code : String) -> String {
  for warning in graph.warnings() {
    if warning.code() == code {
      return warning.message()
    }
  }
  ""
}

///|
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

///|
test "pyproject PEP 621 dependencies count externals across multiline arrays and comments" {
  let graph = test_graph(["python/a/pyproject.toml"], [
    test_manifest(
      "python/a/pyproject.toml", "[project]\nname = \"a\"\ndependencies = [\n  \"requests>=2.28\",\n  'rich[extra] >= 13.0', # ui\n  \"numpy ; python_version >= '3.10'\",\n]\n",
    ),
  ])
  assert_true(test_edges(graph) == [], msg="no internal edge")
  assert_true(
    has_warning_code(graph, "external_dependencies"),
    msg="external warning",
  )
  assert_true(
    warning_message(graph, "external_dependencies").contains("3 external"),
    msg=warning_message(graph, "external_dependencies"),
  )
  assert_true(
    !has_warning_code(graph, "malformed_manifest"),
    msg="valid syntax",
  )
}

///|
test "pyproject optional and poetry dependencies deduplicate and keep local path edges" {
  let graph = test_graph(
    ["python/a/pyproject.toml", "python/b/pyproject.toml"],
    [
      test_manifest(
        "python/a/pyproject.toml", "[project]\nname = \"a\"\ndependencies = [\n  \"b >= 1.0\",\n  \"requests\",\n]\n\n[project.optional-dependencies]\ndev = [\n  \"pytest>=7\",\n  \"b\",\n]\n\n[tool.poetry.dependencies]\npython = \"^3.11\"\nrequests = \"^2.31\"\nclick = { version = \"^8\", optional = true }\nlocal = { path = \"../b\", develop = true }\n",
      ),
      test_manifest("python/b/pyproject.toml", "[project]\nname = \"b\"\n"),
    ],
  )
  assert_true(
    test_edges(graph) == ["python/a->python/b"],
    msg="single deduplicated edge",
  )
  assert_true(
    warning_message(graph, "external_dependencies").contains("3 external"),
    msg=warning_message(graph, "external_dependencies"),
  )
  assert_true(
    !has_warning_code(graph, "malformed_manifest"),
    msg="valid syntax",
  )
}

///|
test "pyproject absolute path dependencies never fabricate internal edges" {
  let graph = test_graph(["python/a/pyproject.toml"], [
    test_manifest(
      "python/a/pyproject.toml", "[project]\nname = \"a\"\ndependencies = [\n  { path = \"/opt/b\" },\n  \"pkg @ file:///opt/pkg\",\n]\n\n[tool.poetry.dependencies]\nabs = { path = \"C:/deps/abs\" }\n",
    ),
  ])
  assert_true(graph.edge_count() == 0, msg="no edge")
  assert_true(
    !has_warning_code(graph, "external_dependencies"),
    msg="absolute path is not an external registry dependency",
  )
  assert_true(
    !has_warning_code(graph, "unresolved_dependency"),
    msg="absolute path is ignored, not unresolved",
  )
  assert_true(
    !has_warning_code(graph, "malformed_manifest"),
    msg="syntax is well formed",
  )
}

///|
test "pyproject self dependency and duplicate external dependencies are neutralized" {
  let graph = test_graph(["python/a/pyproject.toml"], [
    test_manifest(
      "python/a/pyproject.toml", "[project]\nname = \"a\"\ndependencies = [\"a\", \"requests\", \"requests\"]\n",
    ),
  ])
  assert_true(graph.edge_count() == 0, msg="self dependency is dropped")
  assert_true(
    warning_message(graph, "external_dependencies").contains("1 external"),
    msg=warning_message(graph, "external_dependencies"),
  )
}

///|
test "pyproject unterminated dependency array emits malformed_manifest" {
  let graph = test_graph(["python/a/pyproject.toml"], [
    test_manifest(
      "python/a/pyproject.toml", "[project]\nname = \"a\"\ndependencies = [\n  \"requests\",\n",
    ),
  ])
  assert_true(graph.edge_count() == 0, msg="no edge from malformed array")
  assert_true(
    has_warning_code(graph, "malformed_manifest"),
    msg="malformed warning",
  )
  assert_true(
    warning_message(graph, "malformed_manifest").contains(
      "unterminated dependencies array",
    ),
    msg=warning_message(graph, "malformed_manifest"),
  )
  assert_true(
    !has_warning_code(graph, "external_dependencies"),
    msg="malformed array yields no invented external count",
  )
}

///|
test "pyproject malformed poetry dependency emits malformed_manifest" {
  let graph = test_graph(["python/a/pyproject.toml"], [
    test_manifest(
      "python/a/pyproject.toml", "[tool.poetry.dependencies]\nnot an assignment\n",
    ),
  ])
  assert_true(
    has_warning_code(graph, "malformed_manifest"),
    msg="malformed poetry entry",
  )
  assert_true(
    warning_message(graph, "malformed_manifest").contains(
      "malformed poetry dependency entry",
    ),
    msg=warning_message(graph, "malformed_manifest"),
  )
}

///|
test "gradle settings includes resolve project references without making settings a package root" {
  let graph = test_graph(
    ["settings.gradle", "app/build.gradle", "lib/build.gradle"],
    [
      test_manifest(
        "settings.gradle", "rootProject.name = 'demo'\ninclude ':app', ':lib'\n",
      ),
      test_manifest(
        "app/build.gradle", "dependencies {\n  implementation project(':lib')\n  api project(':lib')\n  implementation project(':app')\n}\n",
      ),
      test_manifest("lib/build.gradle", ""),
    ],
  )
  assert_true(test_roots(graph) == ["app", "lib"], msg="settings is not a node")
  assert_true(
    test_edges(graph) == ["app->lib"],
    msg="deduplicated internal module edge",
  )
  assert_true(
    !has_warning_code(graph, "external_dependencies") &&
    !has_warning_code(graph, "unresolved_dependency") &&
    !has_warning_code(graph, "malformed_manifest"),
    msg="no warnings",
  )
}

///|
test "gradle kotlin dsl nested module includes resolve to slash paths" {
  let graph = test_graph(
    [
      "settings.gradle.kts", "feature/build.gradle.kts", "core/util/build.gradle.kts",
    ],
    [
      test_manifest(
        "settings.gradle.kts", "rootProject.name = \"demo\"\ninclude(\":feature\", \":core:util\")\n",
      ),
      test_manifest(
        "feature/build.gradle.kts", "dependencies {\n  implementation(project(\":core:util\"))\n}\n",
      ),
      test_manifest("core/util/build.gradle.kts", ""),
    ],
  )
  assert_true(test_roots(graph) == ["core/util", "feature"], msg="module roots")
  assert_true(
    test_edges(graph) == ["feature->core/util"],
    msg="nested project reference edge",
  )
}

///|
test "gradle without settings falls back to default root module mapping" {
  let graph = test_graph(["app/build.gradle", "lib/build.gradle"], [
    test_manifest(
      "app/build.gradle", "dependencies {\n  implementation project(':lib')\n}\n",
    ),
    test_manifest("lib/build.gradle", ""),
  ])
  assert_true(test_edges(graph) == ["app->lib"], msg="default mapping")
}

///|
test "gradle conservative boundaries do not fabricate edges" {
  let complex = test_graph(["client/build.gradle", "lib/build.gradle"], [
    test_manifest(
      "client/build.gradle", "dependencies {\n  implementation \"com.example:lib:1.0\"\n  implementation project(projectPath())\n}\n",
    ),
    test_manifest("lib/build.gradle", ""),
  ])
  assert_true(complex.edge_count() == 0, msg="complex DSL produces no edge")
  let custom = test_graph(
    ["settings.gradle", "app/build.gradle", "lib/build.gradle"],
    [
      test_manifest(
        "settings.gradle", "include ':app', ':lib'\nproject(':lib').projectDir = file('custom/lib')\n",
      ),
      test_manifest(
        "app/build.gradle", "dependencies {\n  implementation project(':lib')\n}\n",
      ),
      test_manifest("lib/build.gradle", ""),
    ],
  )
  assert_true(custom.edge_count() == 0, msg="custom projectDir is not guessed")
  let not_included = test_graph(
    ["settings.gradle", "app/build.gradle", "lib/build.gradle"],
    [
      test_manifest("settings.gradle", "include ':app'\n"),
      test_manifest(
        "app/build.gradle", "dependencies {\n  implementation project(':lib')\n}\n",
      ),
      test_manifest("lib/build.gradle", ""),
    ],
  )
  assert_true(
    not_included.edge_count() == 0,
    msg="unlisted project is not fabricated",
  )
}

///|
test "moon.mod imports resolve internal modules and strip version suffixes" {
  let graph = test_graph(["mods/app/moon.mod", "mods/lib/moon.mod"], [
    test_manifest(
      "mods/app/moon.mod", "name = \"demo/app\"\n\nimport {\n  \"demo/lib@0.1.0\",\n}\n",
    ),
    test_manifest("mods/lib/moon.mod", "name = \"demo/lib\"\n"),
  ])
  assert_true(test_edges(graph) == ["mods/app->mods/lib"], msg="module edge")
  assert_true(
    !has_warning_code(graph, "external_dependencies"),
    msg="internal import is not external",
  )
  assert_true(
    !has_warning_code(graph, "malformed_manifest"),
    msg="valid import block",
  )
}

///|
test "moon.mod external imports are deduplicated and self imports stay neutral" {
  let graph = test_graph(["moon.mod"], [
    test_manifest(
      "moon.mod", "name = \"demo/root\"\n\nimport {\n  \"moonbitlang/x@0.4.6\",\n  \"moonbitlang/x@0.4.6\",\n  \"moonbitlang/core@0.1.0\",\n  \"demo/root@0.1.0\",\n}\n",
    ),
  ])
  assert_true(graph.edge_count() == 0, msg="no edge")
  assert_true(
    warning_message(graph, "external_dependencies").contains("2 external"),
    msg=warning_message(graph, "external_dependencies"),
  )
}

///|
test "moon.mod malformed import block emits malformed_manifest" {
  let graph = test_graph(["moon.mod"], [
    test_manifest(
      "moon.mod", "name = \"demo/root\"\n\nimport {\n  \"demo/x@0.1.0\"\n",
    ),
  ])
  assert_true(graph.edge_count() == 0, msg="no edge")
  assert_true(
    has_warning_code(graph, "malformed_manifest"),
    msg="malformed warning",
  )
  assert_true(
    warning_message(graph, "malformed_manifest").contains(
      "unterminated import block",
    ),
    msg=warning_message(graph, "malformed_manifest"),
  )
}

///|
test "moon.mod legacy deps syntax and moon.mod.json deps remain unparsed boundaries" {
  let legacy = test_graph(["moon.mod"], [
    test_manifest(
      "moon.mod", "name = \"demo/root\"\ndeps {\n  \"moonbitlang/x\" = \"0.4.6\"\n}\noptions(exclude: [\"testdata\"])\n",
    ),
  ])
  assert_true(legacy.edge_count() == 0, msg="legacy deps not parsed")
  assert_true(legacy.warnings().length() == 0, msg="no invented warnings")
  let json_manifest = test_graph(["moon.mod.json"], [
    test_manifest(
      "moon.mod.json", "{\n  \"name\": \"demo/root\",\n  \"deps\": {\n    \"moonbitlang/x\": \"0.4.6\"\n  }\n}\n",
    ),
  ])
  assert_true(
    json_manifest.edge_count() == 0,
    msg="legacy json deps not parsed",
  )
  assert_true(
    !has_warning_code(json_manifest, "malformed_manifest"),
    msg="legacy json deps do not trigger malformed",
  )
}

///|
test "multi-language monorepo resolves internal edges across manifest families" {
  let paths : Array[String] = [
    "web/package.json", "ui/package.json", "web/src/index.ts", "crates/app/Cargo.toml",
    "crates/core/Cargo.toml", "crates/app/src/main.rs", "services/api/go.mod", "services/lib/go.mod",
    "services/api/main.go", "python/app/pyproject.toml", "python/lib/pyproject.toml",
    "python/app/main.py", "settings.gradle", "android/app/build.gradle", "android/lib/build.gradle",
    "mods/app/moon.mod", "mods/lib/moon.mod", "mods/app/src/main.mbt",
  ]
  let manifests : Array[@graph.ManifestText] = [
    test_manifest(
      "web/package.json", "{\n  \"name\": \"web\",\n  \"dependencies\": {\n    \"ui\": \"workspace:*\"\n  }\n}\n",
    ),
    test_manifest("ui/package.json", "{\n  \"name\": \"ui\"\n}\n"),
    test_manifest(
      "crates/app/Cargo.toml", "[package]\nname = \"app\"\n\n[dependencies]\ncore-lib = { path = \"../core\" }\n",
    ),
    test_manifest("crates/core/Cargo.toml", "[package]\nname = \"core-lib\"\n"),
    test_manifest(
      "services/api/go.mod", "module example.com/api\n\ngo 1.21\n\nrequire example.com/lib v1.0.0\n\nreplace example.com/lib => ../lib\n",
    ),
    test_manifest("services/lib/go.mod", "module example.com/lib\n\ngo 1.21\n"),
    test_manifest(
      "python/app/pyproject.toml", "[project]\nname = \"app\"\ndependencies = [\n  \"requests>=2.28\",\n  { path = \"../lib\" },\n]\n",
    ),
    test_manifest("python/lib/pyproject.toml", "[project]\nname = \"lib\"\n"),
    test_manifest(
      "settings.gradle", "rootProject.name = 'root'\ninclude ':android:app', ':android:lib'\n",
    ),
    test_manifest(
      "android/app/build.gradle", "dependencies {\n  implementation project(':android:lib')\n}\n",
    ),
    test_manifest("android/lib/build.gradle", ""),
    test_manifest(
      "mods/app/moon.mod", "name = \"demo/app\"\n\nimport {\n  \"demo/lib@0.1.0\",\n}\n",
    ),
    test_manifest("mods/lib/moon.mod", "name = \"demo/lib\"\n"),
  ]
  let graph = test_graph(paths, manifests)
  assert_true(
    test_roots(graph) ==
    [
      "android/app", "android/lib", "crates/app", "crates/core", "mods/app", "mods/lib",
      "python/app", "python/lib", "services/api", "services/lib", "ui", "web",
    ],
    msg="package roots: " + test_roots(graph).join(","),
  )
  assert_true(
    test_edges(graph) ==
    [
      "android/app->android/lib", "crates/app->crates/core", "mods/app->mods/lib",
      "python/app->python/lib", "services/api->services/lib", "web->ui",
    ],
    msg="edges: " + test_edges(graph).join(","),
  )
  assert_true(
    !has_warning_code(graph, "malformed_manifest"),
    msg="all manifests parse cleanly",
  )
  assert_true(
    !has_warning_code(graph, "unresolved_dependency"),
    msg="no unresolved internal dependencies",
  )
  assert_true(
    warning_message(graph, "external_dependencies").contains("1 external"),
    msg="only the registry dependency is external: " +
      warning_message(graph, "external_dependencies"),
  )
  assert_true(
    has_warning_code(graph, "external_dependencies"),
    msg="external dependency warning present",
  )
}
