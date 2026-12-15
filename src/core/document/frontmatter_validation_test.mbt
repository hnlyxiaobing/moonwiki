// Blackbox L0 tests for frontmatter validation against the system context.

///|
/// The fixture context used by every frontmatter test.
fn fm_context() -> @document.RenderContext {
  fixture_context(
    "认证模块",
    "modules/auth",
    @document.Confidence::High,
    duplicate_sources(),
  )
}

///|
/// The canonical source strings of the fixture context.
fn fm_sources(context : @document.RenderContext) -> Array[String] {
  let out : Array[String] = []
  for source in context.sources() {
    out.push(source.to_string())
  }
  out
}

///|
/// A draft that exactly confirms the fixture context.
fn fm_valid_draft(
  context : @document.RenderContext,
) -> @document.FrontmatterDraft {
  @document.FrontmatterDraft::{
    title: Some(context.title()),
    slug: Some(context.slug().to_string()),
    order: Some(context.order().to_string()),
    generated_at: Some(context.generated_at()),
    commit: Some(context.commit()),
    model: Some(context.model()),
    language: Some(context.language()),
    confidence: Some(context.confidence().to_string()),
    sources: Some(fm_sources(context)),
    extra_fields: [],
  }
}

///|
/// True when the report contains an error with the given code.
fn fm_has_error(
  report : @document.ValidationReport,
  code : @document.ValidationCode,
) -> Bool {
  for issue in report.errors() {
    if issue.code() == code {
      return true
    }
  }
  false
}

///|
test "frontmatter validation accepts a draft matching the system context" {
  let context = fm_context()
  let report = @document.validate_frontmatter(fm_valid_draft(context), context)
  assert_true(report.is_ok(), msg=report.render())
  assert_true(report.warnings().length() == 0, msg="no warnings")
}

///|
test "frontmatter validation rejects missing required fields" {
  let context = fm_context()
  let draft = @document.FrontmatterDraft::{
    title: None,
    slug: None,
    order: None,
    generated_at: None,
    commit: None,
    model: None,
    language: None,
    confidence: None,
    sources: None,
    extra_fields: [],
  }
  let report = @document.validate_frontmatter(draft, context)
  assert_true(
    fm_has_error(report, @document.ValidationCode::FrontmatterMissingField),
    msg=report.render(),
  )
  assert_true(report.errors().length() == 9, msg=report.render())
  assert_true(
    report.errors()[0].location() == "frontmatter.title",
    msg=report.render(),
  )
  assert_true(
    report.errors()[8].location() == "frontmatter.sources",
    msg=report.render(),
  )
}

///|
test "frontmatter validation rejects a non-integer and a negative order" {
  let context = fm_context()
  let type_draft = @document.FrontmatterDraft::{
    title: Some(context.title()),
    slug: Some(context.slug().to_string()),
    order: Some("twenty"),
    generated_at: Some(context.generated_at()),
    commit: Some(context.commit()),
    model: Some(context.model()),
    language: Some(context.language()),
    confidence: Some(context.confidence().to_string()),
    sources: Some(fm_sources(context)),
    extra_fields: [],
  }
  let type_report = @document.validate_frontmatter(type_draft, context)
  assert_true(
    fm_has_error(type_report, @document.ValidationCode::FrontmatterTypeMismatch),
    msg=type_report.render(),
  )
  let negative = @document.FrontmatterDraft::{
    title: Some(context.title()),
    slug: Some(context.slug().to_string()),
    order: Some("-1"),
    generated_at: Some(context.generated_at()),
    commit: Some(context.commit()),
    model: Some(context.model()),
    language: Some(context.language()),
    confidence: Some(context.confidence().to_string()),
    sources: Some(fm_sources(context)),
    extra_fields: [],
  }
  let value_report = @document.validate_frontmatter(negative, context)
  assert_true(
    fm_has_error(
      value_report,
      @document.ValidationCode::FrontmatterInvalidValue,
    ),
    msg=value_report.render(),
  )
  assert_true(
    value_report.render().contains("negative"),
    msg=value_report.render(),
  )
}

