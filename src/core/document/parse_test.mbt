// Blackbox L0 tests for strict PageIR parsing.

///|
test "parse accepts a legal page IR and preserves block order and kinds" {
  let page = fixture_page()
  assert_true(page.schema_version() == 1, msg="schema_version")
  assert_true(page.page_id() == "modules/auth", msg="page_id")
  assert_true(
    page.confidence() == @document.Confidence::Medium,
    msg="confidence",
  )
  assert_true(page.blocks().length() == 4, msg="block count")
  match page.blocks()[0] {
    Heading(h) => {
      assert_true(h.level() == 2, msg="heading level")
      assert_true(h.text() == "职责", msg="heading text")
    }
    _ => assert_true(false, msg="block 0 must be a heading")
  }
  match page.blocks()[1] {
    Claim(c) => {
      assert_true(c.kind() == @document.ClaimKind::Fact, msg="claim 1 kind")
      assert_true(
        c.text() == "登录由 AuthService.login 发起。",
        msg="claim 1 text",
      )
      assert_true(c.evidence_ids().length() == 1, msg="claim 1 evidence count")
      assert_true(c.evidence_ids()[0] == "ev_0001", msg="claim 1 evidence id")
    }
    _ => assert_true(false, msg="block 1 must be a claim")
  }
  match page.blocks()[2] {
    Claim(c) => {
      assert_true(
        c.kind() == @document.ClaimKind::Inference,
        msg="claim 2 kind",
      )
      assert_true(c.evidence_ids().length() == 0, msg="inference evidence")
    }
    _ => assert_true(false, msg="block 2 must be a claim")
  }
  match page.blocks()[3] {
    Paragraph(p) =>
      assert_true(p.text() == "纯文本段落", msg="paragraph text")
    _ => assert_true(false, msg="block 3 must be a paragraph")
  }
}

///|
test "parse rejects an unknown root field" {
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[],\"extra\":true}"
  let e = expect_parse_error(json)
  assert_true(e.message().contains("unknown field"), msg=e.message())
}

///|
test "parse rejects a duplicate root key" {
  let json = "{\"schema_version\":1,\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[]}"
  let e = expect_parse_error(json)
  assert_true(e.message().contains("duplicate"), msg=e.message())
}

///|
test "parse rejects a duplicate key inside a block" {
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"paragraph\",\"text\":\"a\",\"text\":\"b\"}]}"
  let e = expect_parse_error(json)
  assert_true(e.message().contains("duplicate"), msg=e.message())
}

///|
test "parse rejects heading level 0 and 7" {
  let zero = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"heading\",\"level\":0,\"text\":\"x\"}]}"
  let e0 = expect_parse_error(zero)
  assert_true(e0.message().contains("heading level"), msg=e0.message())
  let seven = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"heading\",\"level\":7,\"text\":\"x\"}]}"
  let e7 = expect_parse_error(seven)
  assert_true(e7.message().contains("heading level"), msg=e7.message())
}

///|
test "parse rejects a non-integer heading level" {
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"heading\",\"level\":1.5,\"text\":\"x\"}]}"
  let e = expect_parse_error(json)
  assert_true(e.message().contains("integer"), msg=e.message())
}

///|
test "parse rejects empty heading, paragraph and claim text" {
  let heading = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"heading\",\"level\":1,\"text\":\"\"}]}"
  assert_true(
    expect_parse_error(heading).message().contains("text must not be empty"),
    msg="empty heading text",
  )
  let paragraph = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"paragraph\",\"text\":\"\"}]}"
  assert_true(
    expect_parse_error(paragraph).message().contains("text must not be empty"),
    msg="empty paragraph text",
  )
  let claim = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"\",\"evidence_ids\":[]}]}"
  assert_true(
    expect_parse_error(claim).message().contains("text must not be empty"),
    msg="empty claim text",
  )
}

///|
test "parse rejects text containing a newline escape" {
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"paragraph\",\"text\":\"a\\nb\"}]}"
  let e = expect_parse_error(json)
  assert_true(e.message().contains("single printable line"), msg=e.message())
}

///|
test "parse rejects an illegal confidence value" {
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"High\",\"blocks\":[]}"
  let e = expect_parse_error(json)
  assert_true(e.message().contains("confidence"), msg=e.message())
}

///|
test "parse rejects an unsupported schema version" {
  let json = "{\"schema_version\":2,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[]}"
  let e = expect_parse_error(json)
  assert_true(e.message().contains("schema_version"), msg=e.message())
}

///|
test "parse rejects a non-integer schema version" {
  let json = "{\"schema_version\":\"1\",\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[]}"
  let e = expect_parse_error(json)
  assert_true(e.message().contains("integer"), msg=e.message())
}

///|
test "parse rejects missing required fields" {
  let no_schema = "{\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[]}"
  assert_true(
    expect_parse_error(no_schema).message().contains("missing required field"),
    msg="missing schema_version",
  )
  let no_blocks = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\"}"
  assert_true(
    expect_parse_error(no_blocks).message().contains("missing required field"),
    msg="missing blocks",
  )
  let no_ids = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"x\"}]}"
  assert_true(
    expect_parse_error(no_ids).message().contains("missing required field"),
    msg="missing evidence_ids",
  )
}

///|
test "parse rejects an empty page_id" {
  let json = "{\"schema_version\":1,\"page_id\":\"\",\"confidence\":\"high\",\"blocks\":[]}"
  let e = expect_parse_error(json)
  assert_true(e.message().contains("page_id"), msg=e.message())
}

