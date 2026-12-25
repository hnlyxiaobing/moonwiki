// Blackbox L0 tests for the ADR-014 symbol/reference graph extractor.

///|
fn sg_test_find(
  symbols : Array[@retrieval.SymbolEntry],
  name : String,
  kind : @retrieval.SymbolKind,
) -> @retrieval.SymbolEntry? {
  for entry in symbols {
    if entry.name() == name && entry.kind() == kind {
      return Some(entry)
    }
  }
  None
}

///|
fn sg_test_contains(items : Array[String], needle : String) -> Bool {
  for item in items {
    if item == needle {
      return true
    }
  }
  false
}

///|
test "moonbit symbols capture functions types values impl test and multiline imports" {
  let lines : Array[String] = [
    "import {", "  \"sample/app/src/core/model\" @model,", "  \"moonbitlang/core/list\" @list",
    "}", "", "pub(all) fn alpha(x : Int) -> Int {", "  x", "}", "", "pub fn beta() -> Unit {",
    "  ()", "}", "", "priv fn gamma() -> Unit {", "  ()", "}", "", "fn delta() -> Unit {",
    "  ()", "}", "", "pub(all) struct Point {", "  x : Int", "}", "", "pub enum Color {",
    "  Red", "}", "", "pub(all) type Alias = Int", "", "pub(all) let top_value : Int = 1",
    "", "impl Point {", "  pub fn norm(self : Point) -> Int {", "    self.x", "  }",
    "  fn helper(self : Point) -> Int {", "    self.x", "  }", "}", "", "test \"alpha works\" {",
    "  let y = 1", "  ()", "}",
  ]
  let text = join_strings(lines, "\n")
  let files : Array[@retrieval.SymbolFile] = [
    @retrieval.SymbolFile::make("src/core/model/a.mbt", "moonbit", text),
  ]
  let graph = @retrieval.build_symbol_graph(files)
  assert_eq(graph.files_total(), 1)
  assert_eq(graph.files_parsed(), 1)
  assert_eq(graph.parsed_paths().length(), 1)
  assert_eq(graph.parsed_paths()[0], "src/core/model/a.mbt")
  assert_eq(graph.symbol_count(), 12)
  let symbols = graph.symbols()
  match sg_test_find(symbols, "alpha", @retrieval.SymbolKind::Function) {
    Some(entry) => {
      assert_eq(entry.start_line(), 6)
      assert_eq(entry.end_line(), 9)
      match entry.container() {
        None => ()
        Some(_) => abort("top-level alpha must not have a container")
      }
      assert_eq(entry.path(), "src/core/model/a.mbt")
    }
    None => abort("alpha symbol missing")
  }
  match sg_test_find(symbols, "beta", @retrieval.SymbolKind::Function) {
    Some(entry) => {
      assert_eq(entry.start_line(), 10)
      assert_eq(entry.end_line(), 13)
    }
    None => abort("beta symbol missing")
  }
  match sg_test_find(symbols, "gamma", @retrieval.SymbolKind::Function) {
    Some(entry) => assert_eq(entry.start_line(), 14)
    None => abort("gamma symbol missing")
  }
  match sg_test_find(symbols, "delta", @retrieval.SymbolKind::Function) {
    Some(entry) => assert_eq(entry.start_line(), 18)
    None => abort("delta symbol missing")
  }
  match sg_test_find(symbols, "Point", @retrieval.SymbolKind::Type) {
    Some(entry) => {
      assert_eq(entry.start_line(), 22)
      assert_eq(entry.end_line(), 25)
    }
    None => abort("Point struct symbol missing")
  }
  match sg_test_find(symbols, "Color", @retrieval.SymbolKind::Type) {
    Some(entry) => assert_eq(entry.start_line(), 26)
    None => abort("Color enum symbol missing")
  }
  match sg_test_find(symbols, "Alias", @retrieval.SymbolKind::Type) {
    Some(entry) => assert_eq(entry.start_line(), 30)
    None => abort("Alias type symbol missing")
  }
  match sg_test_find(symbols, "top_value", @retrieval.SymbolKind::Value) {
    Some(entry) => assert_eq(entry.start_line(), 32)
    None => abort("top_value symbol missing")
  }
  match sg_test_find(symbols, "Point", @retrieval.SymbolKind::Impl) {
    Some(entry) => assert_eq(entry.start_line(), 34)
    None => abort("impl Point symbol missing")
  }
  match sg_test_find(symbols, "norm", @retrieval.SymbolKind::Function) {
    Some(entry) => {
      assert_eq(entry.start_line(), 35)
      assert_eq(entry.end_line(), 37)
      match entry.container() {
        Some(name) => assert_eq(name, "Point")
        None => abort("impl method must have a container")
      }
    }
    None => abort("norm symbol missing")
  }
  match sg_test_find(symbols, "helper", @retrieval.SymbolKind::Function) {
    Some(entry) => {
      assert_eq(entry.start_line(), 38)
      assert_eq(entry.end_line(), 42)
      match entry.container() {
        Some(name) => assert_eq(name, "Point")
        None => abort("impl method must have a container")
      }
    }
    None => abort("helper symbol missing")
  }
  match sg_test_find(symbols, "alpha works", @retrieval.SymbolKind::Test) {
    Some(entry) => {
      assert_eq(entry.start_line(), 43)
      assert_eq(entry.end_line(), 46)
    }
    None => abort("test symbol missing")
  }
  assert_eq(graph.reference_edge_count(), 1)
  assert_eq(graph.unresolved_import_count(), 1)
  let edges = graph.reference_edges()
  assert_eq(edges[0].from_path(), "src/core/model/a.mbt")
  assert_eq(edges[0].specifier(), "sample/app/src/core/model")
  match edges[0].to_path() {
    Some(target) => assert_eq(target, "src/core/model")
    None => abort("resolved import lost its target")
  }
  assert_eq(edges[0].kind().to_string(), "import")
  assert_eq(edges[0].line(), 2)
  assert_eq(graph.warnings(), ["symbol-extract:unresolved-imports:1"])
  let unresolved = graph.unresolved_imports()
  assert_eq(unresolved[0].specifier(), "moonbitlang/core/list")
  match unresolved[0].to_path() {
    None => ()
    Some(_) => abort("unresolved import must not fabricate to_path")
  }
}

