// Blackbox L0 tests for source-link resolution and rendered-link validation.

///|
/// Evidence fixture anchored at `src/auth/login.ts:L42-L78`.
fn link_evidence() -> @model.Evidence {
  match
    @model.Evidence::make(
      "ev_1",
      fixture_path("src/auth/login.ts"),
      42,
      78,
      "h-login",
      "ex-1",
    ) {
    Ok(e) => e
    Err(e) => abort("test fixture: invalid evidence: " + e.message())
  }
}

///|
/// True when the report contains any issue with the unsafe-link code.
fn link_has_unsafe(report : @document.ValidationReport) -> Bool {
  for issue in report.errors() {
    if issue.code() == @document.ValidationCode::UnsafeLink {
      return true
    }
  }
  false
}

///|
test "source link mode parse accepts the three canonical spellings" {
  match @document.SourceLinkMode::parse("relative") {
    Ok(m) => assert_true(m.to_string() == "relative", msg="relative")
    Err(e) => assert_true(false, msg=e.message())
  }
  match @document.SourceLinkMode::parse("remote") {
    Ok(m) => assert_true(m.to_string() == "remote", msg="remote")
    Err(e) => assert_true(false, msg=e.message())
  }
  match @document.SourceLinkMode::parse("none") {
    Ok(m) => assert_true(m.to_string() == "none", msg="none")
    Err(e) => assert_true(false, msg=e.message())
  }
  match @document.SourceLinkMode::parse("Remote") {
    Ok(_) => assert_true(false, msg="non-canonical mode must be rejected")
    Err(e) =>
      assert_true(e.message().contains("source link mode"), msg=e.message())
  }
}

