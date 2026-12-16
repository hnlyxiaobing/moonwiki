// Blackbox L0 tests for the page output protocol selection (L2-1).

///|
test "output format parse, spelling and protocol version are explicit" {
  let json = match @document.OutputFormat::parse("json") {
    Ok(value) => value
    Err(e) => abort("json must parse: " + e.message())
  }
  assert_true(
    json == @document.OutputFormat::PageJson,
    msg="json maps to the default PageJson protocol",
  )
  assert_true(json.to_string() == "json", msg="json canonical spelling")
  assert_true(
    json.protocol_version() == "page-json@1+citation-render@1",
    msg="json protocol version combines page-json@1 with the citation render contract (ADR-010 §G)",
  )
  assert_true(
    @document.citation_render_contract_version == "citation-render@1",
    msg="citation render contract version token is frozen",
  )
  assert_true(
    json.protocol_version().contains(@document.citation_render_contract_version),
    msg="PageJson protocol version carries the citation render contract version",
  )
  let markdown = match @document.OutputFormat::parse("markdown") {
    Ok(value) => value
    Err(e) => abort("markdown must parse: " + e.message())
  }
  assert_true(
    markdown == @document.OutputFormat::Markdown,
    msg="markdown maps to the explicit fallback protocol",
  )
  assert_true(markdown.to_string() == "markdown", msg="markdown spelling")
  assert_true(
    markdown.protocol_version() == "markdown-fallback@1",
    msg="fallback records a distinct protocol version",
  )
  assert_true(
    json.protocol_version() != markdown.protocol_version(),
    msg="protocols are distinguishable in persisted state",
  )
}

///|
test "output format rejects unknown spellings with an explicit error" {
  for input in ["", "JSON", "md", "page-json"] {
    match @document.OutputFormat::parse(input) {
      Ok(_) => abort("unknown format must be rejected: " + input)
      Err(e) =>
        assert_true(
          e.message().contains("output format must be json or markdown"),
          msg=e.message(),
        )
    }
  }
}

///|
test "PageIr schema covers the required strict parser surface" {
  let schema = @document.PAGE_IR_SCHEMA
  assert_true(schema.length() > 0, msg="schema text is non-empty")
  for
    needle in [
      "\"title\":\"PageIr\"", "\"additionalProperties\":false", "\"schema_version\"",
      "\"page_id\"", "\"confidence\"", "\"blocks\"", "\"heading\"", "\"claim\"",
      "\"paragraph\"", "\"fact\"", "\"inference\"", "\"evidence_ids\"",
    ] {
    assert_true(
      schema.contains(needle),
      msg="schema must mention " + needle + ": " + schema,
    )
  }
}
