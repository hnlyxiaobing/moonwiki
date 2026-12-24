// Blackbox L0 tests for PageFacts (ADR-033 Phase 2).

///|
/// Build one evidence item fixture.
fn ft_item(
  id : String,
  path : String,
  lang : String,
  start_line : Int32,
  end_line : Int32,
  text : String,
) -> @context.EvidenceItem {
  let repo_path = match @model.RepoPath::parse(path) {
    Ok(p) => Some(p)
    Err(_) => abort("facts fixture: invalid path: " + path)
  }
  let meta : Array[String] = [
    "kind=chunk",
    "language=" + lang,
    "lines=" + start_line.to_string() + "-" + end_line.to_string(),
  ]
  match
    @context.EvidenceItem::make(
      id,
      @context.EvidenceKind::Chunk,
      repo_path,
      1.0,
      text,
      meta,
    ) {
    Ok(item) => item
    Err(_) => abort("facts fixture: invalid evidence item: " + id)
  }
}

///|
/// Build one coverage evidence item fixture.
fn ft_coverage_item(id : String, text : String) -> @context.EvidenceItem {
  let meta : Array[String] = ["kind=coverage"]
  match
    @context.EvidenceItem::make(
      id,
      @context.EvidenceKind::Coverage,
      None,
      0.0,
      text,
      meta,
    ) {
    Ok(item) => item
    Err(_) => abort("facts fixture: invalid coverage item: " + id)
  }
}

///|
/// Build one snapshot fixture with the supplied paths.
fn ft_snapshot(paths : Array[String]) -> @model.Snapshot {
  let entries : Array[@model.FileEntry] = []
  let mut i = 0
  while i < paths.length() {
    let path = paths[i]
    let repo_path = match @model.RepoPath::parse(path) {
      Ok(p) => p
      Err(_) => abort("facts fixture: invalid snapshot path: " + path)
    }
    match
      @model.FileEntry::make(
        repo_path,
        10,
        "moonbit",
        @model.FileKind::Other,
        "h" + i.to_string(),
        true,
        None,
        @model.Sensitivity::Normal,
      ) {
      Ok(entry) => entries.push(entry)
      Err(_) => abort("facts fixture: invalid file entry: " + path)
    }
    i = i + 1
  }
  match
    @model.Snapshot::make(
      "snap",
      Some("commit"),
      @model.SourceKind::Git,
      "",
      "pol",
      "man",
      entries,
    ) {
    Ok(snapshot) => snapshot
    Err(_) => abort("facts fixture: invalid snapshot")
  }
}

///|
/// Build one manifest text fixture.
fn ft_manifest(path : String, text : String) -> @graph.ManifestText {
  let repo_path = match @model.RepoPath::parse(path) {
    Ok(p) => p
    Err(_) => abort("facts fixture: invalid manifest path: " + path)
  }
  @graph.ManifestText::make(repo_path, text)
}

///|
/// Build a package graph fixture.
fn ft_graph(
  paths : Array[String],
  manifests : Array[@graph.ManifestText],
) -> @graph.PackageGraph {
  let input = match @graph.GraphInput::make(ft_snapshot(paths), manifests) {
    Ok(value) => value
    Err(_) => abort("facts fixture: invalid graph input")
  }
  @graph.analyze(input)
}

///|
/// Whether `ids` contains `id`.
fn ft_has(ids : Array[String], id : String) -> Bool {
  let mut i = 0
  while i < ids.length() {
    if ids[i] == id {
      return true
    }
    i = i + 1
  }
  false
}

///|
/// Whether any fact record references `id`.
fn ft_facts_reference(facts : @facts.PageFacts, id : String) -> Bool {
  if ft_has(facts.package_evidence_ids, id) {
    return true
  }
  for f in facts.files {
    if ft_has(f.evidence_ids, id) {
      return true
    }
  }
  for s in facts.symbols {
    if ft_has(s.evidence_ids, id) {
      return true
    }
  }
  for d in facts.dependencies {
    if ft_has(d.evidence_ids, id) {
      return true
    }
  }
  for e in facts.entries {
    if ft_has(e.evidence_ids, id) {
      return true
    }
  }
  for c in facts.config_keys {
    if ft_has(c.evidence_ids, id) {
      return true
    }
  }
  for t in facts.tests {
    if ft_has(t.evidence_ids, id) {
      return true
    }
  }
  for c in facts.coverage {
    if ft_has(c.evidence_ids, id) {
      return true
    }
  }
  for e in facts.excerpts {
    if e.evidence_id == id {
      return true
    }
  }
  false
}

