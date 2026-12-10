// Blackbox L0 tests for deterministic entry-point detection
// (contract: core:graph@v1).

///|
/// The root package entry of a fixture graph.
fn root_entry(
  paths : Array[String],
  manifests : Array[@graph.ManifestText],
) -> @graph.EntryPoint? {
  let graph = test_graph(paths, manifests)
  match test_node(graph, "") {
    Some(node) => node.entry()
    None => abort("root node fixture")
  }
}

///|
/// Whether the root package entry matches the expected kind and path.
fn root_entry_is(
  paths : Array[String],
  manifests : Array[@graph.ManifestText],
  kind : @graph.EntryKind,
  path : String,
) -> Bool {
  match root_entry(paths, manifests) {
    Some(entry) => entry.kind() == kind && entry.path() == path
    None => false
  }
}

///|
test "main file naming detects a Main entry" {
  assert_true(
    root_entry_is(
      ["package.json", "src/main.rs"],
      [test_manifest("package.json", "{}")],
      @graph.EntryKind::Main,
      "src/main.rs",
    ),
    msg="main",
  )
}

///|
test "index file naming detects an Index entry" {
  assert_true(
    root_entry_is(
      ["package.json", "index.ts"],
      [test_manifest("package.json", "{}")],
      @graph.EntryKind::Index,
      "index.ts",
    ),
    msg="index",
  )
}

///|
test "server file naming detects a Server entry" {
  assert_true(
    root_entry_is(
      ["package.json", "server.js"],
      [test_manifest("package.json", "{}")],
      @graph.EntryKind::Server,
      "server.js",
    ),
    msg="server",
  )
}

///|
test "app file naming detects an App entry" {
  assert_true(
    root_entry_is(
      ["package.json", "app.py"],
      [test_manifest("package.json", "{}")],
      @graph.EntryKind::App,
      "app.py",
    ),
    msg="app",
  )
}

///|
test "cli file naming detects a Cli entry" {
  assert_true(
    root_entry_is(
      ["package.json", "cli.go"],
      [test_manifest("package.json", "{}")],
      @graph.EntryKind::Cli,
      "cli.go",
    ),
    msg="cli",
  )
}

///|
test "capitalised entry names are recognised" {
  assert_true(
    root_entry_is(
      ["package.json", "src/Main.java"],
      [test_manifest("package.json", "{}")],
      @graph.EntryKind::Main,
      "src/Main.java",
    ),
    msg="Main.java",
  )
}

///|
test "main outranks index when both are present" {
  assert_true(
    root_entry_is(
      ["package.json", "index.ts", "main.ts"],
      [test_manifest("package.json", "{}")],
      @graph.EntryKind::Main,
      "main.ts",
    ),
    msg="main wins",
  )
}

///|
test "a look-alike file such as maintenance.rs is not an entry" {
  let entry = root_entry(["package.json", "src/maintenance.rs"], [
    test_manifest("package.json", "{}"),
  ])
  assert_true(entry == None, msg="no false positive")
}

///|
test "a documentation index.md is not an entry" {
  let entry = root_entry(["package.json", "docs/index.md"], [
    test_manifest("package.json", "{}"),
  ])
  assert_true(entry == None, msg="docs are not entry points")
}

///|
test "package.json main declares a Main entry" {
  assert_true(
    root_entry_is(
      ["package.json", "src/entry.js"],
      [
        test_manifest(
          "package.json", "{\n  \"name\": \"a\",\n  \"main\": \"src/entry.js\"\n}\n",
        ),
      ],
      @graph.EntryKind::Main,
      "src/entry.js",
    ),
    msg="declared main",
  )
}

///|
test "a manifest main that is absent from the snapshot falls back to naming" {
  assert_true(
    root_entry_is(
      ["package.json", "index.js"],
      [
        test_manifest(
          "package.json", "{\n  \"name\": \"a\",\n  \"main\": \"dist/index.js\"\n}\n",
        ),
      ],
      @graph.EntryKind::Index,
      "index.js",
    ),
    msg="fallback to index",
  )
}

///|
test "package.json bin declares a Cli entry" {
  assert_true(
    root_entry_is(
      ["package.json", "bin/tool.js"],
      [
        test_manifest(
          "package.json", "{\n  \"name\": \"a\",\n  \"bin\": \"bin/tool.js\"\n}\n",
        ),
      ],
      @graph.EntryKind::Cli,
      "bin/tool.js",
    ),
    msg="declared bin",
  )
}

///|
test "a Cargo [[bin]] path declares a Main entry" {
  assert_true(
    root_entry_is(
      ["Cargo.toml", "src/tool.rs"],
      [
        test_manifest(
          "Cargo.toml", "[package]\nname = \"a\"\n\n[[bin]]\nname = \"tool\"\npath = \"src/tool.rs\"\n",
        ),
      ],
      @graph.EntryKind::Main,
      "src/tool.rs",
    ),
    msg="cargo bin",
  )
}

///|
test "entry detection respects package boundaries" {
  let graph = test_graph(["packages/a/package.json", "packages/ab/main.rs"], [
    test_manifest("packages/a/package.json", "{}"),
  ])
  match test_node(graph, "packages/a") {
    Some(node) =>
      assert_true(node.entry() == None, msg="sibling prefix is not inside")
    None => assert_true(false, msg="package a missing")
  }
}

///|
test "entry paths stay repository-relative inside nested packages" {
  let graph = test_graph(
    ["packages/a/package.json", "packages/a/src/main.rs"],
    [test_manifest("packages/a/package.json", "{}")],
  )
  match test_node(graph, "packages/a") {
    Some(node) =>
      match node.entry() {
        Some(entry) => {
          assert_true(entry.kind() == @graph.EntryKind::Main, msg="main")
          assert_true(
            entry.path() == "packages/a/src/main.rs",
            msg="repo-relative path",
          )
          assert_true(
            node.confidence() == @graph.Confidence::High,
            msg="high confidence with entry",
          )
        }
        None => assert_true(false, msg="entry missing")
      }
    None => assert_true(false, msg="package a missing")
  }
}
