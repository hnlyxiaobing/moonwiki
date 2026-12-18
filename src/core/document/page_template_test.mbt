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
fn template_page(page_id : String, blocks : String) -> @document.PageIr {
  match @document.PageIr::parse_json(template_json(page_id, blocks)) {
    Ok(page) => page
    Err(e) => abort("fixture parse: " + e.message())
  }
}

///|
fn template_apply(
  page : @document.PageIr,
  doc_kind : @document.DocKind,
) -> @document.PageIr {
  match @document.apply_page_template(page, doc_kind) {
    Ok(result) => result
    Err(e) => abort("template failed: " + e.message())
  }
}

///|
fn template_titles_at_level(
  page : @document.PageIr,
  level : Int32,
) -> Array[String] {
  let out : Array[String] = []
  for block in page.blocks() {
    match block {
      @document.Block::Heading(heading) =>
        if heading.level() == level {
          out.push(heading.text())
        }
      _ => ()
    }
  }
  out
}

///|
fn template_h2_titles(page : @document.PageIr) -> Array[String] {
  template_titles_at_level(page, 2)
}

///|
fn template_h3_titles(page : @document.PageIr) -> Array[String] {
  template_titles_at_level(page, 3)
}

///|
fn template_level_one_count(page : @document.PageIr) -> Int32 {
  let mut count = 0
  for block in page.blocks() {
    match block {
      @document.Block::Heading(heading) =>
        if heading.level() == 1 {
          count = count + 1
        }
      _ => ()
    }
  }
  count
}

///|
fn template_title_count(page : @document.PageIr, title : String) -> Int32 {
  let mut count = 0
  for value in template_h2_titles(page) {
    if value == title {
      count = count + 1
    }
  }
  count
}

///|
fn template_has_error(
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
  // A compliant page (title, TOC, every required section in order, no extra H2)
  // keeps exactly its original block sequence, so rendered bytes are unchanged.
  assert_true(first == page, msg="compliant page is byte-stable")
  assert_true(
    first.blocks().length() == page.blocks().length(),
    msg="complete page keeps its blocks: " +
      first.blocks().length().to_string() +
      " vs " +
      page.blocks().length().to_string(),
  )
}

///|
test "template reorders shuffled sections into the required order" {
  let page = template_page(
    "modules/core",
    "{\"type\":\"heading\",\"level\":1,\"text\":\"Core\"}," +
    "{\"type\":\"toc\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"排障\"}," +
    "{\"type\":\"paragraph\",\"text\":\"trouble\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"定位与职责\"}," +
    "{\"type\":\"paragraph\",\"text\":\"position\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"关键流程\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"文件与符号\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"依赖与被依赖\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"常见改动点\"}",
  )
  let templated = template_apply(page, @document.DocKind::Module)
  let titles = template_h2_titles(templated)
  let required = @document.DocKind::Module.required_sections()
  assert_true(titles.length() == required.length(), msg="no extra H2 heading")
  for i in 0..<required.length() {
    assert_true(
      titles[i] == required[i],
      msg="position " + i.to_string() + ": " + titles[i],
    )
  }
  let report = @document.validate_page_contract(
    templated,
    @document.DocKind::Module,
  )
  assert_true(
    !template_has_error(report, @document.ValidationCode::ContractSectionOrder),
    msg="templated page is in canonical order: " + report.render(),
  )
  assert_true(
    !template_has_error(
      report,
      @document.ValidationCode::ContractUnexpectedSection,
    ),
    msg="templated page has no stray sections: " + report.render(),
  )
}

///|
test "template fills a missing section at its canonical position" {
  let page = template_page(
    "modules/core",
    "{\"type\":\"heading\",\"level\":1,\"text\":\"Core\"}," +
    "{\"type\":\"toc\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"定位与职责\"}," +
    "{\"type\":\"paragraph\",\"text\":\"position\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"排障\"}",
  )
  let templated = template_apply(page, @document.DocKind::Module)
  let markdown = templated.render_body()
  assert_true(
    markdown.contains("## 文件与符号\n\n待补充：文件与符号。"),
    msg="placeholder sits right after its heading: " + markdown,
  )
  assert_true(
    markdown.contains("## 定位与职责\n\nposition\n\n## 文件与符号"),
    msg="existing section content is preserved: " + markdown,
  )
}

///|
test "template moves extra H2 sections into the final appendix" {
  let page = template_page(
    "modules/core",
    "{\"type\":\"heading\",\"level\":1,\"text\":\"Core\"}," +
    "{\"type\":\"toc\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"定位与职责\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"背景\"}," +
    "{\"type\":\"paragraph\",\"text\":\"background\"}",
  )
  let templated = template_apply(page, @document.DocKind::Module)
  let titles = template_h2_titles(templated)
  let required = @document.DocKind::Module.required_sections()
  assert_true(
    titles.length() == required.length() + 1,
    msg="required sections plus one appendix heading: " +
      titles.length().to_string(),
  )
  assert_true(
    titles[titles.length() - 1] == "补充说明",
    msg="appendix heading is the final H2 group",
  )
  let extra_titles = template_h3_titles(templated)
  assert_true(
    extra_titles.length() == 1 && extra_titles[0] == "背景",
    msg="extra section is an H3 inside the appendix",
  )
  assert_true(
    templated
    .render_body()
    .contains("## 补充说明\n\n### 背景\n\nbackground"),
    msg="extra section keeps its content in the appendix",
  )
}