///|
test "typescript symbols capture declarations methods containers and local exclusion" {
  let lines : Array[String] = [
    "import { helper } from \"./util\"", "const loaded = require(\"./lib\")", "",
    "export function run(input: number): number {", "  const localOnly = input + 1",
    "  return helper(localOnly)", "}", "", "export class Service {", "  constructor() {",
    "    this.value = 1", "  }", "  greet(name: string): string {", "    const inner = name",
    "    return inner", "  }", "}", "", "export const VERSION = \"1\"", "let counter = 0",
    "var legacy = true", "export interface Shape {", "  area: number", "}", "export type Id = string",
    "export enum Color {", "  Red", "}", "import {", "  multi", "} from \"./multi\"",
    "import missing from \"some-package\"",
  ]
  let text = join_strings(lines, "\n")
  let known : Array[String] = [
    "src/web/util.ts", "src/web/lib.js", "src/web/multi.ts",
  ]
  let (symbols, edges, warnings) = @retrieval.extract_symbols(
    "src/web/app.ts",
    "TypeScript",
    text,
    known_paths=known,
  )
  assert_eq(symbols.length(), 11)
  assert_eq(edges.length(), 4)
  assert_eq(warnings.length(), 1)
  assert_eq(warnings[0], "symbol-extract:unresolved-imports:1")
  match sg_test_find(symbols, "run", @retrieval.SymbolKind::Function) {
    Some(entry) => {
      assert_eq(entry.start_line(), 4)
      assert_eq(entry.end_line(), 8)
      match entry.container() {
        None => ()
        Some(_) => abort("run is top-level")
      }
    }
    None => abort("run symbol missing")
  }
  match sg_test_find(symbols, "localOnly", @retrieval.SymbolKind::Value) {
    Some(_) => abort("function-local const must not be a top-level symbol")
    None => ()
  }
  match sg_test_find(symbols, "loaded", @retrieval.SymbolKind::Value) {
    Some(entry) => assert_eq(entry.start_line(), 2)
    None => abort("loaded symbol missing")
  }
  match sg_test_find(symbols, "Service", @retrieval.SymbolKind::Type) {
    Some(entry) => {
      assert_eq(entry.start_line(), 9)
      assert_eq(entry.end_line(), 18)
    }
    None => abort("Service class symbol missing")
  }
  match sg_test_find(symbols, "constructor", @retrieval.SymbolKind::Function) {
    Some(entry) => {
      assert_eq(entry.start_line(), 10)
      match entry.container() {
        Some(name) => assert_eq(name, "Service")
        None => abort("constructor must be in Service")
      }
    }
    None => abort("constructor symbol missing")
  }
  match sg_test_find(symbols, "greet", @retrieval.SymbolKind::Function) {
    Some(entry) => {
      assert_eq(entry.start_line(), 13)
      assert_eq(entry.end_line(), 18)
      match entry.container() {
        Some(name) => assert_eq(name, "Service")
        None => abort("greet must be in Service")
      }
    }
    None => abort("greet symbol missing")
  }
  match sg_test_find(symbols, "VERSION", @retrieval.SymbolKind::Value) {
    Some(entry) => assert_eq(entry.start_line(), 19)
    None => abort("VERSION symbol missing")
  }
  match sg_test_find(symbols, "counter", @retrieval.SymbolKind::Value) {
    Some(entry) => assert_eq(entry.start_line(), 20)
    None => abort("counter symbol missing")
  }
  match sg_test_find(symbols, "legacy", @retrieval.SymbolKind::Value) {
    Some(entry) => assert_eq(entry.start_line(), 21)
    None => abort("legacy symbol missing")
  }
  match sg_test_find(symbols, "Shape", @retrieval.SymbolKind::Type) {
    Some(entry) => assert_eq(entry.start_line(), 22)
    None => abort("Shape symbol missing")
  }
  match sg_test_find(symbols, "Id", @retrieval.SymbolKind::Type) {
    Some(entry) => assert_eq(entry.start_line(), 25)
    None => abort("Id symbol missing")
  }
  match sg_test_find(symbols, "Color", @retrieval.SymbolKind::Type) {
    Some(entry) => assert_eq(entry.start_line(), 26)
    None => abort("Color symbol missing")
  }
  let resolved_specs : Array[String] = []
  for edge in edges {
    match edge.to_path() {
      Some(target) => {
        resolved_specs.push(edge.specifier() + "->" + target)
        if edge.specifier() == "./lib" {
          assert_eq(edge.kind().to_string(), "require")
        }
      }
      None => assert_eq(edge.specifier(), "some-package")
    }
  }
  assert_true(
    sg_test_contains(resolved_specs, "./util->src/web/util.ts"),
    msg="util import resolved",
  )
  assert_true(
    sg_test_contains(resolved_specs, "./lib->src/web/lib.js"),
    msg="require resolved",
  )
  assert_true(
    sg_test_contains(resolved_specs, "./multi->src/web/multi.ts"),
    msg="multiline import resolved",
  )
}

