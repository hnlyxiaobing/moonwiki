// Blackbox L0 tests for the retrieval chunk model, chunk policy and
// `chunk_file` (segment 1 of core:retrieval; the contract is frozen by
// M1-core-retrieval-002).

///|
test "chunk make derives id and schema version" {
  match @model.RepoPath::parse("src/auth/login.ts") {
    Err(e) => assert_true(false, msg=e.message())
    Ok(path) =>
      match
        @retrieval.Chunk::make(
          path,
          42,
          78,
          "typescript",
          @model.FileKind::Source,
          [],
          "sha256:abc",
          "let x = 1",
        ) {
        Ok(c) => {
          assert_true(c.id() == "src/auth/login.ts#L42-L78", msg=c.id())
          assert_true(c.schema_version() == 1, msg="schema version")
          assert_true(
            c.kind() == @retrieval.ChunkKind::Code,
            msg="source is code",
          )
          assert_true(
            c.kind().schema_string() == "code",
            msg=c.kind().schema_string(),
          )
        }
        Err(e) => assert_true(false, msg=e.message())
      }
  }
}

///|
test "chunk make rejects a zero start line" {
  match
    @retrieval.Chunk::make(
      fixture_path("a.mbt"),
      0,
      3,
      "moonbit",
      @model.FileKind::Source,
      [],
      "h",
      "x",
    ) {
    Ok(_) => assert_true(false, msg="zero start line must be rejected")
    Err(e) => assert_true(e.message().contains(">= 1"), msg=e.message())
  }
}

///|
test "chunk make rejects an inverted line range" {
  match
    @retrieval.Chunk::make(
      fixture_path("a.mbt"),
      5,
      4,
      "moonbit",
      @model.FileKind::Source,
      [],
      "h",
      "x",
    ) {
    Ok(_) => assert_true(false, msg="inverted range must be rejected")
    Err(e) => assert_true(e.message().contains("end_line"), msg=e.message())
  }
}

///|
test "chunk make rejects an empty language" {
  match
    @retrieval.Chunk::make(
      fixture_path("a.mbt"),
      1,
      1,
      "",
      @model.FileKind::Source,
      [],
      "h",
      "x",
    ) {
    Ok(_) => assert_true(false, msg="empty language must be rejected")
    Err(e) => assert_true(e.message().contains("language"), msg=e.message())
  }
}

///|
test "chunk make rejects an empty content hash" {
  match
    @retrieval.Chunk::make(
      fixture_path("a.mbt"),
      1,
      1,
      "moonbit",
      @model.FileKind::Source,
      [],
      "",
      "x",
    ) {
    Ok(_) => assert_true(false, msg="empty hash must be rejected")
    Err(e) => assert_true(e.message().contains("content_hash"), msg=e.message())
  }
}