///|
test "frontmatter validation rejects an illegal generated_at" {
  let context = fm_context()
  let bad_values : Array[String] = [
    "2026-12-09", "2026-12-09T10:00:00+08:00", "2026-13-09T10:00:00Z", "2026-12-32T10:00:00Z",
    "2026-12-09T24:00:00Z", "2026-12-09 10:00:00Z",
  ]
  for bad in bad_values {
    let draft = @document.FrontmatterDraft::{
      title: Some(context.title()),
      slug: Some(context.slug().to_string()),
      order: Some(context.order().to_string()),
      generated_at: Some(bad),
      commit: Some(context.commit()),
      model: Some(context.model()),
      language: Some(context.language()),
      confidence: Some(context.confidence().to_string()),
      sources: Some(fm_sources(context)),
      extra_fields: [],
    }
    let report = @document.validate_frontmatter(draft, context)
    assert_true(
      fm_has_error(report, @document.ValidationCode::FrontmatterInvalidValue),
      msg=bad + " => " + report.render(),
    )
  }
}

///|
test "frontmatter validation rejects an illegal slug" {
  let context = fm_context()
  let bad_slugs : Array[String] = [
    "../escape",
    "a\\b",
    "a" + '\u000A'.to_string() + "b",
    "",
  ]
  for bad in bad_slugs {
    let draft = @document.FrontmatterDraft::{
      title: Some(context.title()),
      slug: Some(bad),
      order: Some(context.order().to_string()),
      generated_at: Some(context.generated_at()),
      commit: Some(context.commit()),
      model: Some(context.model()),
      language: Some(context.language()),
      confidence: Some(context.confidence().to_string()),
      sources: Some(fm_sources(context)),
      extra_fields: [],
    }
    let report = @document.validate_frontmatter(draft, context)
    assert_true(
      fm_has_error(report, @document.ValidationCode::FrontmatterInvalidValue),
      msg=bad + " => " + report.render(),
    )
    assert_true(
      report.errors()[0].location() == "frontmatter.slug",
      msg=report.render(),
    )
  }
}

///|
test "frontmatter validation rejects a non-canonical confidence" {
  let context = fm_context()
  let draft = @document.FrontmatterDraft::{
    title: Some(context.title()),
    slug: Some(context.slug().to_string()),
    order: Some(context.order().to_string()),
    generated_at: Some(context.generated_at()),
    commit: Some(context.commit()),
    model: Some(context.model()),
    language: Some(context.language()),
    confidence: Some("High"),
    sources: Some(fm_sources(context)),
    extra_fields: [],
  }
  let report = @document.validate_frontmatter(draft, context)
  assert_true(
    fm_has_error(report, @document.ValidationCode::FrontmatterInvalidValue),
    msg=report.render(),
  )
}

///|
test "frontmatter validation rejects unsorted and duplicated sources" {
  let context = fm_context()
  let unsorted = @document.FrontmatterDraft::{
    title: Some(context.title()),
    slug: Some(context.slug().to_string()),
    order: Some(context.order().to_string()),
    generated_at: Some(context.generated_at()),
    commit: Some(context.commit()),
    model: Some(context.model()),
    language: Some(context.language()),
    confidence: Some(context.confidence().to_string()),
    sources: Some(["src/auth/session.ts", "src/auth/login.ts"]),
    extra_fields: [],
  }
  let unsorted_report = @document.validate_frontmatter(unsorted, context)
  assert_true(
    fm_has_error(
      unsorted_report,
      @document.ValidationCode::FrontmatterSourcesNotCanonical,
    ),
    msg=unsorted_report.render(),
  )
  let duplicate = @document.FrontmatterDraft::{
    title: Some(context.title()),
    slug: Some(context.slug().to_string()),
    order: Some(context.order().to_string()),
    generated_at: Some(context.generated_at()),
    commit: Some(context.commit()),
    model: Some(context.model()),
    language: Some(context.language()),
    confidence: Some(context.confidence().to_string()),
    sources: Some(["src/auth/login.ts", "src/auth/login.ts"]),
    extra_fields: [],
  }
  let duplicate_report = @document.validate_frontmatter(duplicate, context)
  assert_true(
    fm_has_error(
      duplicate_report,
      @document.ValidationCode::FrontmatterSourcesNotCanonical,
    ),
    msg=duplicate_report.render(),
  )
}

///|
test "frontmatter validation rejects a model override of a system field" {
  let context = fm_context()
  let draft = @document.FrontmatterDraft::{
    title: Some("模型标题"),
    slug: Some(context.slug().to_string()),
    order: Some(context.order().to_string()),
    generated_at: Some(context.generated_at()),
    commit: Some("deadbeef"),
    model: Some(context.model()),
    language: Some(context.language()),
    confidence: Some("low"),
    sources: Some(fm_sources(context)),
    extra_fields: [],
  }
  let report = @document.validate_frontmatter(draft, context)
  assert_true(
    fm_has_error(report, @document.ValidationCode::FrontmatterSystemOverride),
    msg=report.render(),
  )
  assert_true(report.errors().length() == 3, msg=report.render())
  assert_true(
    report.errors()[0].location() == "frontmatter.title",
    msg=report.render(),
  )
  assert_true(
    report.errors()[1].location() == "frontmatter.commit",
    msg=report.render(),
  )
  assert_true(
    report.errors()[2].location() == "frontmatter.confidence",
    msg=report.render(),
  )
}

