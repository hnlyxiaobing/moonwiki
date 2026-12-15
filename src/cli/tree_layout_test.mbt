// Nested document-tree output layout, nested SUMMARY navigation and
// depth-aware source citation links (L1-4 / L2-7). Offline only.

///|
fn tree_layout_json_file(path : String, text : String) -> @spi.FakeFile {
  @spi.FakeFile::{ path, content: vl3_bytes(text), }
}

///|
fn tree_layout_git() -> @spi.FakeGitAccess {
  let files : Array[@spi.FakeFile] = [
    tree_layout_json_file("README.md", "# Demo\n\nNested layout fixture.\n"),
    tree_layout_json_file("root.mbt", "///|\npub fn root() -> Int { 0 }\n"),
    tree_layout_json_file(
      "package.json", "{\n  \"name\": \"root-demo\",\n  \"workspaces\": [\"packages/*\"]\n}\n",
    ),
    tree_layout_json_file(
      "packages/a/package.json", "{\n  \"name\": \"a\"\n}\n",
    ),
    tree_layout_json_file(
      "packages/a/src/a.ts", "export function a() { return 1; }\n",
    ),
    tree_layout_json_file("packages/a/a.mbt", "///|\npub fn a() -> Int { 1 }\n"),
    tree_layout_json_file(
      "packages/a/a1.mbt", "///|\npub fn a1() -> Int { 11 }\n",
    ),
    tree_layout_json_file(
      "packages/a/a2.mbt", "///|\npub fn a2() -> Int { 12 }\n",
    ),
    tree_layout_json_file(
      "packages/a/a3.mbt", "///|\npub fn a3() -> Int { 13 }\n",
    ),
    tree_layout_json_file(
      "packages/a/a4.mbt", "///|\npub fn a4() -> Int { 14 }\n",
    ),
    tree_layout_json_file(
      "packages/a/b/package.json", "{\n  \"name\": \"b\"\n}\n",
    ),
    tree_layout_json_file(
      "packages/a/b/b.mbt", "///|\npub fn nested_b() -> Int { 2 }\n",
    ),
    tree_layout_json_file(
      "packages/a/b/b1.mbt", "///|\npub fn nested_b1() -> Int { 21 }\n",
    ),
    tree_layout_json_file(
      "packages/a/b/b2.mbt", "///|\npub fn nested_b2() -> Int { 22 }\n",
    ),
    tree_layout_json_file(
      "packages/a/b/b3.mbt", "///|\npub fn nested_b3() -> Int { 23 }\n",
    ),
    tree_layout_json_file(
      "packages/a/b/b4.mbt", "///|\npub fn nested_b4() -> Int { 24 }\n",
    ),
    tree_layout_json_file(
      "packages/a/b/src/b.ts", "export function b() { return 2; }\n",
    ),
  ]
  ac_must_spi(@spi.FakeGitAccess::make(files, None, None), "tree layout git")
}

///|
test "nested tree layout writes tree paths and nested SUMMARY" {
  let model = @spi.RecordingModelProvider::make(ac_caps(), [
    ac_resp("# Module A\n\nA module body.\n", 100, 50),
    ac_resp("# Module B\n\nB module body.\n", 100, 50),
    ac_resp("# Overview\n\nOverview body.\n", 100, 50),
  ])
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    tree_layout_git(),
    model,
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
    "--output-format", "markdown",
  ])
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="nested layout generate exits 0, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  assert_true(
    ac_has_file(files, "wiki/overview/overview.md"),
    msg="root page uses overview/overview.md: " +
      ac_dump(files.map(fn(pair) { pair.0 })),
  )
  assert_true(
    ac_has_file(files, "wiki/modules/packages/a/a.md"),
    msg="module page uses modules/<root>/<leaf>.md",
  )
  assert_true(
    ac_has_file(files, "wiki/modules/packages/a/b/b.md"),
    msg="nested module keeps the full tree path",
  )
  let modules_index = match ac_find(files, "wiki/modules/modules.md") {
    Some(content) => content
    None => abort("modules directory index is missing")
  }
  assert_true(
    ac_str_contains(modules_index, "<!-- moonwiki:directory-index -->"),
    msg="directory index carries marker: " + modules_index,
  )
  assert_true(
    ac_str_contains(modules_index, "[packages](packages/packages.md)"),
    msg="modules index links child directory index: " + modules_index,
  )
  let packages_index = match
    ac_find(files, "wiki/modules/packages/packages.md") {
    Some(content) => content
    None => abort("packages directory index is missing")
  }
  assert_true(
    ac_str_contains(packages_index, "[Module A](a/a.md)"),
    msg="packages index links child page: " + packages_index,
  )
  let summary = match ac_find(files, "wiki/SUMMARY.md") {
    Some(content) => content
    None => abort("SUMMARY.md is missing")
  }
  assert_true(
    ac_str_contains(summary, "- [Overview](overview/overview.md)"),
    msg="overview is top-level: " + summary,
  )
  assert_true(
    ac_str_contains(summary, "  - [Module A](modules/packages/a/a.md)"),
    msg="module a nests under overview: " + summary,
  )
  assert_true(
    ac_str_contains(summary, "    - [Module B](modules/packages/a/b/b.md)"),
    msg="nested module b nests under module a: " + summary,
  )
  session.close()
}