///|
test "symbol graph partitions resolved edges and reports unresolved imports" {
  let files : Array[@retrieval.SymbolFile] = [
    @retrieval.SymbolFile::make(
      "core/a.mbt", "moonbit", "pub fn core_a() -> Unit {\n  ()\n}",
    ),
    @retrieval.SymbolFile::make(
      "left/core/b.mbt", "moonbit", "pub fn left_b() -> Unit {\n  ()\n}",
    ),
    @retrieval.SymbolFile::make(
      "left/core/sub/c.mbt", "moonbit", "pub fn sub_c() -> Unit {\n  ()\n}",
    ),
    @retrieval.SymbolFile::make(
      "src/main.mbt", "moonbit", "import { \"mymod/left/core/sub\" @sub, \"mymod/left/core\" @core, \"mymod/missing\" @none }\npub fn main() -> Unit {\n  ()\n}",
    ),
  ]
  let graph = @retrieval.build_symbol_graph(files)
  assert_eq(graph.files_parsed(), 4)
  assert_eq(graph.reference_edge_count(), 1)
  assert_eq(graph.unresolved_import_count(), 2)
  assert_eq(graph.warnings(), ["symbol-extract:unresolved-imports:2"])
  let edges = graph.reference_edges()
  assert_eq(edges[0].specifier(), "mymod/left/core/sub")
  match edges[0].to_path() {
    Some(target) => assert_eq(target, "left/core/sub")
    None => abort("unique suffix directory must resolve")
  }
  let unresolved = graph.unresolved_imports()
  assert_eq(unresolved[0].specifier(), "mymod/left/core")
  assert_eq(unresolved[1].specifier(), "mymod/missing")
  for edge in unresolved {
    match edge.to_path() {
      None => ()
      Some(_) => abort("ambiguous or missing import must stay unresolved")
    }
  }
  // Deterministic ordering regardless of input order.
  let reversed : Array[@retrieval.SymbolFile] = []
  let mut i = files.length() - 1
  while i >= 0 {
    reversed.push(files[i])
    i = i - 1
  }
  assert_true(
    graph == @retrieval.build_symbol_graph(reversed),
    msg="graph must not depend on input order",
  )
}

