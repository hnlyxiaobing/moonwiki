// Blackbox L0 regressions for the G3 major fix on rendered-link validation.
//
// The previous scanner treated every `>` as raw HTML, which rejected the
// inference blockquote (`> 推断：...`, product spec §8.2) and Mermaid arrows
// (`-->`). Detection is now limited to real HTML tag openers. The same change
// keeps credentials out of URLs by rejecting userinfo in absolute targets.

///|
test "inference blockquote is not treated as raw HTML" {
  let report = @document.validate_markdown_links(
    "> 推断：该模块可能通过环境变量读取超时配置，但未找到显式读取代码。",
    [],
  )
  assert_true(report.is_ok(), msg=report.render())
}

///|
test "mermaid arrows in a fenced block are not treated as raw HTML" {
  let markdown = "```mermaid\nflowchart TD\n  A --> B\n  B --> C\n```"
  let report = @document.validate_markdown_links(markdown, [])
  assert_true(report.is_ok(), msg=report.render())
}

///|
test "plain comparison operators are not treated as raw HTML" {
  let report = @document.validate_markdown_links("1 < 2 and 3 > 2 and a < b", [])
  assert_true(report.is_ok(), msg=report.render())
}

///|
test "real HTML tag openers are still rejected" {
  let samples : Array[String] = [
    "<script>alert(1)</script>", "<img src=\"https://evil/x.png\">", "<a href=\"https://evil/\">x</a>",
    "<!-- hidden comment -->", "</div>",
  ]
  for sample in samples {
    let report = @document.validate_markdown_links(sample, [])
    assert_true(link_has_unsafe(report), msg=sample + " => " + report.render())
    assert_true(report.render().contains("raw HTML"), msg=report.render())
  }
}

///|
test "javascript and data URI targets are still rejected" {
  let allow_all : Array[String] = ["javascript:alert(1)", "data:text/html,x"]
  let samples : Array[String] = [
    "[a](javascript:alert(1))", "[a](data:text/html,x)",
  ]
  for sample in samples {
    let report = @document.validate_markdown_links(sample, allow_all)
    assert_true(link_has_unsafe(report), msg=sample + " => " + report.render())
  }
}

///|
test "remote base rejects userinfo credentials" {
  let bad_bases : Array[String] = [
    "https://token@github.com/o/r/blob", "https://user:secret@github.com/o/r/blob",
  ]
  for base in bad_bases {
    match
      @document.LinkResolver::make(
        @document.SourceLinkMode::Remote,
        commit="abc123",
        remote_base=base,
      ) {
      Ok(_) =>
        assert_true(false, msg="userinfo in remote base must be rejected")
      Err(e) => assert_true(e.message().contains("userinfo"), msg=e.message())
    }
  }
}

///|
test "allowlisted userinfo URL is still rejected" {
  let target = "https://user:secret@host/x"
  let report = @document.validate_markdown_links("[a](" + target + ")", [target])
  assert_true(link_has_unsafe(report), msg=report.render())
  assert_true(report.render().contains("userinfo"), msg=report.render())
}
