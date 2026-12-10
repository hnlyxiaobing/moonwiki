// Blackbox L0 tests for deterministic Markdown rendering.

///|
/// Build a JSON document with a single paragraph block.
fn paragraph_json(text : String) -> String {
  "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"paragraph\",\"text\":\"" +
  text +
  "\"}]}"
}

///|
/// Parse a fixture and return its rendered body.
fn body_of(json : String) -> String {
  match @document.PageIr::parse_json(json) {
    Ok(page) => page.render_body()
    Err(e) => abort("test fixture: legal IR rejected: " + e.message())
  }
}

///|
test "render body separates blocks with one blank line and ends with a newline" {
  let body = fixture_page().render_body()
  assert_true(
    body ==
    "## 职责\n\n登录由 AuthService\\.login 发起。\n\n> 推断：可能用于内部部署。\n\n纯文本段落\n",
    msg=body,
  )
}

///|
test "render body maps heading levels to the exact number of hashes" {
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"heading\",\"level\":1,\"text\":\"H1\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"H2\"}," +
    "{\"type\":\"heading\",\"level\":3,\"text\":\"H3\"}," +
    "{\"type\":\"heading\",\"level\":4,\"text\":\"H4\"}," +
    "{\"type\":\"heading\",\"level\":5,\"text\":\"H5\"}," +
    "{\"type\":\"heading\",\"level\":6,\"text\":\"H6\"}]}"
  let lines : Array[StringView] = body_of(json).split("\n").collect()
  let mut level = 1
  while level <= 6 {
    let expected = "#".repeat(level) + " H" + level.to_string()
    let actual : String = lines[(level - 1) * 2].to_owned()
    assert_true(actual == expected, msg="level " + level.to_string())
    level = level + 1
  }
  assert_true(
    lines.length() == 12,
    msg="six lines plus five separators plus final",
  )
}

///|
test "render body marks an inference but not a fact" {
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"确定的事\",\"evidence_ids\":[\"ev_1\"]}," +
    "{\"type\":\"claim\",\"kind\":\"inference\",\"text\":\"猜测的事\",\"evidence_ids\":[]}]}"
  let body = body_of(json)
  assert_true(body.contains("确定的事"), msg="fact body")
  assert_true(body.contains("> 推断：猜测的事"), msg="inference marker")
}

///|
test "render body never emits raw HTML" {
  let json = paragraph_json("<script>alert(1)</script>")
  let body = body_of(json)
  assert_true(!body.contains("<"), msg=body)
  assert_true(!body.contains(">"), msg=body)
  assert_true(body.contains("&lt;script&gt;"), msg=body)
}

///|
test "render body neutralizes links, images and dangerous URI schemes" {
  let json = paragraph_json(
    "![x](javascript:alert(1)) [y](data:text/html) ![z](https://e/x.png)",
  )
  let body = body_of(json)
  assert_true(!body.contains("!["), msg=body)
  assert_true(!body.contains("]("), msg=body)
  assert_true(!body.contains("javascript:"), msg=body)
  assert_true(!body.contains("data:"), msg=body)
  assert_true(!body.contains("https://"), msg=body)
}

///|
test "render body escapes inline markdown control characters" {
  let json = paragraph_json("# not a heading *bold* `code`")
  let body = body_of(json)
  assert_true(
    body.contains("\\# not a heading \\*bold\\* \\`code\\`"),
    msg=body,
  )
}

///|
test "render body is byte-identical across repeated renders" {
  let page = fixture_page()
  let first = page.render_body()
  let second = page.render_body()
  assert_true(first == second, msg="same PageIr must render identically")
  let reparsed = fixture_page()
  assert_true(
    reparsed.render_body() == first,
    msg="same JSON must render identically",
  )
}

///|
test "render body renders an empty block list as the empty string" {
  let json = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"low\",\"blocks\":[]}"
  assert_true(body_of(json) == "", msg="empty body")
}

///|
test "render body escapes a trailing backslash deterministically" {
  let json = paragraph_json("path\\\\to\\\\file")
  let body = body_of(json)
  assert_true(body == "path\\\\to\\\\file\n", msg=body)
}