///|
test "unsupported languages and empty files degrade with fixed warnings" {
  let (symbols, edges, warnings) = @retrieval.extract_symbols(
    "docs/a.md", "Markdown", "# Title\n\n```mbt\npub fn fake() {}\n```",
  )
  assert_eq(symbols.length(), 0)
  assert_eq(edges.length(), 0)
  assert_eq(warnings, ["symbol-extract:unsupported:markdown"])
  let (_, _, empty_lang_warnings) = @retrieval.extract_symbols("x", "", "text")
  assert_eq(empty_lang_warnings, ["symbol-extract:unsupported:unknown"])
  let graph = @retrieval.build_symbol_graph([
    @retrieval.SymbolFile::make("src/empty.mbt", "moonbit", ""),
    @retrieval.SymbolFile::make("README.md", "markdown", "plain"),
  ])
  assert_eq(graph.files_total(), 2)
  assert_eq(graph.files_parsed(), 1)
  assert_eq(graph.symbol_count(), 0)
  assert_eq(graph.reference_edge_count(), 0)
  assert_eq(graph.unresolved_import_count(), 0)
  assert_eq(graph.warnings(), ["symbol-extract:unsupported:markdown"])
}

///|
test "declarations in comments and strings are ignored" {
  let js_text = "// export function fake() {}\n/* export class Ghost {\n  ghost() {}\n} */\nconst text = \"function notDecl() {\"\nexport function real() {}\nconst fake2 = 'class AlsoFake {'"
  let (js_symbols, _, js_warnings) = @retrieval.extract_symbols(
    "src/comment.ts", "typescript", js_text,
  )
  assert_eq(js_warnings.length(), 0)
  assert_eq(js_symbols.length(), 3)
  match sg_test_find(js_symbols, "real", @retrieval.SymbolKind::Function) {
    Some(_) => ()
    None => abort("real function missing")
  }
  match sg_test_find(js_symbols, "notDecl", @retrieval.SymbolKind::Function) {
    Some(_) => abort("declaration inside string must be ignored")
    None => ()
  }
  match sg_test_find(js_symbols, "fake", @retrieval.SymbolKind::Function) {
    Some(_) => abort("declaration inside line comment must be ignored")
    None => ()
  }
  match sg_test_find(js_symbols, "Ghost", @retrieval.SymbolKind::Type) {
    Some(_) => abort("declaration inside block comment must be ignored")
    None => ()
  }
  let mb_text = "///| pub fn fake() {}\n/// pub fn doc_only() {}\npub fn real() {}\n/* pub struct Ghost */"
  let (mb_symbols, _, _) = @retrieval.extract_symbols(
    "src/comment.mbt", "moonbit", mb_text,
  )
  assert_eq(mb_symbols.length(), 1)
  match sg_test_find(mb_symbols, "real", @retrieval.SymbolKind::Function) {
    Some(entry) => {
      assert_eq(entry.start_line(), 3)
      assert_eq(entry.end_line(), 4)
    }
    None => abort("real moonbit function missing")
  }
}