///|
test "frontmatter validation rejects unknown extra fields" {
  let context = fm_context()
  let draft = @document.FrontmatterDraft::{
    title: Some(context.title()),
    slug: Some(context.slug().to_string()),
    order: Some(context.order().to_string()),
    generated_at: Some(context.generated_at()),
    commit: Some(context.commit()),
    model: Some(context.model()),
    language: Some(context.language()),
    confidence: Some(context.confidence().to_string()),
    sources: Some(fm_sources(context)),
    extra_fields: ["base_url", "api_key_env"],
  }
  let report = @document.validate_frontmatter(draft, context)
  assert_true(
    fm_has_error(report, @document.ValidationCode::FrontmatterUnknownField),
    msg=report.render(),
  )
  assert_true(
    report.errors()[0].location() == "frontmatter.base_url",
    msg=report.render(),
  )
}

///|
test "frontmatter validation is deterministic for the same inputs" {
  let context = fm_context()
  let draft = fm_valid_draft(context)
  let first = @document.validate_frontmatter(draft, context)
  let second = @document.validate_frontmatter(draft, context)
  assert_true(first == second, msg="same input must yield an Eq report")
  assert_true(first.render() == second.render(), msg="same render")
}

///|
test "rendered frontmatter round-trips the canonical renderer under strict and shape validation" {
  let context = fm_context()
  let markdown = context.render_frontmatter() + "\n# 正文\n\nbody\n"
  let strict = @document.validate_rendered_frontmatter(markdown, context)
  assert_true(strict.is_ok(), msg=strict.render())
  let shape = @document.validate_rendered_frontmatter_shape(markdown)
  assert_true(shape.is_ok(), msg=shape.render())
  let optional = @document.validate_rendered_frontmatter_if_present_shape(
    markdown,
  )
  assert_true(optional.is_ok(), msg=optional.render())
  assert_true(
    @document.validate_rendered_frontmatter(markdown, context) == strict,
    msg="deterministic report",
  )
}

///|
test "rendered frontmatter canonical sources use path code-unit order" {
  let context = fixture_context(
    "Demo",
    "overview",
    @document.Confidence::High,
    [fixture_path("README.md"), fixture_path("a.mbt"), fixture_path("z.mbt")],
  )
  let markdown = context.render_frontmatter() + "\n# Demo\n"
  assert_true(
    markdown.contains("  - \"README.md\"\n  - \"a.mbt\"\n  - \"z.mbt\""),
    msg=markdown,
  )
  let report = @document.validate_rendered_frontmatter(markdown, context)
  assert_true(report.is_ok(), msg=report.render())
}

///|
test "rendered frontmatter strict check catches system overrides that shape accepts" {
  let context = fm_context()
  let other = fixture_context(
    "其他标题",
    "modules/auth",
    @document.Confidence::High,
    duplicate_sources(),
  )
  let markdown = other.render_frontmatter() + "\n# 正文\n"
  assert_true(
    @document.validate_rendered_frontmatter_shape(markdown).is_ok(),
    msg="shape validation ignores the system context",
  )
  let report = @document.validate_rendered_frontmatter(markdown, context)
  assert_true(
    fm_has_error(report, @document.ValidationCode::FrontmatterSystemOverride),
    msg=report.render(),
  )
}

///|
test "rendered frontmatter parser handles escaped quotes and backslashes" {
  let context = fixture_context(
    "a\"b\\c",
    "modules/auth",
    @document.Confidence::Low,
    duplicate_sources(),
  )
  let markdown = context.render_frontmatter() + "\nbody\n"
  let report = @document.validate_rendered_frontmatter(markdown, context)
  assert_true(report.is_ok(), msg=report.render())
}

