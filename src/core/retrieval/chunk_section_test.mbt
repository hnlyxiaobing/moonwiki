// Blackbox L0 tests for ADR-014 documentation section-boundary chunking.

///|
test "doc chunk splits on ATX heading boundaries with heading paths" {
  let text = "# Alpha\na1\na2\n## Beta\nb1\n# Gamma\ng1"
  let input = fixture_input("docs/a.md", @model.FileKind::Documentation, text)
  match @retrieval.chunk_file(input, fixture_policy(10, 1000)) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(chunks.length() == 3, msg="three section chunks")
      assert_true(chunks[0].start_line() == 1, msg="c1 start")
      assert_true(chunks[0].end_line() == 3, msg="c1 end")
      assert_true(chunks[1].start_line() == 4, msg="c2 start")
      assert_true(chunks[1].end_line() == 5, msg="c2 end")
      assert_true(chunks[2].start_line() == 6, msg="c3 start")
      assert_true(chunks[2].end_line() == 7, msg="c3 end")
      assert_true(
        join_strings(chunks[0].heading_path(), "/") == "Alpha",
        msg=join_strings(chunks[0].heading_path(), "/"),
      )
      assert_true(
        join_strings(chunks[1].heading_path(), "/") == "Alpha/Beta",
        msg=join_strings(chunks[1].heading_path(), "/"),
      )
      assert_true(
        join_strings(chunks[2].heading_path(), "/") == "Gamma",
        msg=join_strings(chunks[2].heading_path(), "/"),
      )
      assert_true(chunks[0].text() == "# Alpha\na1\na2", msg=chunks[0].text())
      assert_true(chunks[1].text() == "## Beta\nb1", msg=chunks[1].text())
      assert_true(chunks[2].text() == "# Gamma\ng1", msg=chunks[2].text())
    }
  }
}

///|
test "doc chunk falls back inside an over-long section and still aligns next heading" {
  let text = "# Big\nl2\nl3\nl4\nl5\nl6\n## Next\nn1"
  let input = fixture_input("docs/a.md", @model.FileKind::Documentation, text)
  match @retrieval.chunk_file(input, fixture_policy(4, 1000)) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(chunks.length() == 3, msg="fallback then aligned section")
      let mut expected_start = 1
      for c in chunks {
        assert_true(c.start_line() == expected_start, msg="contiguous start")
        assert_true(
          c.end_line() - c.start_line() + 1 <= 4,
          msg="line limit respected",
        )
        expected_start = c.end_line() + 1
      }
      assert_true(expected_start == 9, msg="coverage reaches line 8")
      assert_true(
        join_strings(chunks[0].heading_path(), "/") == "Big",
        msg=join_strings(chunks[0].heading_path(), "/"),
      )
      assert_true(
        join_strings(chunks[1].heading_path(), "/") == "Big",
        msg=join_strings(chunks[1].heading_path(), "/"),
      )
      assert_true(
        join_strings(chunks[2].heading_path(), "/") == "Big/Next",
        msg=join_strings(chunks[2].heading_path(), "/"),
      )
      assert_true(chunks[0].end_line() == 4, msg="first hard-limit chunk")
      assert_true(
        chunks[1].end_line() == 6,
        msg="heading boundary closes chunk",
      )
      assert_true(chunks[2].start_line() == 7, msg="heading starts new chunk")
      assert_true(chunks[2].end_line() == 8, msg="last chunk covers tail")
    }
  }
}

///|
test "doc chunk ignores hash lines inside backtick and tilde fences" {
  let text = "# Real\ntext\n```\n# Fake\n```\nmore\n~~~\n# Tildefake\n~~~\n## Next\nend"
  let input = fixture_input("docs/a.md", @model.FileKind::Documentation, text)
  match @retrieval.chunk_file(input, fixture_policy(20, 1000)) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(chunks.length() == 2, msg="only real headings split")
      assert_true(chunks[0].start_line() == 1, msg="c1 start")
      assert_true(chunks[0].end_line() == 9, msg="fenced lines stay together")
      assert_true(chunks[1].start_line() == 10, msg="c2 starts on real heading")
      assert_true(chunks[1].end_line() == 11, msg="c2 end")
      assert_true(
        join_strings(chunks[0].heading_path(), "/") == "Real",
        msg=join_strings(chunks[0].heading_path(), "/"),
      )
      assert_true(
        join_strings(chunks[1].heading_path(), "/") == "Real/Next",
        msg=join_strings(chunks[1].heading_path(), "/"),
      )
    }
  }
}

///|
test "doc chunk keeps a small no-heading document in one chunk" {
  let input = fixture_input(
    "docs/a.md",
    @model.FileKind::Documentation,
    "just\ntext",
  )
  match @retrieval.chunk_file(input, @retrieval.ChunkPolicy::default()) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(chunks.length() == 1, msg="one chunk")
      assert_true(chunks[0].start_line() == 1, msg="starts at one")
      assert_true(chunks[0].end_line() == 2, msg="covers both lines")
    }
  }
}

///|
test "doc chunk keeps an over-long single line as its own chunk" {
  let long_line = "x".repeat(50)
  let text = "# A\n" + long_line + "\n## B\nb"
  let input = fixture_input("docs/a.md", @model.FileKind::Documentation, text)
  match @retrieval.chunk_file(input, fixture_policy(10, 10)) {
    Err(e) => assert_true(false, msg=e.message())
    Ok(chunks) => {
      assert_true(chunks.length() == 3, msg="heading, long line, heading+tail")
      assert_true(chunks[0].start_line() == 1, msg="c1 start")
      assert_true(chunks[0].end_line() == 1, msg="heading alone")
      assert_true(chunks[1].start_line() == 2, msg="c2 start")
      assert_true(chunks[1].end_line() == 2, msg="long line alone")
      assert_true(chunks[1].text() == long_line, msg="long line kept whole")
      assert_true(chunks[2].start_line() == 3, msg="c3 start")
      assert_true(chunks[2].end_line() == 4, msg="c3 end")
    }
  }
}
