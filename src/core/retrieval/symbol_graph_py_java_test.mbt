// Blackbox L0 tests for the Python and Java symbol/reference subsets (ADR-051).

///|
fn pj_join(lines : Array[String]) -> String {
  let mut out = ""
  let mut first = true
  for line in lines {
    if !first {
      out = out + "\n"
    }
    first = false
    out = out + line
  }
  out
}

///|
fn pj_find_symbol(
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
fn pj_expect_symbol(
  symbols : Array[@retrieval.SymbolEntry],
  name : String,
  kind : @retrieval.SymbolKind,
  start_line : Int32,
  end_line : Int32,
  container : String?,
) -> Unit raise {
  match pj_find_symbol(symbols, name, kind) {
    Some(entry) => {
      assert_eq(entry.start_line(), start_line, msg=name + " start_line")
      assert_eq(entry.end_line(), end_line, msg=name + " end_line")
      assert_eq(entry.container(), container, msg=name + " container")
    }
    None => abort("expected symbol missing: " + name)
  }
}

///|
fn pj_has_name(symbols : Array[@retrieval.SymbolEntry], name : String) -> Bool {
  for entry in symbols {
    if entry.name() == name {
      return true
    }
  }
  false
}

///|
fn pj_edge_by_spec(
  edges : Array[@retrieval.ReferenceEdge],
  spec : String,
) -> @retrieval.ReferenceEdge? {
  for edge in edges {
    if edge.specifier() == spec {
      return Some(edge)
    }
  }
  None
}

///|
fn pj_expect_edge(
  edges : Array[@retrieval.ReferenceEdge],
  spec : String,
  target : String?,
) -> Unit raise {
  match pj_edge_by_spec(edges, spec) {
    Some(edge) => assert_eq(edge.to_path(), target, msg="specifier " + spec)
    None => abort("expected edge missing: " + spec)
  }
}

///|
test "python symbols track indentation containers values and exact end lines" {
  let lines = [
    "import os, sys as system", "from pkg.sub import thing", "from . import sibling",
    "from ..util import helper", "VALUE = 42", "typed: int = 7", "class Outer:",
    "    \"\"\"docstring def fake(): pass\"\"\"", "    def __init__(self):", "        self.x = 1",
    "    async def run(self):", "        text = \"class Fake: pass\"", "        # def commented(): pass",
    "        return text", "    class Inner:", "        def deep(self):", "            return 1",
    "class Child(Outer):", "    def inner(self):", "        def local_fn():", "            return 0",
    "        return local_fn()",
  ]
  let text = pj_join(lines) + "\n"
  let graph = @retrieval.build_symbol_graph([
    @retrieval.SymbolFile::make("pkg/mod.py", "python", text),
  ])
  assert_eq(graph.files_parsed(), 1)
  assert_eq(graph.symbols().length(), 10)
  let s = graph.symbols()
  pj_expect_symbol(s, "VALUE", @retrieval.SymbolKind::Value, 5, 5, None)
  pj_expect_symbol(s, "typed", @retrieval.SymbolKind::Value, 6, 6, None)
  pj_expect_symbol(s, "Outer", @retrieval.SymbolKind::Type, 7, 17, None)
  pj_expect_symbol(
    s,
    "__init__",
    @retrieval.SymbolKind::Function,
    9,
    10,
    Some("Outer"),
  )
  pj_expect_symbol(
    s,
    "run",
    @retrieval.SymbolKind::Function,
    11,
    14,
    Some("Outer"),
  )
  pj_expect_symbol(
    s,
    "Inner",
    @retrieval.SymbolKind::Type,
    15,
    17,
    Some("Outer"),
  )
  pj_expect_symbol(
    s,
    "deep",
    @retrieval.SymbolKind::Function,
    16,
    17,
    Some("Inner"),
  )
  pj_expect_symbol(s, "Child", @retrieval.SymbolKind::Type, 18, 22, None)
  pj_expect_symbol(
    s,
    "inner",
    @retrieval.SymbolKind::Function,
    19,
    22,
    Some("Child"),
  )
  pj_expect_symbol(s, "local_fn", @retrieval.SymbolKind::Function, 20, 22, None)
  assert_true(!pj_has_name(s, "fake"))
  assert_true(!pj_has_name(s, "Fake"))
  assert_true(!pj_has_name(s, "commented"))
}

///|
test "python masks triple strings comments and handles crlf and case-insensitive label" {
  let text = "# def top_fake():\n'''\nclass DocFake:\n    def m(self): pass\n'''\r\n" +
    "x = 'class StrFake'\r\n" +
    "def real():\r\n    s = \"def inner_fake(): pass\"\r\n    return s\r\n"
  let (symbols, _, warnings) = @retrieval.extract_symbols(
    "a.py", "Python", text,
  )
  assert_eq(warnings, [])
  assert_eq(symbols.length(), 2)
  pj_expect_symbol(symbols, "x", @retrieval.SymbolKind::Value, 6, 6, None)
  pj_expect_symbol(symbols, "real", @retrieval.SymbolKind::Function, 7, 9, None)
  assert_true(!pj_has_name(symbols, "top_fake"))
  assert_true(!pj_has_name(symbols, "DocFake"))
  assert_true(!pj_has_name(symbols, "m"))
  assert_true(!pj_has_name(symbols, "StrFake"))
  assert_true(!pj_has_name(symbols, "inner_fake"))
}

///|
test "python imports resolve relative init package suffix and never fabricate ambiguous targets" {
  let paths = [
    "src/acme/__init__.py", "src/acme/main.py", "src/acme/util.py", "src/acme/pkg/__init__.py",
    "src/acme/pkg/sub.py", "src/acme/pkg/sibling.py", "other/acme/util.py",
  ]
  // 1) `from .pkg import sub` resolves package `sub`? No: `.pkg` -> `src/acme/pkg`
  //    -> `src/acme/pkg/__init__.py`.
  let (s1, e1, _) = @retrieval.extract_symbols(
    "src/acme/main.py",
    "python",
    "from .pkg import sub\nimport acme.missing, os.path as osp\nfrom . import pkg\nfrom ...far import x\n",
    known_paths=paths,
  )
  assert_eq(s1.length(), 0)
  // `.pkg` -> `src/acme/pkg/__init__.py`
  pj_expect_edge(e1, ".pkg", Some("src/acme/pkg/__init__.py"))
  // `acme.missing` unresolved; `os.path` unresolved
  pj_expect_edge(e1, "acme.missing", None)
  pj_expect_edge(e1, "os.path", None)
  // `from . import pkg` emits `.pkg` too; add a distinct name check below.
  pj_expect_edge(e1, "...far", None)
  let _ = paths

  // Suffix ambiguity: `acme.util` matches `src/acme/util.py` and `other/acme/util.py`.
  let (_, ea, _) = @retrieval.extract_symbols(
    "top.py",
    "python",
    "import acme.util\n",
    known_paths=paths,
  )
  pj_expect_edge(ea, "acme.util", None)

  // Unique suffix match through src/ layout: `acme.pkg.sub` -> src/acme/pkg/sub.py.
  let unique_paths = ["src/acme/__init__.py", "src/acme/pkg/sub.py"]
  let (_, eu, _) = @retrieval.extract_symbols(
    "src/acme/main.py",
    "python",
    "import acme.pkg.sub\nfrom .pkg.sub import f\nfrom ..pkg.sibling import g\n",
    known_paths=unique_paths,
  )
  pj_expect_edge(eu, "acme.pkg.sub", Some("src/acme/pkg/sub.py"))
  // `.pkg.sub` from `src/acme/main.py` -> `src/acme/pkg/sub.py`.
  pj_expect_edge(eu, ".pkg.sub", Some("src/acme/pkg/sub.py"))

  // `from ..pkg.sibling import g` pops `acme`? from `src/acme/main.py` dir=[src,acme], n_dots=2 pops=1 -> [src] + pkg/sibling = src/pkg/sibling (not present) -> None.
  pj_expect_edge(eu, "..pkg.sibling", None)

  // From deeper file `src/acme/pkg/worker.py`, `from ..util import x` resolves `src/acme/util.py`.
  let deep_paths = paths.copy()
  deep_paths.push("src/acme/pkg/worker.py")
  let (_, ed, _) = @retrieval.extract_symbols(
    "src/acme/pkg/worker.py",
    "python",
    "from ..util import x\nfrom . import sub\n",
    known_paths=deep_paths,
  )
  pj_expect_edge(ed, "..util", Some("src/acme/util.py"))
  pj_expect_edge(ed, ".sub", Some("src/acme/pkg/sub.py"))

  // Multi-line parenthesized relative import from `. import (sub, sibling)`.
  let (_, em, _) = @retrieval.extract_symbols(
    "src/acme/pkg/worker.py",
    "python",
    "from . import (\n    sub,\n    sibling as sib,\n)\n",
    known_paths=deep_paths,
  )
  pj_expect_edge(em, ".sub", Some("src/acme/pkg/sub.py"))
  pj_expect_edge(em, ".sibling", Some("src/acme/pkg/sibling.py"))
  assert_eq(em.length(), 2)

  // In `build_symbol_graph`, unresolved imports are separated and warnings fixed.
  let graph = @retrieval.build_symbol_graph([
    @retrieval.SymbolFile::make(
      "src/acme/main.py", "python", "from ...far import x\n",
    ),
  ])
  assert_eq(graph.reference_edges().length(), 0)
  assert_eq(graph.unresolved_imports().length(), 1)
  assert_eq(graph.warnings(), ["symbol-extract:unresolved-imports:1"])
}

///|
test "java extracts types methods containers and exact end lines while ignoring noise" {
  let lines = [
    "package com.example;", "", "import com.acme.Widget;", "import static java.util.Collections.emptyList;",
    "", "/** doc { */", "public class App<T> {", "    private int count = computeInit();",
    "    private String label = \"class Fake {}\";", "", "    public App() {", "        if (true) {",
    "            System.out.println(\"hi\");", "        }", "    }", "", "    @Override",
    "    public String run(int n) throws Exception {", "        for (int i = 0; i < n; i++) {",
    "            helper(i);", "        }", "        return \"done\";", "    }", "",
    "    private void helper(int x) {", "        Runnable r = () -> { int y = 1; };",
    "    }", "", "    public static class Inner {", "        public Inner() { super(); }",
    "        interface Callback {", "            void onEvent(String s);", "        }",
    "    }", "", "    interface Service {", "        void serve() throws IOException;",
    "    }", "}",
  ]
  let text = pj_join(lines) + "\n"
  let graph = @retrieval.build_symbol_graph([
    @retrieval.SymbolFile::make("src/com/example/App.java", "java", text),
  ])
  assert_eq(graph.files_parsed(), 1)
  let s = graph.symbols()
  assert_eq(s.length(), 10, msg="expected exact 10 java symbols")
  pj_expect_symbol(s, "App", @retrieval.SymbolKind::Type, 7, 39, None)
  pj_expect_symbol(
    s,
    "App",
    @retrieval.SymbolKind::Function,
    11,
    15,
    Some("App"),
  )
  pj_expect_symbol(
    s,
    "run",
    @retrieval.SymbolKind::Function,
    18,
    23,
    Some("App"),
  )
  pj_expect_symbol(
    s,
    "helper",
    @retrieval.SymbolKind::Function,
    25,
    27,
    Some("App"),
  )
  pj_expect_symbol(s, "Inner", @retrieval.SymbolKind::Type, 29, 34, Some("App"))
  pj_expect_symbol(
    s,
    "Inner",
    @retrieval.SymbolKind::Function,
    30,
    30,
    Some("Inner"),
  )
  pj_expect_symbol(
    s,
    "Callback",
    @retrieval.SymbolKind::Type,
    31,
    33,
    Some("Inner"),
  )
  pj_expect_symbol(
    s,
    "onEvent",
    @retrieval.SymbolKind::Function,
    32,
    32,
    Some("Callback"),
  )
  pj_expect_symbol(
    s,
    "Service",
    @retrieval.SymbolKind::Type,
    36,
    38,
    Some("App"),
  )
  pj_expect_symbol(
    s,
    "serve",
    @retrieval.SymbolKind::Function,
    37,
    37,
    Some("Service"),
  )
  assert_true(!pj_has_name(s, "count"))
  assert_true(!pj_has_name(s, "Fake"))
  assert_true(!pj_has_name(s, "if"))
  assert_true(!pj_has_name(s, "println"))
}

///|
test "java imports resolve fqn inner static suffix targets and reject wildcards or ambiguity" {
  let paths = [
    "src/main/java/com/acme/Foo.java", "src/main/java/com/acme/util/Bar.java",
  ]
  let (_, edges, _) = @retrieval.extract_symbols(
    "src/main/java/com/acme/Main.java",
    "java",
    "import com.acme.Foo;\nimport com.acme.Foo.Inner;\nimport static com.acme.util.Bar.MAX;\nimport com.acme.*;\n",
    known_paths=paths,
  )
  assert_eq(edges.length(), 4)
  pj_expect_edge(edges, "com.acme.Foo", Some("src/main/java/com/acme/Foo.java"))
  pj_expect_edge(
    edges,
    "com.acme.Foo.Inner",
    Some("src/main/java/com/acme/Foo.java"),
  )
  pj_expect_edge(
    edges,
    "com.acme.util.Bar.MAX",
    Some("src/main/java/com/acme/util/Bar.java"),
  )
  pj_expect_edge(edges, "com.acme.*", None)

  // Ambiguous FQN across two modules -> to_path None, never first-match guess.
  let amb_paths = ["modA/src/com/acme/Foo.java", "modB/src/com/acme/Foo.java"]
  let (_, ea, _) = @retrieval.extract_symbols(
    "Main.java",
    "Java",
    "import com.acme.Foo;\n",
    known_paths=amb_paths,
  )
  pj_expect_edge(ea, "com.acme.Foo", None)
}

///|
test "python java build_symbol_graph deterministic under input permutation and kind tags" {
  let files_a = [
    @retrieval.SymbolFile::make(
      "a.py", "python", "from b import x\ndef fa():\n    pass\n",
    ),
    @retrieval.SymbolFile::make("b.py", "python", "def fb():\n    pass\n"),
    @retrieval.SymbolFile::make(
      "A.java", "java", "import java.util.List;\nclass A {\n  void m() {}\n}\n",
    ),
  ]
  let files_b = [files_a[2], files_a[1], files_a[0]]
  let ga = @retrieval.build_symbol_graph(files_a)
  let gb = @retrieval.build_symbol_graph(files_b)
  assert_eq(ga.symbols(), gb.symbols())
  assert_eq(ga.reference_edges(), gb.reference_edges())
  assert_eq(ga.unresolved_imports(), gb.unresolved_imports())
  assert_eq(ga.warnings(), gb.warnings())
  // a.py imports `b` -> resolves to `b.py`.
  match pj_edge_by_spec(ga.reference_edges(), "b") {
    Some(edge) => {
      assert_eq(edge.to_path(), Some("b.py"))
      assert_eq(edge.kind(), @retrieval.ReferenceEdgeKind::Import)
    }
    None => abort("edge b missing")
  }
}
