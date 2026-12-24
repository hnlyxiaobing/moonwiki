// Blackbox L0 tests for the Vue SFC `<script>` symbol/import subset (ADR-053).

///|
fn vue_join(lines : Array[String]) -> String {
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
fn vue_find_symbol(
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
fn vue_expect_symbol(
  symbols : Array[@retrieval.SymbolEntry],
  name : String,
  kind : @retrieval.SymbolKind,
  start_line : Int32,
  end_line : Int32,
  container : String?,
) -> Unit raise {
  match vue_find_symbol(symbols, name, kind) {
    Some(entry) => {
      assert_eq(entry.start_line(), start_line, msg=name + " start_line")
      assert_eq(entry.end_line(), end_line, msg=name + " end_line")
      assert_eq(entry.container(), container, msg=name + " container")
    }
    None => abort("expected vue symbol missing: " + name)
  }
}

///|
test "vue sfc extracts script and script setup symbols with original line numbers" {
  let lines : Array[String] = [
    "<template>", "  <div class=\"widget\">{{ title }}</div>", "</template>", "",
    "<script setup lang=\"ts\">", "import { ref } from 'vue'", "import Child from './Child.vue'",
    "interface Props {", "  title: string", "}", "const title = ref('hi')", "function greet(name: string): string {",
    "  return name", "}", "</script>", "", "<style scoped>", ".widget { color: red; }",
    "</style>", "<script>", "export const version = 1", "</script>",
  ]
  let text = vue_join(lines) + "\n"
  let graph = @retrieval.build_symbol_graph([
    @retrieval.SymbolFile::make("ui/Widget.vue", "vue", text),
    @retrieval.SymbolFile::make(
      "ui/Child.vue", "vue", "<template><div/></template>\n",
    ),
  ])
  assert_eq(graph.files_total(), 2)
  assert_eq(graph.files_parsed(), 2)
  assert_eq(graph.parsed_paths(), ["ui/Child.vue", "ui/Widget.vue"])
  assert_eq(graph.warnings(), ["symbol-extract:unresolved-imports:1"])
  let symbols = graph.symbols()
  assert_eq(symbols.length(), 4)
  vue_expect_symbol(symbols, "Props", @retrieval.SymbolKind::Type, 8, 10, None)
  vue_expect_symbol(
    symbols,
    "title",
    @retrieval.SymbolKind::Value,
    11,
    11,
    None,
  )
  vue_expect_symbol(
    symbols,
    "greet",
    @retrieval.SymbolKind::Function,
    12,
    20,
    None,
  )
  vue_expect_symbol(
    symbols,
    "version",
    @retrieval.SymbolKind::Value,
    21,
    22,
    None,
  )
  let edges = graph.reference_edges()
  let mut child_ok = false
  for edge in edges {
    if edge.specifier() == "./Child.vue" {
      assert_eq(edge.to_path(), Some("ui/Child.vue"))
      assert_eq(edge.from_path(), "ui/Widget.vue")
      child_ok = true
    }
  }
  assert_true(
    child_ok,
    msg="Child.vue import must resolve to repository target",
  )
  assert_eq(graph.unresolved_imports().length(), 1)
  assert_eq(graph.unresolved_imports()[0].specifier(), "vue")
}

///|
test "vue sfc without script is parsed with zero symbols and no warning" {
  let text = "<template>\n  <svg><path d=\"M0 0\" /></svg>\n</template>\n<style>\n.icon { width: 1px; }\n</style>\n"
  let (symbols, edges, warnings) = @retrieval.extract_symbols(
    "icons/Icon.vue", "Vue", text,
  )
  assert_eq(symbols.length(), 0)
  assert_eq(edges.length(), 0)
  assert_eq(warnings.length(), 0)
  let graph = @retrieval.build_symbol_graph([
    @retrieval.SymbolFile::make("icons/Icon.vue", "Vue", text),
  ])
  assert_eq(graph.files_parsed(), 1)
  assert_eq(graph.parsed_paths(), ["icons/Icon.vue"])
  assert_eq(graph.symbols().length(), 0)
  assert_eq(graph.warnings(), [])
}

///|
test "vue sfc masks template and style lines so lookalike declarations are ignored" {
  let lines : Array[String] = [
    "<template>", "function fakeTemplate() {}", "const notReal = 1", "</template>",
    "", "<script>", "function realOnly() {", "  return 1", "}", "</script>", "",
    "<style>", "class StyledOnly { }", "const cssLike = 1", "</style>",
  ]
  let text = vue_join(lines) + "\n"
  let (symbols, _, warnings) = @retrieval.extract_symbols(
    "ui/Card.vue", "vue", text,
  )
  assert_eq(warnings.length(), 0)
  assert_eq(symbols.length(), 1)
  match vue_find_symbol(symbols, "realOnly", @retrieval.SymbolKind::Function) {
    Some(entry) => assert_eq(entry.start_line(), 7)
    None => abort("realOnly symbol missing")
  }
  for name in ["fakeTemplate", "notReal", "StyledOnly", "cssLike"] {
    assert_true(
      vue_find_symbol(symbols, name, @retrieval.SymbolKind::Function) is None &&
      vue_find_symbol(symbols, name, @retrieval.SymbolKind::Value) is None &&
      vue_find_symbol(symbols, name, @retrieval.SymbolKind::Type) is None,
      msg="masked line leaked symbol: " + name,
    )
  }
}

///|
test "vue sfc supports multi-line script open tags and inline tag content" {
  let lines : Array[String] = [
    "<template><div /></template>", "<script", "  setup", "  lang=\"ts\"", ">", "function later() {",
    "  return 2", "}", "</script>",
  ]
  let text = vue_join(lines) + "\n"
  let (symbols, _, warnings) = @retrieval.extract_symbols(
    "ui/Late.vue", "vue", text,
  )
  assert_eq(warnings.length(), 0)
  assert_eq(symbols.length(), 1)
  vue_expect_symbol(
    symbols,
    "later",
    @retrieval.SymbolKind::Function,
    6,
    9,
    None,
  )
  let (inline_symbols, _, inline_warnings) = @retrieval.extract_symbols(
    "ui/Inline.vue", "vue", "<script setup lang=\"ts\">const inlineValue = 1</script>\n",
  )
  assert_eq(inline_warnings.length(), 0)
  assert_eq(inline_symbols.length(), 1)
  assert_eq(inline_symbols[0].name(), "inlineValue")
  assert_eq(inline_symbols[0].start_line(), 1)
}

///|
test "vue symbols survive chunk reconstruction with original line numbers" {
  let lines : Array[String] = []
  lines.push("<template>")
  let mut i = 0
  while i < 210 {
    lines.push("<div>line " + i.to_string() + "</div>")
    i += 1
  }
  lines.push("</template>")
  lines.push("<script setup lang=\"ts\">")
  lines.push("import { ref } from 'vue'")
  lines.push("function deep() {")
  lines.push("  return 1")
  lines.push("}")
  lines.push("</script>")
  let text = vue_join(lines) + "\n"
  let input = match
    @retrieval.ChunkInput::make(
      fixture_path("ui/Deep.vue"),
      "vue",
      @model.FileKind::Source,
      "h-vue-deep",
      text,
    ) {
    Ok(value) => value
    Err(e) => abort("vue chunk input rejected: " + e.message())
  }
  let chunks = match
    @retrieval.chunk_file(input, @retrieval.ChunkPolicy::default()) {
    Ok(value) => value
    Err(e) => abort("vue chunking failed: " + e.message())
  }
  assert_true(
    chunks.length() >= 2,
    msg="expected multiple chunks for large SFC",
  )
  let graph = @retrieval.build_symbol_graph_from_chunks(chunks)
  assert_eq(graph.files_parsed(), 1)
  assert_eq(graph.parsed_paths(), ["ui/Deep.vue"])
  assert_eq(graph.warnings(), ["symbol-extract:unresolved-imports:1"])
  let symbols = graph.symbols()
  assert_eq(symbols.length(), 1)
  vue_expect_symbol(
    symbols,
    "deep",
    @retrieval.SymbolKind::Function,
    215,
    218,
    None,
  )
}

///|
test "vue imports resolve explicit and extensionless vue targets" {
  let text = vue_join([
      "<script setup lang=\"ts\">", "import Child from './Child.vue'", "import Lazy from './Lazy'",
      "const a = 1", "</script>",
    ]) +
    "\n"
  let (_, edges, warnings) = @retrieval.extract_symbols(
    "ui/Widget.vue",
    "vue",
    text,
    known_paths=["ui/Widget.vue", "ui/Child.vue", "ui/Lazy.vue"],
  )
  assert_eq(warnings.length(), 0)
  let mut child_ok = false
  let mut lazy_ok = false
  for edge in edges {
    if edge.specifier() == "./Child.vue" {
      assert_eq(edge.to_path(), Some("ui/Child.vue"))
      child_ok = true
    }
    if edge.specifier() == "./Lazy" {
      assert_eq(edge.to_path(), Some("ui/Lazy.vue"))
      lazy_ok = true
    }
  }
  assert_true(child_ok, msg="explicit .vue import must resolve")
  assert_true(lazy_ok, msg="extensionless import must resolve to .vue target")
}