///|
test "relative resolver emits the readable label and a relative href" {
  let resolver = match
    @document.LinkResolver::make(@document.SourceLinkMode::Relative) {
    Ok(r) => r
    Err(e) => abort("test fixture: resolver rejected: " + e.message())
  }
  match resolver.resolve(link_evidence()) {
    Ok(citation) => {
      assert_true(citation.label() == "src/auth/login.ts:L42-L78", msg="label")
      assert_true(
        citation.href() == Some("../src/auth/login.ts#L42-L78"),
        msg="href",
      )
      assert_true(
        citation.render() ==
        "[src/auth/login.ts:L42-L78](../src/auth/login.ts#L42-L78)",
        msg=citation.render(),
      )
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "relative resolver normalizes the caller-supplied prefix" {
  let resolver = match
    @document.LinkResolver::make(
      @document.SourceLinkMode::Relative,
      relative_prefix="sources",
    ) {
    Ok(r) => r
    Err(e) => abort("test fixture: resolver rejected: " + e.message())
  }
  match resolver.resolve(link_evidence()) {
    Ok(citation) =>
      assert_true(
        citation.href() == Some("sources/src/auth/login.ts#L42-L78"),
        msg="prefix must gain a trailing slash",
      )
    Err(e) => assert_true(false, msg=e.message())
  }
  let rooted = match
    @document.LinkResolver::make(
      @document.SourceLinkMode::Relative,
      relative_prefix="",
    ) {
    Ok(r) => r
    Err(e) => abort("test fixture: resolver rejected: " + e.message())
  }
  match rooted.resolve(link_evidence()) {
    Ok(citation) =>
      assert_true(
        citation.href() == Some("src/auth/login.ts#L42-L78"),
        msg="empty prefix keeps the path",
      )
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "relative source prefix follows output and page directory depth" {
  assert_true(
    @document.relative_source_prefix(1, 1) == "../../",
    msg="default wiki/overview/overview.md climbs two levels",
  )
  assert_true(
    @document.relative_source_prefix(2, 3) == "../../../../../",
    msg="nested --out wiki/v2 plus modules/packages/a climbs five levels",
  )
  assert_true(
    @document.relative_source_prefix(0, 0) == "../",
    msg="depth is clamped to at least one level",
  )
  assert_true(
    @document.relative_source_prefix(-3, 1) == "../",
    msg="negative depth is treated as zero",
  )
}

///|
test "remote resolver binds the resolved commit into the href" {
  let resolver = match
    @document.LinkResolver::make(
      @document.SourceLinkMode::Remote,
      commit="abc123",
      remote_base="https://github.com/hnlyxiaobing/moonwiki/blob/",
    ) {
    Ok(r) => r
    Err(e) => abort("test fixture: resolver rejected: " + e.message())
  }
  match resolver.resolve(link_evidence()) {
    Ok(citation) => {
      assert_true(
        citation.href() ==
        Some(
          "https://github.com/hnlyxiaobing/moonwiki/blob/abc123/src/auth/login.ts#L42-L78",
        ),
        msg="commit must be bound into the href",
      )
      assert_true(
        citation
        .render()
        .contains("https://github.com/hnlyxiaobing/moonwiki/blob/abc123/"),
        msg=citation.render(),
      )
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "remote resolver rejects a missing commit" {
  match
    @document.LinkResolver::make(
      @document.SourceLinkMode::Remote,
      remote_base="https://github.com/o/r/blob",
    ) {
    Ok(_) => assert_true(false, msg="remote without commit must be rejected")
    Err(e) => assert_true(e.message().contains("require"), msg=e.message())
  }
}

///|
test "disabled links keep the readable path:Lx-Ly text only" {
  let resolver = match
    @document.LinkResolver::make(@document.SourceLinkMode::NoLinks) {
    Ok(r) => r
    Err(e) => abort("test fixture: resolver rejected: " + e.message())
  }
  match resolver.resolve(link_evidence()) {
    Ok(citation) => {
      assert_true(citation.href() is None, msg="no href")
      assert_true(
        citation.render() == "src/auth/login.ts:L42-L78",
        msg=citation.render(),
      )
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "resolver rejects dangerous remote bases and prefixes" {
  let bad_bases : Array[String] = [
    "javascript:alert(1)", "data:text/html;base64,PHNjcmlwdD4=", "https://e/<script>",
    "//evil.example/x", "github.com/o/r",
  ]
  for base in bad_bases {
    match
      @document.LinkResolver::make(
        @document.SourceLinkMode::Remote,
        commit="abc123",
        remote_base=base,
      ) {
      Ok(_) => assert_true(false, msg="unsafe remote base must be rejected")
      Err(_) => ()
    }
  }
  match
    @document.LinkResolver::make(
      @document.SourceLinkMode::Relative,
      relative_prefix="javascript:alert(1)",
    ) {
    Ok(_) => assert_true(false, msg="scheme prefix must be rejected")
    Err(e) => assert_true(e.message().contains("unsafe link"), msg=e.message())
  }
}

///|
test "resolver re-validates the generated href for odd source paths" {
  let spaced = match
    @model.Evidence::make(
      "ev_space",
      fixture_path("src/a b.mbt"),
      1,
      2,
      "h",
      "ex",
    ) {
    Ok(e) => e
    Err(e) => abort("test fixture: invalid evidence: " + e.message())
  }
  let resolver = match
    @document.LinkResolver::make(@document.SourceLinkMode::Relative) {
    Ok(r) => r
    Err(e) => abort("test fixture: resolver rejected: " + e.message())
  }
  match resolver.resolve(spaced) {
    Ok(_) => assert_true(false, msg="whitespace href must be rejected")
    Err(e) => assert_true(e.message().contains("unsafe link"), msg=e.message())
  }
}

///|
test "markdown link validation accepts a resolver-produced link" {
  let markdown = "[src/auth/login.ts:L42-L78](../src/auth/login.ts#L42-L78)"
  let report = @document.validate_markdown_links(markdown, [
    "../src/auth/login.ts#L42-L78",
  ])
  assert_true(report.is_ok(), msg=report.render())
}

///|
test "markdown link validation rejects javascript, data and uppercase schemes" {
  let allow_all : Array[String] = [
    "javascript:alert(1)", "JAVASCRIPT:alert(1)", "data:text/html,x",
  ]
  let samples : Array[String] = [
    "[a](javascript:alert(1))", "[a](JAVASCRIPT:alert(1))", "[a](data:text/html,x)",
  ]
  for sample in samples {
    let report = @document.validate_markdown_links(sample, allow_all)
    assert_true(link_has_unsafe(report), msg=sample + " => " + report.render())
  }
}

///|
test "markdown link validation rejects raw HTML and remote images" {
  let html = @document.validate_markdown_links(
    "text <img src=\"https://evil/x.png\"> text",
    [],
  )
  assert_true(link_has_unsafe(html), msg=html.render())
  let image = @document.validate_markdown_links(
    "![x](https://cdn.example/x.png)",
    ["https://cdn.example/x.png"],
  )
  assert_true(link_has_unsafe(image), msg=image.render())
  assert_true(image.render().contains("image syntax"), msg=image.render())
}

///|
test "markdown link validation rejects model-created links outside the allowlist" {
  let report = @document.validate_markdown_links(
    "see [docs](https://model.example/invented)",
    ["../src/auth/login.ts#L42-L78"],
  )
  assert_true(link_has_unsafe(report), msg=report.render())
  assert_true(report.render().contains("allowlist"), msg=report.render())
}

///|
test "markdown link validation rejects an unterminated link" {
  let report = @document.validate_markdown_links("[a](https://e/x", [])
  assert_true(link_has_unsafe(report), msg=report.render())
  assert_true(report.render().contains("unterminated"), msg=report.render())
}

///|
test "markdown link validation is deterministic" {
  let markdown = "[a](../x) ![y](https://e/y.png) <b>"
  let first = @document.validate_markdown_links(markdown, ["../x"])
  let second = @document.validate_markdown_links(markdown, ["../x"])
  assert_true(first == second, msg="same input must yield an Eq report")
  assert_true(first.render() == second.render(), msg="same render")
  assert_true(!first.is_ok(), msg="images and raw HTML are blocking")
}

///|
test "fenced code blocks are not treated as markup" {
  let markdown = "# T\n\n```rust\nlet v: Vec<T> = vec![1];\nlet s = ![a](x);\nlet l = [a](y);\n```\n\nDone."
  let report = @document.validate_markdown_links(markdown, [])
  assert_true(report.is_ok(), msg=report.render())
}

///|
test "raw HTML outside a fenced code block is still rejected" {
  let markdown = "# T\n\n```rust\nlet v: Vec<T> = vec![1];\n```\n\n<script>alert(1)</script>"
  let report = @document.validate_markdown_links(markdown, [])
  assert_true(link_has_unsafe(report), msg=report.render())
  assert_true(report.render().contains("raw HTML"), msg=report.render())
}