///|
test "parse rejects a control character in page_id" {
  let json = "{\"schema_version\":1,\"page_id\":\"p\\u0001\",\"confidence\":\"high\",\"blocks\":[]}"
  let e = expect_parse_error(json)
  assert_true(e.message().contains("single printable line"), msg=e.message())
}

///|
test "parse rejects an unknown block type" {
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"html\",\"text\":\"x\"}]}"
  let e = expect_parse_error(json)
  assert_true(e.message().contains("unknown block type"), msg=e.message())
}

///|
test "parse rejects an unknown block field" {
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"paragraph\",\"text\":\"x\",\"raw\":\"y\"}]}"
  let e = expect_parse_error(json)
  assert_true(e.message().contains("unknown field"), msg=e.message())
}

///|
test "parse rejects an invalid claim kind" {
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"claim\",\"kind\":\"guess\",\"text\":\"x\",\"evidence_ids\":[]}]}"
  let e = expect_parse_error(json)
  assert_true(e.message().contains("claim kind"), msg=e.message())
}

///|
test "parse rejects a non-string evidence id" {
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"x\",\"evidence_ids\":[1]}]}"
  let e = expect_parse_error(json)
  assert_true(e.message().contains("must be a string"), msg=e.message())
}

///|
test "parse rejects an empty evidence id" {
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"x\",\"evidence_ids\":[\"\"]}]}"
  let e = expect_parse_error(json)
  assert_true(e.message().contains("evidence id"), msg=e.message())
}

///|
test "parse preserves a fact with an empty evidence list for the validator" {
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"x\",\"evidence_ids\":[]}]}"
  match @document.PageIr::parse_json(json) {
    Ok(page) =>
      match page.blocks()[0] {
        Claim(c) => {
          assert_true(c.kind() == @document.ClaimKind::Fact, msg="kind kept")
          assert_true(c.evidence_ids().length() == 0, msg="empty ids kept")
        }
        _ => assert_true(false, msg="claim expected")
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "parse rejects blocks that are not an array" {
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":{}}"
  let e = expect_parse_error(json)
  assert_true(e.message().contains("must be an array"), msg=e.message())
}

///|
test "parse rejects malformed JSON syntax" {
  let e = expect_parse_error("{\"schema_version\":1,")
  assert_true(e.message().contains("invalid JSON"), msg=e.message())
}

///|
test "parse rejects trailing content after the JSON value" {
  let e = expect_parse_error(
    "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[]} extra",
  )
  assert_true(e.message().contains("trailing"), msg=e.message())
}

///|
test "parse decodes unicode escapes in text" {
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"low\",\"blocks\":[{\"type\":\"paragraph\",\"text\":\"\\u4e2d\\u6587\"}]}"
  match @document.PageIr::parse_json(json) {
    Ok(page) =>
      match page.blocks()[0] {
        Paragraph(p) => assert_true(p.text() == "中文", msg="unicode escape")
        _ => assert_true(false, msg="paragraph expected")
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "parse decodes a surrogate pair escape" {
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"low\",\"blocks\":[{\"type\":\"paragraph\",\"text\":\"\\ud83d\\ude00\"}]}"
  match @document.PageIr::parse_json(json) {
    Ok(page) =>
      match page.blocks()[0] {
        Paragraph(p) => assert_true(p.text() == "😀", msg="surrogate pair")
        _ => assert_true(false, msg="paragraph expected")
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "parse rejects an invalid string escape" {
  let e = expect_parse_error("{\"schema_version\":1,\"page_id\":\"p\\q\"}")
  assert_true(e.message().contains("invalid JSON"), msg=e.message())
}

///|
test "parse rejects a leading-zero number" {
  let e = expect_parse_error(
    "{\"schema_version\":01,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[]}",
  )
  assert_true(e.message().contains("invalid JSON"), msg=e.message())
}

///|
test "parse rejects 1000 nested arrays instead of overflowing the stack" {
  let mut nested = ""
  let mut i = 0
  while i < 1000 {
    nested = nested + "["
    i = i + 1
  }
  i = 0
  while i < 1000 {
    nested = nested + "]"
    i = i + 1
  }
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":" +
    nested +
    "}"
  let e = expect_parse_error(json)
  assert_true(e.message().contains("nesting depth"), msg=e.message())
}

///|
test "parse rejects 1000 nested objects instead of overflowing the stack" {
  let mut nested = ""
  let mut i = 0
  while i < 1000 {
    nested = nested + "{\"a\":"
    i = i + 1
  }
  nested = nested + "1"
  i = 0
  while i < 1000 {
    nested = nested + "}"
    i = i + 1
  }
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":" +
    nested +
    "}"
  let e = expect_parse_error(json)
  assert_true(e.message().contains("nesting depth"), msg=e.message())
}

///|
test "parse stays within the depth limit below the cap and reports a schema error" {
  let mut nested = ""
  let mut i = 0
  while i < 32 {
    nested = nested + "["
    i = i + 1
  }
  i = 0
  while i < 32 {
    nested = nested + "]"
    i = i + 1
  }
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":" +
    nested +
    "}"
  let e = expect_parse_error(json)
  assert_true(!e.message().contains("nesting depth"), msg=e.message())
  assert_true(e.message().contains("must be a JSON object"), msg=e.message())
}