///|
test "rendered frontmatter rejects a missing or unterminated block" {
  let context = fm_context()
  let missing = @document.validate_rendered_frontmatter("# Body\n", context)
  assert_true(
    fm_has_error(missing, @document.ValidationCode::FrontmatterMalformed),
    msg=missing.render(),
  )
  assert_true(
    @document.validate_rendered_frontmatter_if_present_shape("# Body\n").is_ok(),
    msg="if_present ignores absent frontmatter",
  )
  let unterminated_md = "---\ntitle: \"x\"\n"
  let unterminated = @document.validate_rendered_frontmatter_shape(
    unterminated_md,
  )
  assert_true(
    fm_has_error(unterminated, @document.ValidationCode::FrontmatterMalformed),
    msg=unterminated.render(),
  )
  assert_true(
    !@document.validate_rendered_frontmatter_if_present_shape(unterminated_md).is_ok(),
    msg="if_present still reports an unterminated block",
  )
  let shape_missing = @document.validate_rendered_frontmatter_shape("# Body\n")
  assert_true(
    fm_has_error(shape_missing, @document.ValidationCode::FrontmatterMalformed),
    msg="shape check requires the block",
  )
}

///|
test "rendered frontmatter reports missing fields and unknown keys" {
  let minimal = "---\ntitle: \"T\"\n---\n# Body\n"
  let report = @document.validate_rendered_frontmatter_shape(minimal)
  assert_true(
    fm_has_error(report, @document.ValidationCode::FrontmatterMissingField),
    msg=report.render(),
  )
  assert_true(report.errors().length() == 8, msg=report.render())
  let unknown = "---\ntitle: \"T\"\nslug: \"p\"\norder: 1\n" +
    "generated_at: \"2026-12-09T10:00:00Z\"\ncommit: \"abc\"\nmodel: \"m\"\n" +
    "language: \"zh\"\nconfidence: \"high\"\nsources: []\nbase_url: \"x\"\n---\n"
  let unknown_report = @document.validate_rendered_frontmatter_shape(unknown)
  assert_true(
    fm_has_error(
      unknown_report,
      @document.ValidationCode::FrontmatterUnknownField,
    ),
    msg=unknown_report.render(),
  )
  assert_true(
    unknown_report.errors().length() == 1,
    msg=unknown_report.render(),
  )
}

///|
test "rendered frontmatter rejects malformed syntax and source lists" {
  let cases : Array[String] = [
    "---\ntitle: \"T\"\ntitle: \"U\"\n---\n", "---\ntitle: \"a\"b\"\n---\n", "---\ntitle: \"a\\qb\"\n---\n",
    "---\ntitle: \"unterminated\n---\n", "---\ntitle: \"T\"\nsources: [\"src/a.mbt\"]\n---\n",
    "---\ntitle: \"T\"\n\nslug: \"p\"\n---\n", "---\ntitle: T\n---\n", "---\ntitle: \"T\"\nsources:\n  - src/a.mbt\n---\n",
    "---\nnot-a-field\n---\n",
  ]
  for markdown in cases {
    let report = @document.validate_rendered_frontmatter_shape(markdown)
    assert_true(
      fm_has_error(report, @document.ValidationCode::FrontmatterMalformed),
      msg=report.render(),
    )
  }
  let malformed_list = "---\ntitle: \"T\"\nslug: \"p\"\norder: 1\n" +
    "generated_at: \"2026-12-09T10:00:00Z\"\ncommit: \"abc\"\nmodel: \"m\"\n" +
    "language: \"zh\"\nconfidence: \"high\"\nsources:\n---\n"
  let empty_list_report = @document.validate_rendered_frontmatter_shape(
    malformed_list,
  )
  assert_true(
    fm_has_error(
      empty_list_report,
      @document.ValidationCode::FrontmatterMalformed,
    ),
    msg=empty_list_report.render(),
  )
}

///|
test "rendered frontmatter validates canonical source ordering by shape" {
  let unsorted = "---\ntitle: \"T\"\nslug: \"p\"\norder: 1\n" +
    "generated_at: \"2026-12-09T10:00:00Z\"\ncommit: \"abc\"\nmodel: \"m\"\n" +
    "language: \"zh\"\nconfidence: \"high\"\nsources:\n  - \"src/b.ts\"\n  - \"src/a.ts\"\n---\n"
  let report = @document.validate_rendered_frontmatter_shape(unsorted)
  assert_true(
    fm_has_error(
      report,
      @document.ValidationCode::FrontmatterSourcesNotCanonical,
    ),
    msg=report.render(),
  )
  let sorted = "---\ntitle: \"T\"\nslug: \"p\"\norder: 1\n" +
    "generated_at: \"2026-12-09T10:00:00Z\"\ncommit: \"abc\"\nmodel: \"m\"\n" +
    "language: \"zh\"\nconfidence: \"high\"\nsources:\n  - \"src/a.ts\"\n  - \"src/b.ts\"\n---\n"
  let sorted_report = @document.validate_rendered_frontmatter_shape(sorted)
  assert_true(sorted_report.is_ok(), msg=sorted_report.render())
}