///|
test "chunk make copies the heading path" {
  let heads = ["Top"]
  match
    @retrieval.Chunk::make(
      fixture_path("docs/a.md"),
      1,
      1,
      "markdown",
      @model.FileKind::Documentation,
      heads,
      "h",
      "x",
    ) {
    Ok(c) => {
      heads.push("Late")
      assert_true(c.heading_path().length() == 1, msg="heading path is copied")
      assert_true(c.heading_path()[0] == "Top", msg="original value kept")
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "chunk kind maps every inventory kind" {
  let cases : Array[(@model.FileKind, @retrieval.ChunkKind)] = [
    (@model.FileKind::Source, @retrieval.ChunkKind::Code),
    (@model.FileKind::Test, @retrieval.ChunkKind::Code),
    (@model.FileKind::Documentation, @retrieval.ChunkKind::Doc),
    (@model.FileKind::Config, @retrieval.ChunkKind::Config),
    (@model.FileKind::Manifest, @retrieval.ChunkKind::Manifest),
    (@model.FileKind::Other, @retrieval.ChunkKind::Other),
  ]
  for pair in cases {
    let (file_kind, expected) = pair
    assert_true(
      @retrieval.ChunkKind::from_file_kind(file_kind) == expected,
      msg="kind mapping",
    )
  }
}

///|
test "chunk kind schema spellings are stable" {
  let expected : Array[String] = ["code", "doc", "config", "manifest", "other"]
  let kinds : Array[@retrieval.ChunkKind] = [
    @retrieval.ChunkKind::Code,
    @retrieval.ChunkKind::Doc,
    @retrieval.ChunkKind::Config,
    @retrieval.ChunkKind::Manifest,
    @retrieval.ChunkKind::Other,
  ]
  let mut i = 0
  while i < kinds.length() {
    assert_true(kinds[i].schema_string() == expected[i], msg=expected[i])
    i = i + 1
  }
}

///|
test "chunk input rejects empty text" {
  match
    @retrieval.ChunkInput::make(
      fixture_path("a.mbt"),
      "moonbit",
      @model.FileKind::Source,
      "h",
      "",
    ) {
    Ok(_) => assert_true(false, msg="empty text must be rejected")
    Err(e) => assert_true(e.message().contains("text"), msg=e.message())
  }
}

///|
test "chunk input rejects an empty language" {
  match
    @retrieval.ChunkInput::make(
      fixture_path("a.mbt"),
      "",
      @model.FileKind::Source,
      "h",
      "x",
    ) {
    Ok(_) => assert_true(false, msg="empty language must be rejected")
    Err(e) => assert_true(e.message().contains("language"), msg=e.message())
  }
}

///|
test "chunk input rejects an empty content hash" {
  match
    @retrieval.ChunkInput::make(
      fixture_path("a.mbt"),
      "moonbit",
      @model.FileKind::Source,
      "",
      "x",
    ) {
    Ok(_) => assert_true(false, msg="empty hash must be rejected")
    Err(e) => assert_true(e.message().contains("content_hash"), msg=e.message())
  }
}

///|
test "chunk input exposes its fields" {
  let input = fixture_input("src/a.mbt", @model.FileKind::Test, "line")
  assert_true(input.path().to_string() == "src/a.mbt", msg="path")
  assert_true(input.language() == "moonbit", msg="language")
  assert_true(input.kind() == @model.FileKind::Test, msg="kind")
  assert_true(input.content_hash() == "sha256:fixture", msg="hash")
  assert_true(input.text() == "line", msg="text")
}

///|
test "chunk policy rejects a zero line limit" {
  match @retrieval.ChunkPolicy::make(0, 100) {
    Ok(_) => assert_true(false, msg="zero lines must be rejected")
    Err(e) => assert_true(e.message().contains("max_lines"), msg=e.message())
  }
}

///|
test "chunk policy rejects a zero byte limit" {
  match @retrieval.ChunkPolicy::make(10, 0) {
    Ok(_) => assert_true(false, msg="zero bytes must be rejected")
    Err(e) => assert_true(e.message().contains("max_bytes"), msg=e.message())
  }
}

///|
test "chunk policy default uses the documented constants" {
  let policy = @retrieval.ChunkPolicy::default()
  assert_true(
    policy.max_lines() == @retrieval.DEFAULT_CHUNK_MAX_LINES,
    msg="default lines",
  )
  assert_true(
    policy.max_bytes() == @retrieval.DEFAULT_CHUNK_MAX_BYTES,
    msg="default bytes",
  )
}

///|
test "chunk policy exposes its limits" {
  let policy = fixture_policy(7, 70)
  assert_true(policy.max_lines() == 7, msg="max_lines")
  assert_true(policy.max_bytes() == 70, msg="max_bytes")
}

///|
test "chunk_file keeps a small file in one chunk" {
  let input = fixture_input("src/a.mbt", @model.FileKind::Source, "a\nb\nc")
  match @retrieval.chunk_file(input, @retrieval.ChunkPolicy::default()) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(chunks.length() == 1, msg="one chunk")
      let c = chunks[0]
      assert_true(c.start_line() == 1, msg="start")
      assert_true(c.end_line() == 3, msg="end")
      assert_true(c.text() == "a\nb\nc", msg=c.text())
      assert_true(c.path() == "src/a.mbt", msg="path")
      assert_true(c.language() == "moonbit", msg="language")
      assert_true(c.content_hash() == "sha256:fixture", msg="hash")
    }
  }
}

///|
test "chunk_file splits on the line limit" {
  let input = fixture_input("a.mbt", @model.FileKind::Source, "1\n2\n3\n4\n5")
  match @retrieval.chunk_file(input, fixture_policy(2, 1000)) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(chunks.length() == 3, msg="three chunks")
      assert_true(chunks[0].start_line() == 1, msg="c1 start")
      assert_true(chunks[0].end_line() == 2, msg="c1 end")
      assert_true(chunks[1].start_line() == 3, msg="c2 start")
      assert_true(chunks[1].end_line() == 4, msg="c2 end")
      assert_true(chunks[2].start_line() == 5, msg="c3 start")
      assert_true(chunks[2].end_line() == 5, msg="c3 end")
      assert_true(
        join_strings(chunk_texts(chunks), "|") == "1\n2|3\n4|5",
        msg=join_strings(chunk_texts(chunks), "|"),
      )
    }
  }
}