///|
test "page facts bind sanitized evidence and extract symbols imports config tests coverage" {
  let items : Array[@context.EvidenceItem] = [
    ft_item(
      "packages/alpha/src/lib.mbt#L10-L30", "packages/alpha/src/lib.mbt", "moonbit",
      10, 30, "import {\n  \"demo/beta\"\n}\n\npub fn demo_add(a : Int32, b : Int32) -> Int32 {\n  a + b\n}\n\npub struct DemoData {\n  value : Int32\n}\n",
    ),
    ft_item(
      "packages/alpha/src/lib_test.mbt#L1-L4", "packages/alpha/src/lib_test.mbt",
      "moonbit", 1, 4, "test \"demo add works\" {\n  let x = 1\n  ()\n}\n",
    ),
    ft_item(
      "packages/alpha/config.toml#L1-L4", "packages/alpha/config.toml", "toml", 1,
      4, "default_mode = \"strict\"\nmax_items = 42\nsecret_redact = true\napi_token = \"sk-abcdefghijklmnop\"\n",
    ),
    ft_item(
      "packages/alpha/src/main.go#L1-L3", "packages/alpha/src/main.go", "go", 1,
      3, "package main\nfunc main() {}\n",
    ),
    ft_item(
      "packages/alpha/secret.pem#L1-L3", "packages/alpha/secret.pem", "text", 1,
      3, "-----BEGIN RSA PRIVATE KEY-----\nMIIBOgIBAAJBAK\n-----END RSA PRIVATE KEY-----\n",
    ),
    ft_coverage_item("coverage#1", "analyzed=12 skipped=1 coverage=92%"),
  ]
  let graph = ft_graph(
    [
      "packages/alpha/moon.pkg", "packages/alpha/src/lib.mbt", "packages/alpha/src/lib_test.mbt",
      "packages/alpha/config.toml", "packages/alpha/src/main.go",
    ],
    [ft_manifest("packages/alpha/moon.pkg", "")],
  )
  let facts = @facts.build_page_facts(
    @facts.PageFactsInput::make(
      "packages/alpha",
      "packages/alpha",
      @document.DocKind::Module,
      "zh",
      items,
      graph,
    ),
  )
  // Sanitization: the private-key item is dropped, the access token redacted.
  assert_true(
    facts.dropped_sensitive_items == 1,
    msg="private key item dropped",
  )
  assert_true(
    !ft_facts_reference(facts, "packages/alpha/secret.pem#L1-L3"),
    msg="dropped item never referenced",
  )
  let mut redacted_seen = false
  for e in facts.excerpts {
    if e.path == "packages/alpha/config.toml" {
      assert_true(
        !e.text.contains("sk-abcdefghijklmnop"),
        msg="token value must be redacted in excerpt",
      )
      assert_true(e.text.contains("[redacted:"), msg=e.text)
      redacted_seen = true
    }
  }
  assert_true(redacted_seen, msg="config excerpt present")
  let mut token_redacted = false
  for c in facts.config_keys {
    if c.key == "api_token" {
      assert_true(
        !c.value.contains("sk-abcdefghijklmnop"),
        msg="token value must be redacted in config fact",
      )
      assert_true(c.value.contains("[redacted:"), msg=c.value)
      token_redacted = true
    }
  }
  assert_true(token_redacted, msg="api_token config fact present")
  // MoonBit symbols and signatures with repository line offsets.
  let mut demo_add : @facts.FactSymbol? = None
  let mut test_sym : @facts.FactSymbol? = None
  for s in facts.symbols {
    if s.name == "demo_add" {
      demo_add = Some(s)
    }
    if s.name == "demo add works" {
      test_sym = Some(s)
    }
  }
  match demo_add {
    Some(s) => {
      assert_true(s.kind == "function", msg=s.kind)
      assert_true(s.signature.contains("pub fn demo_add"), msg=s.signature)
      assert_true(s.start_line == 14, msg=s.start_line.to_string())
      assert_true(s.evidence_ids.length() == 1, msg="symbol evidence bound")
      assert_true(
        s.evidence_ids[0] == "packages/alpha/src/lib.mbt#L10-L30",
        msg="symbol evidence id",
      )
    }
    None => abort("demo_add symbol missing")
  }
  match test_sym {
    Some(s) => assert_true(s.kind == "test", msg=s.kind)
    None => abort("test symbol missing")
  }
  assert_true(facts.tests.length() == 1, msg="one test fact")
  assert_true(facts.tests[0].name == "demo add works", msg=facts.tests[0].name)
  // Import dependency fact with repository line offset.
  let mut import_seen = false
  for d in facts.dependencies {
    if d.specifier == "demo/beta" && d.kind == "import" {
      assert_true(d.line == 11, msg=d.line.to_string())
      assert_true(
        d.evidence_ids[0] == "packages/alpha/src/lib.mbt#L10-L30",
        msg="dependency evidence id",
      )
      import_seen = true
    }
  }
  assert_true(import_seen, msg="import dependency fact present")
  // Config keys/default marker.
  let mut default_seen = false
  let mut max_seen = false
  for c in facts.config_keys {
    if c.key == "default_mode" {
      assert_true(c.is_default, msg="default prefix marks default")
      default_seen = true
    }
    if c.key == "max_items" {
      assert_true(c.value == "42", msg=c.value)
      max_seen = true
    }
  }
  assert_true(default_seen && max_seen, msg="config keys extracted")
  // Coverage fact.
  assert_true(facts.coverage.length() == 1, msg="coverage fact present")
  assert_true(
    facts.coverage[0].evidence_ids[0] == "coverage#1",
    msg="coverage evidence bound",
  )
  // ADR-042/048: Go gained a real symbol parser, so PageFacts reports it as
  // supported with exact bound symbols instead of a capability miss.
  assert_true(
    !ft_has(facts.unsupported_languages, "go"),
    msg="go not an unsupported language",
  )
  assert_true(
    ft_has(facts.supported_languages, "go"),
    msg="go marked supported",
  )
  assert_true(
    !ft_has(facts.warnings, "symbol-extract:unsupported:go"),
    msg="no unsupported warning for go",
  )
  let mut go_main_found = false
  for s in facts.symbols {
    if s.path == "packages/alpha/src/main.go" {
      assert_true(
        s.name == "main" && s.kind == "function",
        msg=s.name + ":" + s.kind,
      )
      assert_true(s.start_line == 2, msg=s.start_line.to_string())
      assert_true(
        s.evidence_ids.length() == 1 &&
        s.evidence_ids[0] == "packages/alpha/src/main.go#L1-L3",
        msg="go symbol evidence bound",
      )
      go_main_found = true
    }
  }
  assert_true(go_main_found, msg="go main symbol extracted")
  // Every fact evidence id exists in the clean evidence set.
  let valid_ids : Array[String] = [
    "packages/alpha/src/lib.mbt#L10-L30", "packages/alpha/src/lib_test.mbt#L1-L4",
    "packages/alpha/config.toml#L1-L4", "packages/alpha/src/main.go#L1-L3", "coverage#1",
  ]
  for c in facts.evidence_coords {
    assert_true(ft_has(valid_ids, c.evidence_id), msg=c.evidence_id)
  }
  for e in facts.excerpts {
    assert_true(ft_has(valid_ids, e.evidence_id), msg=e.evidence_id)
  }
  // Package fact from the graph binds evidence under the package root.
  match facts.package_fact {
    Some(pkg) => {
      assert_true(pkg.root == "packages/alpha", msg=pkg.root)
      assert_true(pkg.evidence_ids.length() > 0, msg="package evidence bound")
    }
    None => abort("package fact missing for graph node packages/alpha")
  }
}