///|
test "nested PageJson page links use depth-aware prefixes and strict validate passes" {
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    tree_layout_git(),
    Vl3JsonModel::{ caps: vl3_caps(), },
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
  ])
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="PageJson nested generate exits 0, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  let module_page = match ac_find(files, "wiki/modules/packages/a/a.md") {
    Some(content) => content
    None =>
      abort(
        "nested module page missing: " + ac_dump(files.map(fn(pair) { pair.0 })),
      )
  }
  assert_true(
    ac_str_contains(module_page, "../../../../packages/"),
    msg="nested citation prefix points back to repo root: " + module_page,
  )
  assert_true(
    ac_has_file(files, ".moonwiki/ir/modules/packages/a/a.json"),
    msg="nested PageIr sidecar mirrors the tree path",
  )
  assert_true(
    ac_has_file(files, ".moonwiki/ir/overview/overview.json"),
    msg="root PageIr sidecar mirrors overview/overview.md",
  )
  let (io2, out2, err2) = @cli.capturing_stdio()
  let strict = @cli.run_validate_fake(
    ac_validate_flags(["mw", "validate", ".", "--out", "wiki", "--strict"]),
    fs,
    session,
    io2,
  )
  assert_true(
    @cli.exit_code_of(strict) == 0,
    msg="strict validation accepts nested layout, got exit " +
      @cli.exit_code_of(strict).to_string() +
      " out=" +
      ac_dump(out2) +
      " err=" +
      ac_dump(err2),
  )
  assert_true(ac_lines_contain(out2, "error_pages: 0"), msg=ac_dump(out2))
  session.close()
}

///|
test "nested --out wiki/v2 renders depth-aware prefixes and strict validate passes" {
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    tree_layout_git(),
    Vl3JsonModel::{ caps: vl3_caps(), },
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki/v2", "--model", "model-x", "--provider",
    "openai-compatible",
  ])
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="nested out generate exits 0, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  let module_page = match ac_find(files, "wiki/v2/modules/packages/a/a.md") {
    Some(content) => content
    None =>
      abort(
        "nested out module page missing: " +
        ac_dump(files.map(fn(pair) { pair.0 })),
      )
  }
  assert_true(
    ac_str_contains(module_page, "../../../../../packages/"),
    msg="out depth 2 + tree depth 3 climbs five levels: " + module_page,
  )
  let (io2, out2, err2) = @cli.capturing_stdio()
  let strict = @cli.run_validate_fake(
    ac_validate_flags(["mw", "validate", ".", "--out", "wiki/v2", "--strict"]),
    fs,
    session,
    io2,
  )
  assert_true(
    @cli.exit_code_of(strict) == 0,
    msg="strict validation accepts nested out, got exit " +
      @cli.exit_code_of(strict).to_string() +
      " out=" +
      ac_dump(out2) +
      " err=" +
      ac_dump(err2),
  )
  assert_true(ac_lines_contain(out2, "error_pages: 0"), msg=ac_dump(out2))
  session.close()
}