///|
test "chunk_file ranges are contiguous and cover every line" {
  let input = fixture_input(
    "a.mbt",
    @model.FileKind::Source,
    "1\n2\n3\n4\n5\n6\n7",
  )
  match @retrieval.chunk_file(input, fixture_policy(3, 1000)) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      let mut expected_start = 1
      for c in chunks {
        assert_true(c.start_line() == expected_start, msg="contiguous start")
        assert_true(c.end_line() >= c.start_line(), msg="non-empty interval")
        expected_start = c.end_line() + 1
      }
      assert_true(expected_start == 8, msg="last end covers line 7")
    }
  }
}

///|
test "chunk_file respects the byte limit between lines" {
  let input = fixture_input("a.mbt", @model.FileKind::Source, "aaaa\nbbbb\ncc")
  match @retrieval.chunk_file(input, fixture_policy(10, 10)) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(chunks.length() == 2, msg="two chunks")
      assert_true(chunks[0].end_line() == 2, msg="first two lines fit")
      assert_true(chunks[1].start_line() == 3, msg="third line starts anew")
    }
  }
}

///|
test "chunk_file accepts an exact byte boundary" {
  let input = fixture_input("a.mbt", @model.FileKind::Source, "abc\nde")
  match @retrieval.chunk_file(input, fixture_policy(10, 6)) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(
        chunks.length() == 1,
        msg="three plus one plus two equals six",
      )
      assert_true(chunks[0].text() == "abc\nde", msg=chunks[0].text())
    }
  }
}

///|
/// UTF-8 byte accounting is code-point aware, not UTF-16 code-unit aware:
/// "中文" is 6 bytes and "中" is 3, so a 10-byte cap fits exactly those two
/// lines and must push the third line into its own chunk.
test "chunk_file budgets UTF-8 bytes, not code units" {
  let input = fixture_input(
    "docs/a.md",
    @model.FileKind::Documentation,
    "中文\n中\n文",
  )
  match @retrieval.chunk_file(input, fixture_policy(10, 10)) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(chunks.length() == 2, msg="two chunks")
      assert_true(chunks[0].end_line() == 2, msg="6 + 1 + 3 bytes fit")
      assert_true(chunks[0].text() == "中文\n中", msg=chunks[0].text())
      assert_true(chunks[1].start_line() == 3, msg="third line starts anew")
    }
  }
}