///|
test "unsupported languages degrade to generic facts without symbols" {
  let items : Array[@context.EvidenceItem] = [
    ft_item(
      "tools/app.go#L1-L3", "tools/app.go", "go", 1, 3, "package main\nfunc main() { println(\"hi\") }\n",
    ),
    ft_item(
      "tools/tool.py#L1-L3", "tools/tool.py", "python", 1, 3, "def run_tool():\n    return 1\n",
    ),
    ft_item(
      "tools/native.c#L1-L3", "tools/native.c", "c", 1, 3, "int native_entry(void) { return 0; }\n",
    ),
    ft_item(
      "README.md#L1-L2", "README.md", "markdown", 1, 2, "# Tools\n\nHelper tools.\n",
    ),
  ]
  let graph = ft_graph(
    ["tools/app.go", "tools/tool.py", "tools/native.c", "README.md"],
    [],
  )
  let facts = @facts.build_page_facts(
    @facts.PageFactsInput::make(
      "tools",
      "tools",
      @document.DocKind::Module,
      "zh",
      items,
      graph,
    ),
  )
  // ADR-051 contract upgrade: Go and Python both extract real symbols with
  // exact coordinates; `c` alone remains unsupported (stronger than the old
  // Go-only expectation, no fabricated symbols for c or markdown).
  assert_true(facts.symbols.length() == 2, msg="go main + python run_tool")
  let mut found_go = false
  let mut found_py = false
  for sym in facts.symbols {
    if sym.path == "tools/app.go" &&
      sym.name == "main" &&
      sym.kind == "function" &&
      sym.start_line == 2 &&
      sym.end_line == 2 {
      found_go = true
    }
    if sym.path == "tools/tool.py" &&
      sym.name == "run_tool" &&
      sym.kind == "function" &&
      sym.start_line == 1 &&
      sym.end_line == 2 {
      found_py = true
    }
  }
  assert_true(found_go, msg="go main symbol coordinates")
  assert_true(found_py, msg="python run_tool symbol coordinates")
  assert_true(
    facts.unsupported_languages.length() == 1,
    msg="only c unsupported",
  )
  assert_true(!ft_has(facts.unsupported_languages, "go"), msg="go supported")
  assert_true(
    !ft_has(facts.unsupported_languages, "python"),
    msg="py supported",
  )
  assert_true(ft_has(facts.supported_languages, "go"), msg="go in supported")
  assert_true(
    ft_has(facts.supported_languages, "python"),
    msg="py in supported",
  )
  assert_true(ft_has(facts.unsupported_languages, "c"), msg="c listed")
  assert_true(facts.files.length() == 4, msg="generic file facts still present")
  assert_true(
    !ft_has(facts.unsupported_languages, "markdown"),
    msg="docs are not parser capability misses",
  )
  // Compiled page states only the remaining `c` capability gap honestly and
  // includes both parsed symbols.
  let compiled = match
    @facts.compile_deterministic_page(
      @facts.DeterministicInput::make(facts, "zh"),
    ) {
    Ok(page) => page
    Err(reason) => abort("compile failed: " + reason)
  }
  assert_true(
    compiled.ir_json().contains("符号解析能力缺失：c") &&
    !compiled.ir_json().contains("符号解析能力缺失：c, python"),
    msg=compiled.ir_json(),
  )
  assert_true(
    compiled.ir_json().contains("main") &&
    compiled.ir_json().contains("run_tool"),
    msg="symbol table includes parsed go main and python run_tool",
  )
}

