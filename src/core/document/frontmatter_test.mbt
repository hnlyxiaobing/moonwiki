// Blackbox L0 tests for system-injected frontmatter and page assembly.

///|
/// Two distinct source paths plus one duplicate, in non-canonical order.
fn duplicate_sources() -> Array[@model.RepoPath] {
  let sources : Array[@model.RepoPath] = []
  sources.push(fixture_path("src/auth/session.ts"))
  sources.push(fixture_path("src/auth/login.ts"))
  sources.push(fixture_path("src/auth/login.ts"))
  sources
}

///|
test "frontmatter has every required field in a fixed order" {
  let ctx = fixture_context(
    "认证模块",
    "modules/auth",
    @document.Confidence::High,
    duplicate_sources(),
  )
  let expected = "---\n" +
    "title: \"认证模块\"\n" +
    "slug: \"modules/auth\"\n" +
    "order: 20\n" +
    "generated_at: \"2026-12-09T10:00:00Z\"\n" +
    "commit: \"abc123\"\n" +
    "model: \"gpt-5-mini\"\n" +
    "language: \"zh\"\n" +
    "confidence: \"high\"\n" +
    "sources:\n" +
    "  - \"src/auth/login.ts\"\n" +
    "  - \"src/auth/session.ts\"\n" +
    "---\n"
  assert_true(
    ctx.render_frontmatter() == expected,
    msg=ctx.render_frontmatter(),
  )
}

///|
test "frontmatter sources are sorted and de-duplicated" {
  let ctx = fixture_context(
    "t",
    "p",
    @document.Confidence::Low,
    duplicate_sources(),
  )
  let sources = ctx.sources()
  assert_true(sources.length() == 2, msg="deduplicated")
  assert_true(sources[0].to_string() == "src/auth/login.ts", msg="sorted first")
  assert_true(
    sources[1].to_string() == "src/auth/session.ts",
    msg="sorted second",
  )
}

///|
test "frontmatter renders an empty source list as []" {
  let empty : Array[@model.RepoPath] = []
  let ctx = fixture_context("t", "p", @document.Confidence::Medium, empty)
  let fm = ctx.render_frontmatter()
  assert_true(fm.contains("sources: []\n"), msg=fm)
}

///|
test "render context getters return the injected metadata" {
  let ctx = fixture_context(
    "认证模块",
    "modules/auth",
    @document.Confidence::High,
    duplicate_sources(),
  )
  assert_true(ctx.title() == "认证模块", msg="title")
  assert_true(ctx.slug().to_string() == "modules/auth", msg="slug")
  assert_true(ctx.order() == 20, msg="order")
  assert_true(ctx.generated_at() == "2026-12-09T10:00:00Z", msg="generated_at")
  assert_true(ctx.commit() == "abc123", msg="commit")
  assert_true(ctx.model() == "gpt-5-mini", msg="model")
  assert_true(ctx.language() == "zh", msg="language")
  assert_true(ctx.confidence() == @document.Confidence::High, msg="confidence")
}

///|
test "render context rejects an empty title" {
  let empty : Array[@model.RepoPath] = []
  match
    @document.RenderContext::make(
      "",
      "p",
      0,
      "now",
      "c",
      "m",
      "zh",
      @document.Confidence::High,
      empty,
    ) {
    Ok(_) => assert_true(false, msg="empty title must be rejected")
    Err(e) => assert_true(e.message().contains("title"), msg=e.message())
  }
}

///|
test "render context rejects an invalid slug" {
  let empty : Array[@model.RepoPath] = []
  match
    @document.RenderContext::make(
      "t",
      "../escape",
      0,
      "now",
      "c",
      "m",
      "zh",
      @document.Confidence::High,
      empty,
    ) {
    Ok(_) => assert_true(false, msg="traversal slug must be rejected")
    Err(e) => assert_true(e.message().contains("slug"), msg=e.message())
  }
}

///|
test "render context rejects empty metadata fields" {
  let empty : Array[@model.RepoPath] = []
  match
    @document.RenderContext::make(
      "t",
      "p",
      0,
      "",
      "c",
      "m",
      "zh",
      @document.Confidence::High,
      empty,
    ) {
    Ok(_) => assert_true(false, msg="empty generated_at")
    Err(e) => assert_true(e.message().contains("generated_at"), msg=e.message())
  }
  match
    @document.RenderContext::make(
      "t",
      "p",
      0,
      "now",
      "",
      "m",
      "zh",
      @document.Confidence::High,
      empty,
    ) {
    Ok(_) => assert_true(false, msg="empty commit")
    Err(e) => assert_true(e.message().contains("commit"), msg=e.message())
  }
  match
    @document.RenderContext::make(
      "t",
      "p",
      0,
      "now",
      "c",
      "",
      "zh",
      @document.Confidence::High,
      empty,
    ) {
    Ok(_) => assert_true(false, msg="empty model")
    Err(e) => assert_true(e.message().contains("model"), msg=e.message())
  }
  match
    @document.RenderContext::make(
      "t",
      "p",
      0,
      "now",
      "c",
      "m",
      "",
      @document.Confidence::High,
      empty,
    ) {
    Ok(_) => assert_true(false, msg="empty language")
    Err(e) => assert_true(e.message().contains("language"), msg=e.message())
  }
}