///|
/// A non-BMP code point is one four-byte character (a surrogate pair is not
/// two three-byte characters).
test "chunk_file counts a surrogate pair as four bytes" {
  let input = fixture_input(
    "docs/b.md",
    @model.FileKind::Documentation,
    "😀\n😀\n😀",
  )
  match @retrieval.chunk_file(input, fixture_policy(10, 9)) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(chunks.length() == 2, msg="two chunks")
      assert_true(chunks[0].end_line() == 2, msg="4 + 1 + 4 bytes fit")
      assert_true(chunks[0].text() == "😀\n😀", msg=chunks[0].text())
      assert_true(chunks[1].start_line() == 3, msg="third line starts anew")
    }
  }
}

///|
test "chunk_file emits an over-long single line as its own chunk" {
  let long_line = "x".repeat(50)
  let input = fixture_input("a.mbt", @model.FileKind::Source, long_line + "\ny")
  match @retrieval.chunk_file(input, fixture_policy(10, 10)) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(chunks.length() == 2, msg="long line gets one chunk")
      assert_true(chunks[0].start_line() == 1, msg="long line start")
      assert_true(chunks[0].end_line() == 1, msg="long line end")
      assert_true(chunks[0].text() == long_line, msg="long line kept whole")
      assert_true(chunks[1].start_line() == 2, msg="next line start")
    }
  }
}

///|
test "chunk_file normalises CRLF line endings" {
  let input = fixture_input("a.mbt", @model.FileKind::Source, "a\r\nb\r\nc")
  match @retrieval.chunk_file(input, @retrieval.ChunkPolicy::default()) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(chunks.length() == 1, msg="one chunk")
      assert_true(chunks[0].end_line() == 3, msg="three lines")
      assert_true(chunks[0].text() == "a\nb\nc", msg=chunks[0].text())
    }
  }
}

///|
test "chunk_file ignores a trailing newline" {
  let input = fixture_input("a.mbt", @model.FileKind::Source, "a\nb\n")
  match @retrieval.chunk_file(input, @retrieval.ChunkPolicy::default()) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(chunks.length() == 1, msg="one chunk")
      assert_true(chunks[0].end_line() == 2, msg="two lines")
      assert_true(chunks[0].text() == "a\nb", msg=chunks[0].text())
    }
  }
}

///|
test "chunk_file counts a leading blank line" {
  let input = fixture_input("a.mbt", @model.FileKind::Source, "\na")
  match @retrieval.chunk_file(input, @retrieval.ChunkPolicy::default()) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(chunks.length() == 1, msg="one chunk")
      assert_true(chunks[0].start_line() == 1, msg="starts at one")
      assert_true(chunks[0].end_line() == 2, msg="two lines")
      assert_true(chunks[0].text() == "\na", msg="blank line kept")
    }
  }
}

///|
test "chunk_file treats newline-only text as one blank line" {
  let input = fixture_input("a.mbt", @model.FileKind::Source, "\n")
  match @retrieval.chunk_file(input, @retrieval.ChunkPolicy::default()) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(chunks.length() == 1, msg="one chunk")
      assert_true(chunks[0].end_line() == 1, msg="one line")
      assert_true(chunks[0].text() == "", msg="blank chunk text")
    }
  }
}

///|
test "chunk_file tracks the markdown heading hierarchy" {
  let text = "# Title\ntext\n## Section\nbody\n### Deep\n####### seven\n#no-space\n## Other\n# Second"
  let input = fixture_input("docs/a.md", @model.FileKind::Documentation, text)
  match @retrieval.chunk_file(input, fixture_policy(1, 1000)) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(chunks.length() == 9, msg="one chunk per line")
      let expected : Array[String] = [
        "Title", "Title", "Title/Section", "Title/Section", "Title/Section/Deep",
        "Title/Section/Deep", "Title/Section/Deep", "Title/Other", "Second",
      ]
      let mut i = 0
      while i < chunks.length() {
        let actual = join_strings(chunks[i].heading_path(), "/")
        assert_true(actual == expected[i], msg="line " + i.to_string())
        i = i + 1
      }
    }
  }
}