///|
test "page facts and compiled page are byte-identical across repeated builds" {
  let items : Array[@context.EvidenceItem] = [
    ft_item(
      "packages/alpha/src/a.mbt#L1-L3", "packages/alpha/src/a.mbt", "moonbit", 1,
      3, "pub fn alpha(x : Int32) -> Int32 {\n  x\n}\n",
    ),
    ft_item(
      "packages/alpha/README.md#L1-L2", "packages/alpha/README.md", "markdown", 1,
      2, "# Alpha\n\nAlpha module.\n",
    ),
  ]
  let graph = ft_graph(
    ["packages/alpha/src/a.mbt", "packages/alpha/README.md"],
    [],
  )
  let make_facts = fn() {
    @facts.build_page_facts(
      @facts.PageFactsInput::make(
        "packages/alpha",
        "packages/alpha",
        @document.DocKind::Module,
        "en",
        items,
        graph,
      ),
    )
  }
  let first = make_facts()
  let second = make_facts()
  assert_true(first == second, msg="facts repeatable")
  let c1 = match
    @facts.compile_deterministic_page(
      @facts.DeterministicInput::make(first, "en"),
    ) {
    Ok(page) => page
    Err(reason) => abort("compile failed: " + reason)
  }
  let c2 = match
    @facts.compile_deterministic_page(
      @facts.DeterministicInput::make(second, "en"),
    ) {
    Ok(page) => page
    Err(reason) => abort("compile failed: " + reason)
  }
  assert_true(c1.ir_json() == c2.ir_json(), msg="compiled JSON repeatable")
  assert_true(c1.ir() == c2.ir(), msg="compiled PageIr repeatable")
}

///|
test "unsupported doc kinds are rejected without fallback compiler" {
  let items : Array[@context.EvidenceItem] = [
    ft_item(
      "src/a.mbt#L1-L1", "src/a.mbt", "moonbit", 1, 1, "pub fn a() -> Unit { () }\n",
    ),
  ]
  let graph = ft_graph(["src/a.mbt"], [])
  let facts = @facts.build_page_facts(
    @facts.PageFactsInput::make(
      "modules/a",
      "",
      @document.DocKind::Api,
      "en",
      items,
      graph,
    ),
  )
  assert_true(
    !@facts.deterministic_compiler_supports(@document.DocKind::Api),
    msg="api stays on llm path",
  )
  match
    @facts.compile_deterministic_page(
      @facts.DeterministicInput::make(facts, "en"),
    ) {
    Ok(_) => abort("api must not compile deterministically")
    Err(reason) =>
      assert_true(reason.has_prefix("unsupported-doc-kind:"), msg=reason)
  }
}
