// Blackbox L0 tests for DocKind page templates (L1-5).

///|
fn template_json(page_id : String, blocks : String) -> String {
  "{\"schema_version\":1,\"page_id\":\"" +
  page_id +
  "\",\"confidence\":\"high\",\"blocks\":[" +
  blocks +
  "]}"
}

///|
test "template guarantees title, toc and every required section for Module" {
  let page = match
    @document.PageIr::parse_json(
      template_json(
        "modules/core",
        "{\"type\":\"heading\",\"level\":2,\"text\":\"自定义说明\"}," +
        "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"x\",\"evidence_ids\":[\"ev-1\"]}",
      ),
    ) {
    Ok(p) => p
    Err(e) => abort("fixture parse: " + e.message())
  }
  let templated = match
    @document.apply_page_template(
      page,
      @document.DocKind::Module,
      evidence_id="ev-1",
    ) {
    Ok(p) => p
    Err(e) => abort("template failed: " + e.message())
  }
  let markdown = match
    @document.RenderContext::make(
      "Title",
      "modules/core",
      0,
      "2026-01-01T00:00:00Z",
      "abc",
      "m",
      "en",
      @document.Confidence::High,
      [],
    ) {
    Ok(ctx) => ctx.render_page(templated)
    Err(e) => abort("context failed: " + e.message())
  }
  assert_true(markdown.contains("**目录**"), msg="toc rendered: " + markdown)
  for section in @document.DocKind::Module.required_sections() {
    assert_true(
      markdown.contains("## " + section),
      msg="section present: " + section,
    )
  }
  assert_true(markdown.contains("```mermaid"), msg="skeleton diagram added")
  let report = @document.validate_page_contract(
    templated,
    @document.DocKind::Module,
  )
  for issue in report.errors() {
    match issue.code() {
      @document.ValidationCode::ContractMissingSection
      | @document.ValidationCode::ContractMissingDiagram
      | @document.ValidationCode::ContractMissingToc =>
        abort("skeleton issue remained: " + issue.detail())
      _ => ()
    }
  }
}

///|
test "template is deterministic and preserves existing sections and diagrams" {
  let page = match
    @document.PageIr::parse_json(
      template_json(
        "architecture",
        "{\"type\":\"heading\",\"level\":1,\"text\":\"Arch\"}," +
        "{\"type\":\"toc\"}," +
        "{\"type\":\"heading\",\"level\":2,\"text\":\"架构概览\"}," +
        "{\"type\":\"heading\",\"level\":2,\"text\":\"组件边界\"}," +
        "{\"type\":\"heading\",\"level\":2,\"text\":\"依赖方向\"}," +
        "{\"type\":\"heading\",\"level\":2,\"text\":\"关键流程\"}," +
        "{\"type\":\"mermaid\",\"source\":\"flowchart TD\\n  A[\\\"x\\\"] --> B[\\\"y\\\"]\",\"evidence_ids\":[\"ev-1\"]}",
      ),
    ) {
    Ok(p) => p
    Err(e) => abort("fixture parse: " + e.message())
  }
  let first = match
    @document.apply_page_template(
      page,
      @document.DocKind::Architecture,
      evidence_id="ev-1",
    ) {
    Ok(p) => p
    Err(e) => abort("template failed: " + e.message())
  }
  let second = match
    @document.apply_page_template(
      page,
      @document.DocKind::Architecture,
      evidence_id="ev-1",
    ) {
    Ok(p) => p
    Err(e) => abort("template failed: " + e.message())
  }
  assert_true(first == second, msg="template deterministic")
  assert_true(
    first.blocks().length() == page.blocks().length(),
    msg="complete page keeps its blocks: " +
      first.blocks().length().to_string() +
      " vs " +
      page.blocks().length().to_string(),
  )
}