///|
test "chunk_file leaves the heading path empty without headings" {
  let input = fixture_input(
    "docs/a.md",
    @model.FileKind::Documentation,
    "plain text\nmore text",
  )
  match @retrieval.chunk_file(input, fixture_policy(1, 1000)) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(chunks.length() == 2, msg="two chunks")
      assert_true(chunks[0].heading_path().length() == 0, msg="no heading")
      assert_true(chunks[1].heading_path().length() == 0, msg="no heading")
    }
  }
}

///|
test "chunk_file ignores headings in code files" {
  let input = fixture_input(
    "a.mbt",
    @model.FileKind::Source,
    "# NotHeading\ncode",
  )
  match @retrieval.chunk_file(input, fixture_policy(1, 1000)) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(chunks.length() == 2, msg="two chunks")
      assert_true(chunks[0].heading_path().length() == 0, msg="code has none")
    }
  }
}

///|
test "chunk_file maps documentation to the doc kind" {
  let input = fixture_input("a.md", @model.FileKind::Documentation, "text")
  match @retrieval.chunk_file(input, @retrieval.ChunkPolicy::default()) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) =>
      assert_true(
        chunks[0].kind() == @retrieval.ChunkKind::Doc,
        msg="documentation maps to doc",
      )
  }
}

///|
test "chunk_file propagates hash and language to every chunk" {
  let input = fixture_input("a.mbt", @model.FileKind::Source, "1\n2\n3\n4")
  match @retrieval.chunk_file(input, fixture_policy(2, 1000)) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(chunks.length() == 2, msg="two chunks")
      for c in chunks {
        assert_true(c.content_hash() == "sha256:fixture", msg="hash")
        assert_true(c.language() == "moonbit", msg="language")
        assert_true(c.schema_version() == 1, msg="schema version")
      }
    }
  }
}

///|
test "chunk_file identifiers follow path#Lstart-Lend" {
  let input = fixture_input("dir/a.mbt", @model.FileKind::Source, "1\n2\n3")
  match @retrieval.chunk_file(input, fixture_policy(2, 1000)) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(chunks.length() == 2, msg="two chunks")
      assert_true(chunks[0].id() == "dir/a.mbt#L1-L2", msg=chunks[0].id())
      assert_true(chunks[1].id() == "dir/a.mbt#L3-L3", msg=chunks[1].id())
    }
  }
}

///|
test "chunk_file is deterministic for the same input" {
  let input = fixture_input(
    "docs/a.md",
    @model.FileKind::Documentation,
    "# A\nbody\n## B\nmore\n# C",
  )
  let policy = fixture_policy(2, 12)
  let first = @retrieval.chunk_file(input, policy)
  let second = @retrieval.chunk_file(input, policy)
  match (first, second) {
    (Ok(a), Ok(b)) =>
      assert_true(
        a == b,
        msg="same input, policy and text must produce equal chunks",
      )
    (Err(e), _) => assert_true(false, msg=e.message())
    (_, Err(e)) => assert_true(false, msg=e.message())
  }
}