///|
test "template downgrades extra H1 headings into appendix H2 sections" {
  let page = template_page(
    "modules/core",
    "{\"type\":\"heading\",\"level\":1,\"text\":\"Core\"}," +
    "{\"type\":\"toc\"}," +
    "{\"type\":\"heading\",\"level\":1,\"text\":\"背景\"}," +
    "{\"type\":\"paragraph\",\"text\":\"background\"}",
  )
  let templated = template_apply(page, @document.DocKind::Module)
  assert_true(
    template_level_one_count(templated) == 1,
    msg="exactly one H1 survives",
  )
  let titles = template_h2_titles(templated)
  assert_true(
    titles[titles.length() - 1] == "补充说明",
    msg="appendix is the final H2 group",
  )
  let extra_titles = template_h3_titles(templated)
  assert_true(
    extra_titles.length() == 1 && extra_titles[0] == "背景",
    msg="extra H1 becomes an H3 appendix subsection",
  )
}

///|
test "template merges a model-provided appendix without duplicating it" {
  let page = template_page(
    "modules/core",
    "{\"type\":\"heading\",\"level\":1,\"text\":\"Core\"}," +
    "{\"type\":\"toc\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"补充说明\"}," +
    "{\"type\":\"paragraph\",\"text\":\"first note\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"其他\"}," +
    "{\"type\":\"paragraph\",\"text\":\"second note\"}",
  )
  let templated = template_apply(page, @document.DocKind::Module)
  assert_true(
    template_title_count(templated, "补充说明") == 1,
    msg="appendix heading is not duplicated",
  )
  let extra_titles = template_h3_titles(templated)
  assert_true(
    extra_titles.length() == 1 && extra_titles[0] == "其他",
    msg="other extra sections stay inside the appendix",
  )
  assert_true(
    templated
    .render_body()
    .contains("## 补充说明\n\nfirst note\n\n### 其他\n\nsecond note"),
    msg="model appendix content is merged in place",
  )
}

///|
test "template merges duplicate H2 sections at their first position" {
  let page = template_page(
    "modules/core",
    "{\"type\":\"heading\",\"level\":1,\"text\":\"Core\"}," +
    "{\"type\":\"toc\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"定位与职责\"}," +
    "{\"type\":\"paragraph\",\"text\":\"first\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"文件与符号\"}," +
    "{\"type\":\"paragraph\",\"text\":\"middle\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"定位与职责\"}," +
    "{\"type\":\"paragraph\",\"text\":\"second\"}",
  )
  let templated = template_apply(page, @document.DocKind::Module)
  assert_true(
    template_title_count(templated, "定位与职责") == 1,
    msg="duplicate section heading is merged",
  )
  assert_true(
    templated
    .render_body()
    .contains("## 定位与职责\n\nfirst\n\nsecond\n\n## 文件与符号"),
    msg="merged content keeps first-appearance order and position",
  )
}

///|
test "template injects the system diagram as the first block of the anchored section" {
  // ADR-008 C2 / ADR-014: the system diagram is the main diagram, anchored at
  // the fixed section of the kind; model diagrams stay as supplementary ones.
  let page = template_page(
    "architecture/demo",
    "{\"type\":\"heading\",\"level\":1,\"text\":\"Arch\"}," +
    "{\"type\":\"toc\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"架构概览\"}," +
    "{\"type\":\"paragraph\",\"text\":\"overview body\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"组件边界\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"依赖方向\"}," +
    "{\"type\":\"mermaid\",\"source\":\"flowchart TD\\n  X[\\\"model\\\"] --> Y[\\\"extra\\\"]\",\"evidence_ids\":[\"ev_model\"]}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"关键流程\"}",
  )
  let diagram = @document.SystemDiagram::make(
    "flowchart TD\n  A[\"pkg_a\"] --> B[\"pkg_b\"]",
    ["ev_sys", "ev_sys2"],
  )
  let templated = match
    @document.apply_page_template(
      page,
      @document.DocKind::Architecture,
      system_diagram=diagram,
    ) {
    Ok(p) => p
    Err(e) => abort("template failed: " + e.message())
  }
  let second = match
    @document.apply_page_template(
      page,
      @document.DocKind::Architecture,
      system_diagram=diagram,
    ) {
    Ok(p) => p
    Err(e) => abort("template failed: " + e.message())
  }
  assert_true(
    templated == second,
    msg="system diagram injection is deterministic",
  )
  let rendered = templated.render_body()
  assert_true(
    rendered.contains(
      "## 架构概览\n\n```mermaid\nflowchart TD\nA[\"pkg_a\"] --> B[\"pkg_b\"]\n```",
    ),
    msg="system diagram is the first content block of 架构概览: " + rendered,
  )
  assert_true(
    rendered.contains(
      "```mermaid\nflowchart TD\nX[\"model\"] --> Y[\"extra\"]\n```",
    ),
    msg="model diagram is preserved as a supplementary diagram: " + rendered,
  )
  assert_true(
    rendered.split("```mermaid").collect().length() == 3,
    msg="anchor system diagram plus model supplemental diagram are both present: " +
      rendered,
  )
  // The injected Mermaid block carries exactly the supplied evidence ids.
  let mut found_system = false
  for block in templated.blocks() {
    match block {
      @document.Block::Mermaid(mermaid) =>
        if mermaid.diagram().source() ==
          "flowchart TD\nA[\"pkg_a\"] --> B[\"pkg_b\"]\n" {
          found_system = true
          assert_true(
            mermaid.evidence_ids().length() == 2 &&
            mermaid.evidence_ids()[0] == "ev_sys" &&
            mermaid.evidence_ids()[1] == "ev_sys2",
            msg="system diagram keeps its real evidence ids",
          )
        }
      _ => ()
    }
  }
  assert_true(found_system, msg="system diagram block exists")
}