///|
test "render context rejects a control character in metadata" {
  let empty : Array[@model.RepoPath] = []
  match
    @document.RenderContext::make(
      "a\nb",
      "p",
      0,
      "now",
      "c",
      "m",
      "zh",
      @document.Confidence::High,
      empty,
    ) {
    Ok(_) => assert_true(false, msg="multiline title must be rejected")
    Err(e) =>
      assert_true(
        e.message().contains("single printable line"),
        msg=e.message(),
      )
  }
}

///|
test "frontmatter quotes embedded quotes and backslashes" {
  let empty : Array[@model.RepoPath] = []
  let ctx = fixture_context("a\"b\\c", "p", @document.Confidence::Low, empty)
  let lines : Array[StringView] = ctx.render_frontmatter().split("\n").collect()
  let title_line : String = lines[1].to_owned()
  assert_true(title_line == "title: \"a\\\"b\\\\c\"", msg=title_line)
}

///|
test "render page is frontmatter, one blank line, then the body" {
  let ctx = fixture_context(
    "认证模块",
    "modules/auth",
    @document.Confidence::High,
    duplicate_sources(),
  )
  let page = fixture_page()
  let rendered = ctx.render_page(page)
  assert_true(
    rendered == ctx.render_frontmatter() + "\n" + page.render_body(),
    msg="page assembly",
  )
  assert_true(rendered.has_prefix("---\n"), msg="starts with frontmatter")
  assert_true(
    rendered.contains("\n\n## 职责\n"),
    msg="blank line before body",
  )
}

///|
test "model IR cannot override system-injected frontmatter" {
  let ctx = fixture_context(
    "系统标题",
    "system/slug",
    @document.Confidence::Low,
    duplicate_sources(),
  )
  let first = fixture_page()
  let second_json = "{\"schema_version\":1,\"page_id\":\"other/page\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"职责\"}," +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"登录由 AuthService.login 发起。\",\"evidence_ids\":[\"ev_0001\"]}," +
    "{\"type\":\"claim\",\"kind\":\"inference\",\"text\":\"可能用于内部部署。\",\"evidence_ids\":[]}," +
    "{\"type\":\"paragraph\",\"text\":\"纯文本段落\"}]}"
  let second = match @document.PageIr::parse_json(second_json) {
    Ok(p) => p
    Err(e) => abort("test fixture: legal IR rejected: " + e.message())
  }
  assert_true(
    ctx.render_page(first) == ctx.render_page(second),
    msg="page_id/confidence must not leak into frontmatter or body",
  )
  assert_true(
    ctx.render_frontmatter().contains("confidence: \"low\""),
    msg="frontmatter confidence comes from the context",
  )
}

///|
test "render context rejects control characters in slug" {
  let empty : Array[@model.RepoPath] = []
  let newline_slug = "a" + '\u000A'.to_string() + "b"
  // Upstream RepoPath intentionally allows a newline, so this layer must guard.
  match @model.RepoPath::parse(newline_slug) {
    Ok(_) => ()
    Err(e) =>
      assert_true(
        false,
        msg="fixture: RepoPath should accept a newline: " + e.message(),
      )
  }
  let bad_slugs : Array[String] = [
    newline_slug,
    "a" + '\u0009'.to_string() + "b",
    "a" + '\u007F'.to_string() + "b",
    "a" + '\u2028'.to_string() + "b",
  ]
  for slug in bad_slugs {
    match
      @document.RenderContext::make(
        "t",
        slug,
        0,
        "now",
        "c",
        "m",
        "zh",
        @document.Confidence::High,
        empty,
      ) {
      Ok(_) =>
        assert_true(false, msg="control character in slug must be rejected")
      Err(e) => {
        assert_true(e.message().contains("slug"), msg=e.message())
        assert_true(
          e.message().contains("single printable line"),
          msg=e.message(),
        )
      }
    }
  }
}

///|
test "render context rejects control characters in sources" {
  let bad_paths : Array[String] = [
    "src/a" + '\u000A'.to_string() + "b.mbt",
    "src/a" + '\u0009'.to_string() + "b.mbt",
    "src/a" + '\u007F'.to_string() + "b.mbt",
    "src/a" + '\u2028'.to_string() + "b.mbt",
  ]
  for raw in bad_paths {
    let path = match @model.RepoPath::parse(raw) {
      Ok(p) => p
      Err(e) =>
        abort("test fixture: RepoPath rejected a fixture path: " + e.message())
    }
    let sources : Array[@model.RepoPath] = [path]
    match
      @document.RenderContext::make(
        "t",
        "p",
        0,
        "now",
        "c",
        "m",
        "zh",
        @document.Confidence::High,
        sources,
      ) {
      Ok(_) =>
        assert_true(false, msg="control character in sources must be rejected")
      Err(e) => {
        assert_true(e.message().contains("sources"), msg=e.message())
        assert_true(
          e.message().contains("single printable line"),
          msg=e.message(),
        )
      }
    }
  }
}

///|
test "frontmatter output contains no control characters or Unicode line breaks" {
  let ctx = fixture_context(
    "认证模块",
    "modules/auth",
    @document.Confidence::High,
    duplicate_sources(),
  )
  let fm = ctx.render_frontmatter()
  let mut bad = false
  for c in fm {
    let code = c.to_int()
    let is_line_feed = code == 10
    if !is_line_feed &&
      (
        code < 32 ||
        (code >= 127 && code <= 159) ||
        code == 0x2028 ||
        code == 0x2029
      ) {
      bad = true
    }
  }
  assert_true(!bad, msg="frontmatter must contain only LF line breaks")
}