///|
test "symbol graph is deterministic across repeated runs" {
  let files : Array[@retrieval.SymbolFile] = [
    @retrieval.SymbolFile::make(
      "src/b.ts", "ts", "import { a } from \"./a\"\nexport function b() {\n  return a()\n}\n",
    ),
    @retrieval.SymbolFile::make(
      "src/a.ts", "js", "export const a = 1\nexport function z() {}\n",
    ),
    @retrieval.SymbolFile::make("README.md", "markdown", "# Hi"),
  ]
  let first = @retrieval.build_symbol_graph(files)
  let second = @retrieval.build_symbol_graph(files)
  assert_true(first == second, msg="same input must yield equal graphs")
  assert_eq(first.reference_edge_count(), 1)
  let edges = first.reference_edges()
  assert_eq(edges[0].specifier(), "./a")
  match edges[0].to_path() {
    Some(target) => assert_eq(target, "src/a.ts")
    None => abort("relative TS import must resolve to src/a.ts")
  }
  assert_eq(first.warnings(), ["symbol-extract:unsupported:markdown"])
}

///|
test "symbol graph can be rebuilt from chunks by path" {
  let policy = @retrieval.ChunkPolicy::default()
  let input_a = match
    @retrieval.ChunkInput::make(
      fixture_path("src/a.mbt"),
      "moonbit",
      @model.FileKind::Source,
      "h",
      "pub fn alpha() -> Unit {\n  ()\n}\n",
    ) {
    Ok(value) => value
    Err(e) => abort("chunk input rejected: " + e.message())
  }
  let input_b = match
    @retrieval.ChunkInput::make(
      fixture_path("src/b.mbt"),
      "moonbit",
      @model.FileKind::Source,
      "h",
      "import { \"sample/app/src\" @a }\n\npub fn beta() -> Unit {\n  ()\n}\n",
    ) {
    Ok(value) => value
    Err(e) => abort("chunk input rejected: " + e.message())
  }
  let chunks : Array[@retrieval.Chunk] = []
  match @retrieval.chunk_file(input_a, policy) {
    Ok(value) =>
      for chunk in value {
        chunks.push(chunk)
      }
    Err(e) => abort("chunk a failed: " + e.message())
  }
  match @retrieval.chunk_file(input_b, policy) {
    Ok(value) =>
      for chunk in value {
        chunks.push(chunk)
      }
    Err(e) => abort("chunk b failed: " + e.message())
  }
  let graph = @retrieval.build_symbol_graph_from_chunks(chunks)
  assert_eq(graph.files_parsed(), 2)
  assert_eq(graph.symbol_count(), 2)
  assert_eq(graph.reference_edge_count(), 1)
  assert_eq(graph.unresolved_import_count(), 0)
  let edges = graph.reference_edges()
  assert_eq(edges[0].from_path(), "src/b.mbt")
  match edges[0].to_path() {
    Some(target) => assert_eq(target, "src")
    None => abort("directory import must resolve")
  }
}

///|
test "symbol graph resolves hundreds of files with shared path index" {
  let files : Array[@retrieval.SymbolFile] = []
  let n = 600
  let mut i = 0
  while i < n {
    let target = (i + 1) % n
    files.push(
      @retrieval.SymbolFile::make(
        "pkg" + i.to_string() + "/a.mbt",
        "moonbit",
        "import {\n  \"pkg" +
        target.to_string() +
        "/a.mbt\"\n}\n\npub fn f" +
        i.to_string() +
        "() -> Int { " +
        i.to_string() +
        " }\n",
      ),
    )
    i += 1
  }
  let graph = @retrieval.build_symbol_graph(files)
  assert_eq(graph.files_parsed(), n)
  assert_true(graph.symbol_count() >= n, msg="one function per file")
  assert_eq(graph.reference_edge_count(), n)
  assert_eq(graph.unresolved_import_count(), 0)
}

///|
test "extra empty supported files are parsed as empty symbol sets" {
  let chunks : Array[@retrieval.Chunk] = []
  let extras = [
    @retrieval.SymbolFile::make("pkg/empty.py", "python", ""),
    @retrieval.SymbolFile::make("pkg/empty.vue", "vue", ""),
  ]
  let graph = @retrieval.build_symbol_graph_from_chunks_with_extra_files(
    chunks, extras,
  )
  assert_eq(graph.files_total(), 2)
  assert_eq(graph.files_parsed(), 2)
  assert_eq(graph.symbol_count(), 0)
  assert_eq(graph.reference_edge_count(), 0)
  assert_eq(graph.parsed_paths(), ["pkg/empty.py", "pkg/empty.vue"])
}
