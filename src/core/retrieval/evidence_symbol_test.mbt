// Blackbox L0 tests for L2-8 symbol metadata and symbol-boundary chunking.

///|
test "chunk symbol extracts the first declaration name" {
  let input = fixture_input(
    "src/demo.mbt",
    @model.FileKind::Source,
    "// header\npub fn compute_total(x : Int) -> Int {\n  x\n}\n",
  )
  match @retrieval.chunk_file(input, @retrieval.ChunkPolicy::default()) {
    Ok(chunks) => {
      assert_true(chunks.length() == 1, msg="small file one chunk")
      assert_true(
        chunks[0].symbol() == "compute_total",
        msg="declaration symbol: " + chunks[0].symbol(),
      )
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "chunk symbol uses the tracked heading at chunk start" {
  let input = fixture_input(
    "docs/guide.md",
    @model.FileKind::Documentation,
    "# Title\n\n## Setup\n\ncontent\n",
  )
  match @retrieval.chunk_file(input, @retrieval.ChunkPolicy::default()) {
    Ok(chunks) => {
      // ADR-014: documentation chunks now start on ATX heading boundaries, so
      // the small two-heading document splits into two section chunks. The
      // symbol assertion is strengthened (both chunks checked) rather than
      // weakened.
      assert_true(chunks.length() == 2, msg="two section chunks")
      assert_true(chunks[0].symbol() == "Title", msg=chunks[0].symbol())
      assert_true(chunks[1].symbol() == "Setup", msg=chunks[1].symbol())
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "long code files split on symbol boundaries instead of midpoint" {
  let lines : Array[String] = []
  let mut i = 0
  while i < 12 {
    lines.push("pub fn fn_" + i.to_string() + " {")
    let mut j = 0
    while j < 18 {
      lines.push("  let value_" + j.to_string() + " = " + j.to_string())
      j = j + 1
    }
    lines.push("}")
    i = i + 1
  }
  let text = join_strings(lines, "\n")
  let input = fixture_input("src/long.mbt", @model.FileKind::Source, text)
  match @retrieval.chunk_file(input, @retrieval.ChunkPolicy::default()) {
    Ok(chunks) => {
      assert_true(chunks.length() >= 2, msg="long file split")
      let first_end = chunks[0].end_line()
      assert_true(
        first_end < @retrieval.DEFAULT_CHUNK_MAX_LINES,
        msg="split happened before the hard 200-line cap: " +
          first_end.to_string(),
      )
      let start_line = first_end + 1
      let source_lines = text.split("\n").collect()
      let next_line = source_lines[start_line - 1].trim().to_owned()
      assert_true(
        next_line.has_prefix("pub fn fn_"),
        msg="next chunk starts on a declaration: " + next_line,
      )
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}