///|
test "template anchors system diagrams per DocKind and skips other kinds" {
  let cases : Array[(@document.DocKind, String, String?)] = [
    (@document.DocKind::Module, "modules/core", Some("定位与职责")),
    (@document.DocKind::Layer, "layers/core", Some("定位与职责")),
    (@document.DocKind::Flow, "flows/run", Some("流程概述")),
    (@document.DocKind::Api, "api/sdk", Some("接口概览")),
    (@document.DocKind::Overview, "overview", None),
    (@document.DocKind::Config, "config/app", None),
  ]
  let diagram = @document.SystemDiagram::make(
    "flowchart TD\n  A[\"a\"] --> B[\"b\"]",
    ["ev_sys"],
  )
  for (kind, page_id, anchor) in cases {
    let body = "{\"type\":\"heading\",\"level\":1,\"text\":\"Title\"}," +
      "{\"type\":\"toc\"}," +
      "{\"type\":\"paragraph\",\"text\":\"body\"}"
    let page = template_page(page_id, body)
    let templated = match
      @document.apply_page_template(page, kind, system_diagram=diagram) {
      Ok(p) => p
      Err(e) => abort("template failed: " + e.message())
    }
    let rendered = templated.render_body()
    match anchor {
      Some(section) =>
        assert_true(
          rendered.contains(
            "## " +
            section +
            "\n\n```mermaid\nflowchart TD\nA[\"a\"] --> B[\"b\"]\n```",
          ),
          msg=kind.to_string() +
            " injects the main system diagram into " +
            section +
            ": " +
            rendered,
        )
      None =>
        assert_true(
          !rendered.contains("```mermaid"),
          msg=kind.to_string() +
            " has no anchored section and must not inject a system diagram: " +
            rendered,
        )
    }
  }
}

///|
test "template ignores an invalid or evidence-less system diagram without failing" {
  let page = template_page(
    "modules/core",
    "{\"type\":\"heading\",\"level\":1,\"text\":\"Core\"}," +
    "{\"type\":\"toc\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"定位与职责\"}," +
    "{\"type\":\"paragraph\",\"text\":\"position\"}",
  )
  let invalid = @document.SystemDiagram::make("notADiagram\n  A --> B", [
    "ev_sys",
  ])
  let invalid_templated = match
    @document.apply_page_template(
      page,
      @document.DocKind::Module,
      evidence_id="ev_fallback",
      system_diagram=invalid,
    ) {
    Ok(p) => p
    Err(e) => abort("invalid system diagram must not fail: " + e.message())
  }
  let invalid_rendered = invalid_templated.render_body()
  assert_true(
    !invalid_rendered.contains("notADiagram"),
    msg="invalid system diagram source is not injected: " + invalid_rendered,
  )
  assert_true(
    invalid_rendered.contains("```mermaid"),
    msg="existing fallback skeleton still applies when the system diagram is unusable",
  )
  let no_evidence = @document.SystemDiagram::make(
    "flowchart TD\n  A[\"a\"] --> B[\"b\"]",
    [],
  )
  let no_evidence_templated = match
    @document.apply_page_template(
      page,
      @document.DocKind::Module,
      system_diagram=no_evidence,
    ) {
    Ok(p) => p
    Err(e) =>
      abort("empty-evidence system diagram must not fail: " + e.message())
  }
  let no_evidence_rendered = no_evidence_templated.render_body()
  assert_true(
    !no_evidence_rendered.contains("A[\"a\"]"),
    msg="evidence-less system diagram is never injected: " +
      no_evidence_rendered,
  )
  assert_true(
    no_evidence_rendered.contains("```mermaid"),
    msg="fallback skeleton applies when no system diagram evidence exists",
  )
}