///|
test "chunk make_checked accepts matching text lines" {
  match
    @retrieval.Chunk::make_checked(
      fixture_path("a.mbt"),
      1,
      2,
      "moonbit",
      @model.FileKind::Source,
      [],
      "h",
      "let a = 1\nlet b = 2",
    ) {
    Ok(chunk) => {
      assert_true(chunk.start_line() == 1, msg="start line")
      assert_true(chunk.end_line() == 2, msg="end line")
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "chunk make_checked treats empty text as one blank line" {
  match
    @retrieval.Chunk::make_checked(
      fixture_path("a.mbt"),
      1,
      1,
      "moonbit",
      @model.FileKind::Source,
      [],
      "h",
      "",
    ) {
    Ok(chunk) => assert_true(chunk.text() == "", msg="empty text kept")
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "chunk make_checked rejects too few text lines" {
  match
    @retrieval.Chunk::make_checked(
      fixture_path("a.mbt"),
      1,
      3,
      "moonbit",
      @model.FileKind::Source,
      [],
      "h",
      "one line",
    ) {
    Ok(_) => assert_true(false, msg="short text must be rejected")
    Err(e) => assert_true(e.message().contains("expects 3"), msg=e.message())
  }
}

///|
test "chunk make_checked rejects too many text lines" {
  match
    @retrieval.Chunk::make_checked(
      fixture_path("a.mbt"),
      1,
      1,
      "moonbit",
      @model.FileKind::Source,
      [],
      "h",
      "one\ntwo",
    ) {
    Ok(_) => assert_true(false, msg="long text must be rejected")
    Err(e) => assert_true(e.message().contains("line"), msg=e.message())
  }
}

///|
test "chunk make_checked propagates range errors" {
  match
    @retrieval.Chunk::make_checked(
      fixture_path("a.mbt"),
      0,
      1,
      "moonbit",
      @model.FileKind::Source,
      [],
      "h",
      "x",
    ) {
    Ok(_) => assert_true(false, msg="invalid range must be rejected")
    Err(e) => assert_true(e.message().contains(">= 1"), msg=e.message())
  }
}

///|
test "chunk_file ignores headings inside fenced code blocks" {
  let text = "# Real\n```text\n# Fake\n```\n```\n# StillFake\n```\n## After"
  let input = fixture_input("docs/a.md", @model.FileKind::Documentation, text)
  match @retrieval.chunk_file(input, fixture_policy(1, 1000)) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(chunks.length() == 8, msg="one chunk per line")
      let expected : Array[String] = [
        "Real", "Real", "Real", "Real", "Real", "Real", "Real", "Real/After",
      ]
      let mut i = 0
      while i < chunks.length() {
        let actual = join_strings(chunks[i].heading_path(), "/")
        assert_true(actual == expected[i], msg="line " + i.to_string())
        i = i + 1
      }
    }
  }
}

///|
test "chunk_file recognises up to three leading spaces before ATX" {
  let text = "   # Indented\ntext\n    # TooDeep"
  let input = fixture_input("docs/a.md", @model.FileKind::Documentation, text)
  match @retrieval.chunk_file(input, fixture_policy(1, 1000)) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(chunks.length() == 3, msg="one chunk per line")
      assert_true(
        join_strings(chunks[0].heading_path(), "/") == "Indented",
        msg=join_strings(chunks[0].heading_path(), "/"),
      )
      assert_true(
        join_strings(chunks[1].heading_path(), "/") == "Indented",
        msg=join_strings(chunks[1].heading_path(), "/"),
      )
      assert_true(
        join_strings(chunks[2].heading_path(), "/") == "Indented",
        msg=join_strings(chunks[2].heading_path(), "/"),
      )
    }
  }
}

///|
test "normalize_chunk_language maps empty to deterministic text (ADR-019 C0)" {
  assert_eq(@retrieval.normalize_chunk_language(""), "text")
  assert_eq(@retrieval.normalize_chunk_language("text"), "text")
  assert_eq(@retrieval.normalize_chunk_language("moonbit"), "moonbit")
  assert_eq(@retrieval.DEFAULT_TEXT_LANGUAGE, "text")
  // The normalised tag produces a valid chunk for an unknown extension file.
  let input = match
    @retrieval.ChunkInput::make(
      fixture_path("notes/a.txt"),
      @retrieval.normalize_chunk_language(""),
      @model.FileKind::Other,
      "sha256:txt",
      "hello\nworld",
    ) {
    Ok(value) => value
    Err(e) => abort("fixture: normalised input rejected: " + e.message())
  }
  match @retrieval.chunk_file(input, @retrieval.ChunkPolicy::default()) {
    Ok(chunks) => {
      assert_true(chunks.length() == 1, msg="one chunk")
      assert_true(chunks[0].language() == "text", msg=chunks[0].language())
      assert_true(chunks[0].id() == "notes/a.txt#L1-L2", msg=chunks[0].id())
    }
    Err(e) => abort("fixture: normalised chunk failed: " + e.message())
  }
}
