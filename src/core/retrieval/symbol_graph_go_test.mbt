// Blackbox L0 tests for the Go symbol/reference subset (ADR-042).

///|
fn go_test_find(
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
fn go_test_expect_symbol(
  symbols : Array[@retrieval.SymbolEntry],
  name : String,
  kind : @retrieval.SymbolKind,
  start_line : Int32,
  end_line : Int32,
  container : String?,
) -> Unit raise {
  match go_test_find(symbols, name, kind) {
    Some(entry) => {
      assert_eq(entry.start_line(), start_line, msg=name + " start_line")
      assert_eq(entry.end_line(), end_line, msg=name + " end_line")
      assert_eq(entry.container(), container, msg=name + " container")
    }
    None => abort("expected Go symbol missing: " + name)
  }
}

///|
test "go functions and methods capture exact line ranges and containers" {
  let lines : Array[String] = [
    "package demo", "", "func TopLevel(x int) int {", "  if x > 0 {", "    return x",
    "  }", "  return -x", "}", "", "func Empty() {}", "", "type Stack[T any] struct {",
    "  items []T", "}", "", "func (s *Stack[T]) Push(v T) {", "  s.items = append(s.items, v)",
    "}", "", "func (s Stack[T]) Len() int { return len(s.items) }", "", "func Map[T any, U any](in []T, f func(T) U) []U {",
    "  out := make([]U, 0)", "  for _, v := range in {", "    out = append(out, f(v))",
    "  }", "  return out", "}", "", "func asmStub(a int) int",
  ]
  let text = join_strings(lines, "\n")
  let graph = @retrieval.build_symbol_graph([
    @retrieval.SymbolFile::make("src/demo.go", "go", text),
  ])
  assert_eq(graph.files_total(), 1)
  assert_eq(graph.files_parsed(), 1)
  assert_eq(graph.parsed_paths(), ["src/demo.go"])
  assert_eq(graph.warnings(), [])
  assert_eq(graph.symbol_count(), 7)
  let symbols = graph.symbols()
  go_test_expect_symbol(
    symbols,
    "TopLevel",
    @retrieval.SymbolKind::Function,
    3,
    8,
    None,
  )
  go_test_expect_symbol(
    symbols,
    "Empty",
    @retrieval.SymbolKind::Function,
    10,
    10,
    None,
  )
  go_test_expect_symbol(
    symbols,
    "Stack",
    @retrieval.SymbolKind::Type,
    12,
    14,
    None,
  )
  go_test_expect_symbol(
    symbols,
    "Push",
    @retrieval.SymbolKind::Function,
    16,
    18,
    Some("Stack"),
  )
  go_test_expect_symbol(
    symbols,
    "Len",
    @retrieval.SymbolKind::Function,
    20,
    20,
    Some("Stack"),
  )
  go_test_expect_symbol(
    symbols,
    "Map",
    @retrieval.SymbolKind::Function,
    22,
    28,
    None,
  )
  go_test_expect_symbol(
    symbols,
    "asmStub",
    @retrieval.SymbolKind::Function,
    30,
    30,
    None,
  )
  for entry in symbols {
    assert_eq(entry.path(), "src/demo.go")
  }
}

///|
test "go types values and grouped declarations are extracted at top level" {
  let lines : Array[String] = [
    "package cfg", "", "type ID int", "type Alias = ID", "type Single struct{ X int }",
    "type (", "    Point struct {", "        X int", "        Y int", "    }", "    Reader interface {",
    "        Read(p []byte) (int, error)", "        Close() error", "    }", "    Pair = map[string]ID",
    ")", "", "var TopVar = 1", "const TopConst = \"v\"", "var (", "    A = 1", "    B = 2",
    ")", "const (", "    C = \"x\"", "    D", ")", "", "func Run() {", "    var localVar = 10",
    "    localOnly := 20", "    const localConst = 3", "    _ = localVar + localOnly + localConst",
    "}",
  ]
  let text = join_strings(lines, "\n")
  let graph = @retrieval.build_symbol_graph([
    @retrieval.SymbolFile::make("cfg.go", "go", text),
  ])
  assert_eq(graph.warnings(), [])
  assert_eq(graph.symbol_count(), 15)
  let symbols = graph.symbols()
  go_test_expect_symbol(symbols, "ID", @retrieval.SymbolKind::Type, 3, 3, None)
  go_test_expect_symbol(
    symbols,
    "Alias",
    @retrieval.SymbolKind::Type,
    4,
    4,
    None,
  )
  go_test_expect_symbol(
    symbols,
    "Single",
    @retrieval.SymbolKind::Type,
    5,
    5,
    None,
  )
  go_test_expect_symbol(
    symbols,
    "Point",
    @retrieval.SymbolKind::Type,
    7,
    10,
    None,
  )
  go_test_expect_symbol(
    symbols,
    "Reader",
    @retrieval.SymbolKind::Type,
    11,
    14,
    None,
  )
  go_test_expect_symbol(
    symbols,
    "Pair",
    @retrieval.SymbolKind::Type,
    15,
    15,
    None,
  )
  go_test_expect_symbol(
    symbols,
    "Read",
    @retrieval.SymbolKind::Function,
    12,
    12,
    Some("Reader"),
  )
  go_test_expect_symbol(
    symbols,
    "Close",
    @retrieval.SymbolKind::Function,
    13,
    13,
    Some("Reader"),
  )
  go_test_expect_symbol(
    symbols,
    "TopVar",
    @retrieval.SymbolKind::Value,
    18,
    18,
    None,
  )
  go_test_expect_symbol(
    symbols,
    "TopConst",
    @retrieval.SymbolKind::Value,
    19,
    19,
    None,
  )
  go_test_expect_symbol(
    symbols,
    "A",
    @retrieval.SymbolKind::Value,
    21,
    21,
    None,
  )
  go_test_expect_symbol(
    symbols,
    "B",
    @retrieval.SymbolKind::Value,
    22,
    22,
    None,
  )
  go_test_expect_symbol(
    symbols,
    "C",
    @retrieval.SymbolKind::Value,
    25,
    25,
    None,
  )
  go_test_expect_symbol(
    symbols,
    "D",
    @retrieval.SymbolKind::Value,
    26,
    26,
    None,
  )
  go_test_expect_symbol(
    symbols,
    "Run",
    @retrieval.SymbolKind::Function,
    29,
    34,
    None,
  )
  for local_name in ["localVar", "localOnly", "localConst"] {
    match go_test_find(symbols, local_name, @retrieval.SymbolKind::Value) {
      Some(_) =>
        abort("local binding must not be a package Value: " + local_name)
      None => ()
    }
  }
}

///|
test "go comments and multiline raw strings do not create symbols" {
  let lines : Array[String] = [
    "package s", "", "// func fakeLine() {}", "/*", "func fakeBlock() {", "  type Ghost struct {",
    "}", "*/", "var raw = `func fakeRaw() {", "// not a comment { }", "type FakeType struct {",
    "  }", "still raw string", "`", "// trailing comment after raw string", "var s = \"func fakeStr() { // }\"",
    "var r = '{'", "var sl = '/'", "", "func RealFunc() {", "  x := `{ not closed`",
    "  _ = x", "}", "", "type RealType struct {", "  S string", "}",
  ]
  let text = join_strings(lines, "\n")
  let (symbols, edges, warnings) = @retrieval.extract_symbols(
    "src/mask.go", "go", text,
  )
  assert_eq(edges.length(), 0)
  assert_eq(warnings, [])
  assert_eq(symbols.length(), 6)
  go_test_expect_symbol(
    symbols,
    "raw",
    @retrieval.SymbolKind::Value,
    9,
    9,
    None,
  )
  go_test_expect_symbol(
    symbols,
    "s",
    @retrieval.SymbolKind::Value,
    16,
    16,
    None,
  )
  go_test_expect_symbol(
    symbols,
    "r",
    @retrieval.SymbolKind::Value,
    17,
    17,
    None,
  )
  go_test_expect_symbol(
    symbols,
    "sl",
    @retrieval.SymbolKind::Value,
    18,
    18,
    None,
  )
  go_test_expect_symbol(
    symbols,
    "RealFunc",
    @retrieval.SymbolKind::Function,
    20,
    23,
    None,
  )
  go_test_expect_symbol(
    symbols,
    "RealType",
    @retrieval.SymbolKind::Type,
    25,
    27,
    None,
  )
  let fake_names : Array[String] = [
    "fakeLine", "fakeBlock", "Ghost", "fakeRaw", "FakeType", "fakeStr",
  ]
  for entry in symbols {
    for fake in fake_names {
      assert_true(
        entry.name() != fake,
        msg="masked fake symbol leaked: " + fake,
      )
    }
  }
}

///|
test "go imports resolve internal package suffixes and leave external unresolved" {
  let main_lines : Array[String] = [
    "package main", "", "import \"fmt\"", "import alias \"example.com/mod/internal/util\"",
    "import . \"example.com/dot/pkg\"", "import _ \"example.com/blank/init\"", "import (",
    "    \"strings\"", "    subpkg \"example.com/mod/pkg/sub\"", "    \"github.com/gin-gonic/gin\"",
    ")", "", "func main() {}",
  ]
  let main_text = join_strings(main_lines, "\n")
  let files : Array[@retrieval.SymbolFile] = [
    @retrieval.SymbolFile::make("internal/util/u.go", "go", "package util\n"),
    @retrieval.SymbolFile::make("pkg/sub/a.go", "go", "package sub\n"),
    @retrieval.SymbolFile::make("cmd/app/main.go", "go", main_text),
  ]
  let graph = @retrieval.build_symbol_graph(files)
  assert_eq(graph.files_total(), 3)
  assert_eq(graph.files_parsed(), 3)
  assert_eq(graph.reference_edge_count(), 2)
  assert_eq(graph.unresolved_import_count(), 5)
  assert_eq(graph.warnings(), ["symbol-extract:unresolved-imports:5"])
  let edges = graph.reference_edges()
  assert_eq(edges[0].from_path(), "cmd/app/main.go")
  assert_eq(edges[0].specifier(), "example.com/mod/internal/util")
  assert_eq(edges[0].to_path(), Some("internal/util"))
  assert_eq(edges[0].kind(), @retrieval.ReferenceEdgeKind::Import)
  assert_eq(edges[0].line(), 4)
  assert_eq(edges[1].specifier(), "example.com/mod/pkg/sub")
  assert_eq(edges[1].to_path(), Some("pkg/sub"))
  assert_eq(edges[1].line(), 9)
  let unresolved = graph.unresolved_imports()
  let expected_unresolved : Array[(Int32, String)] = [
    (3, "fmt"),
    (5, "example.com/dot/pkg"),
    (6, "example.com/blank/init"),
    (8, "strings"),
    (10, "github.com/gin-gonic/gin"),
  ]
  assert_eq(unresolved.length(), expected_unresolved.length())
  for i in 0..<unresolved.length() {
    assert_eq(unresolved[i].from_path(), "cmd/app/main.go")
    assert_eq(unresolved[i].line(), expected_unresolved[i].0)
    assert_eq(unresolved[i].specifier(), expected_unresolved[i].1)
    assert_eq(unresolved[i].kind(), @retrieval.ReferenceEdgeKind::Import)
    assert_eq(unresolved[i].to_path(), None)
  }
  // Single-file extract_symbols returns all directives in `edges` and counts
  // unresolved ones in the warning tag, matching MoonBit/JS semantics.
  let (symbols, all_edges, warnings) = @retrieval.extract_symbols(
    "cmd/app/main.go", "go", main_text,
  )
  assert_eq(symbols.length(), 1)
  assert_eq(all_edges.length(), 7)
  assert_eq(warnings, ["symbol-extract:unresolved-imports:7"])
}

///|
test "go language tags are parsed without unsupported warnings" {
  let (go_symbols, go_edges, go_warnings) = @retrieval.extract_symbols(
    "src/a.go", "Go", "package a\nfunc A() {}\n",
  )
  assert_eq(go_symbols.length(), 1)
  assert_eq(go_edges.length(), 0)
  assert_eq(go_warnings, [])
  let graph = @retrieval.build_symbol_graph([
    @retrieval.SymbolFile::make("src/a.go", "Go", "package a\nfunc A() {}\n"),
    @retrieval.SymbolFile::make(
      "src/b.mbt", "moonbit", "pub fn b() -> Unit {\n}\n",
    ),
    @retrieval.SymbolFile::make("README.md", "markdown", "# Title\n"),
  ])
  assert_eq(graph.files_total(), 3)
  assert_eq(graph.files_parsed(), 2)
  assert_eq(graph.parsed_paths(), ["src/a.go", "src/b.mbt"])
  assert_eq(graph.warnings(), ["symbol-extract:unsupported:markdown"])
}

///|
test "go symbol graph is deterministic across shuffled and repeated builds" {
  let files : Array[@retrieval.SymbolFile] = [
    @retrieval.SymbolFile::make(
      "pkg/b/b.go", "go", "package b\nimport \"example.com/mod/pkg/a\"\n\ntype B struct {\n  X int\n}\n\nfunc (b *B) Run() {}\n",
    ),
    @retrieval.SymbolFile::make(
      "pkg/a/a.go", "go", "package a\n\nconst Version = \"1\"\n\nfunc A() int { return 1 }\n",
    ),
    @retrieval.SymbolFile::make(
      "cmd/main.go", "go", "package main\nimport (\n  \"fmt\"\n  \"example.com/mod/pkg/a\"\n)\n\nfunc main() {\n  fmt.Println(a.A())\n}\n",
    ),
  ]
  let first = @retrieval.build_symbol_graph(files)
  let second = @retrieval.build_symbol_graph(files)
  assert_true(first == second, msg="repeated Go builds must be equal")
  let reversed : Array[@retrieval.SymbolFile] = []
  let mut i = files.length() - 1
  while i >= 0 {
    reversed.push(files[i])
    i = i - 1
  }
  assert_true(
    first == @retrieval.build_symbol_graph(reversed),
    msg="reversing input files must not change Go symbol graph",
  )
  let rotated : Array[@retrieval.SymbolFile] = [files[1], files[2], files[0]]
  assert_true(first == @retrieval.build_symbol_graph(rotated))
  assert_eq(first.files_parsed(), 3)
  assert_eq(first.reference_edge_count(), 2)
  assert_eq(first.unresolved_import_count(), 1)
  assert_eq(first.warnings(), ["symbol-extract:unresolved-imports:1"])
}

///|
test "go symbol graph can be rebuilt from go chunks" {
  let policy = @retrieval.ChunkPolicy::default()
  let input_a = match
    @retrieval.ChunkInput::make(
      fixture_path("src/a.go"),
      "go",
      @model.FileKind::Source,
      "h1",
      "package a\n\ntype S struct {\n  X int\n}\n\nfunc (s *S) Get() int {\n  return s.X\n}\n",
    ) {
    Ok(value) => value
    Err(e) => abort("go chunk input rejected: " + e.message())
  }
  let input_b = match
    @retrieval.ChunkInput::make(
      fixture_path("src/b.go"),
      "go",
      @model.FileKind::Source,
      "h2",
      "package b\n\nfunc B() int {\n  return 2\n}\n",
    ) {
    Ok(value) => value
    Err(e) => abort("go chunk input rejected: " + e.message())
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
  assert_eq(graph.parsed_paths(), ["src/a.go", "src/b.go"])
  assert_eq(graph.warnings(), [])
  let symbols = graph.symbols()
  go_test_expect_symbol(symbols, "S", @retrieval.SymbolKind::Type, 3, 5, None)
  go_test_expect_symbol(
    symbols,
    "Get",
    @retrieval.SymbolKind::Function,
    7,
    9,
    Some("S"),
  )
  go_test_expect_symbol(
    symbols,
    "B",
    @retrieval.SymbolKind::Function,
    3,
    5,
    None,
  )
}
