// Blackbox L0 tests for the page contract validator (L3-2).

///|
fn pc_evidence(
  id : String,
  path : String,
  start_line : Int32,
  end_line : Int32,
) -> @model.Evidence {
  let repo_path = fixture_path(path)
  match
    @model.Evidence::make(
      id,
      repo_path,
      start_line,
      end_line,
      "hash-" + id,
      "ex",
    ) {
    Ok(ev) => ev
    Err(e) => abort("test fixture: invalid evidence: " + e.message())
  }
}

///|
fn pc_pool() -> Array[@model.Evidence] {
  [
    pc_evidence("ev_1", "src/a.mbt", 1, 2),
    pc_evidence("ev_2", "src/b.mbt", 1, 2),
    pc_evidence("ev_3", "src/c.mbt", 1, 2),
    pc_evidence("ev_4", "src/d.mbt", 1, 2),
    pc_evidence("ev_5", "src/e.mbt", 1, 2),
  ]
}

///|
fn pc_sources() -> Array[@model.RepoPath] {
  [
    fixture_path("src/a.mbt"),
    fixture_path("src/b.mbt"),
    fixture_path("src/c.mbt"),
    fixture_path("src/d.mbt"),
    fixture_path("src/e.mbt"),
  ]
}

///|
fn pc_context() -> @document.RenderContext {
  fixture_context(
    "模块 P",
    "modules/p",
    @document.Confidence::High,
    pc_sources(),
  )
}

///|
fn pc_page_json(
  sections : Array[String],
  with_toc : Bool,
  with_mermaid : Bool,
  mermaid_cites : Bool,
  cited : Int32,
  pad_chars : Int32,
) -> String {
  let mut blocks = "{\"type\":\"heading\",\"level\":1,\"text\":\"模块 P\"}"
  if with_toc {
    blocks = blocks + ",{\"type\":\"toc\"}"
  }
  let per_section_pad = if sections.length() > 0 {
    pad_chars / sections.length()
  } else {
    0
  }
  for section in sections {
    blocks = blocks +
      ",{\"type\":\"heading\",\"level\":2,\"text\":\"" +
      section +
      "\"}"
    if per_section_pad > 0 {
      let mut pad = ""
      let mut i = 0
      while i < per_section_pad {
        pad = pad + "文"
        i = i + 1
      }
      blocks = blocks + ",{\"type\":\"paragraph\",\"text\":\"" + pad + "\"}"
    }
  }
  if with_mermaid {
    let ids = if mermaid_cites { "[\"ev_1\"]" } else { "[]" }
    blocks = blocks +
      ",{\"type\":\"mermaid\",\"source\":\"flowchart TD\\n  A --> B\",\"evidence_ids\":" +
      ids +
      "}"
  }
  let mut index = 0
  while index < cited {
    blocks = blocks +
      ",{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"来源 " +
      index.to_string() +
      "。\",\"evidence_ids\":[\"ev_" +
      (index + 1).to_string() +
      "\"]}"
    index = index + 1
  }
  "{\"schema_version\":1,\"page_id\":\"modules/p\",\"confidence\":\"high\",\"blocks\":[" +
  blocks +
  "]}"
}

///|
fn pc_parse(json : String) -> @document.PageIr {
  match @document.PageIr::parse_json(json) {
    Ok(page) => page
    Err(e) =>
      abort("test fixture: legal contract page rejected: " + e.message())
  }
}

///|
fn pc_has_error(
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
fn pc_module_sections() -> Array[String] {
  [
    "定位与职责", "文件与符号", "依赖与被依赖", "关键流程", "常见改动点",
    "排障",
  ]
}

///|
fn pc_valid_module_page() -> @document.PageIr {
  pc_parse(pc_page_json(pc_module_sections(), true, true, true, 5, 4200))
}

///|
test "page contract accepts a complete module page with markdown and context" {
  let page = pc_valid_module_page()
  let context = pc_context()
  let pool = pc_pool()
  let markdown = context.render_page(page)
  let report = @document.validate_page_contract(
    page,
    @document.DocKind::Module,
    markdown~,
    context~,
    evidence=pool,
  )
  assert_true(report.is_ok(), msg=report.render())
  assert_true(
    @document.validate_page_contract(
      page,
      @document.DocKind::Module,
      markdown~,
      context~,
      evidence=pool,
    ) ==
    report,
    msg="deterministic report",
  )
  let no_pool = @document.validate_page_contract(
    page,
    @document.DocKind::Module,
  )
  assert_true(
    no_pool.is_ok(),
    msg="distinct evidence ids satisfy sources without a pool: " +
      no_pool.render(),
  )
}

///|
test "page contract enforces required sections in order with English aliases" {
  let missing = pc_parse(
    pc_page_json(
      [
        "定位与职责", "文件与符号", "依赖与被依赖", "关键流程",
        "常见改动点",
      ],
      true,
      true,
      true,
      5,
      4200,
    ),
  )
  let report = @document.validate_page_contract(
    missing,
    @document.DocKind::Module,
    evidence=pc_pool(),
  )
  assert_true(report.errors().length() == 1, msg=report.render())
  assert_true(
    report.errors()[0].code() ==
    @document.ValidationCode::ContractMissingSection,
    msg=report.render(),
  )
  assert_true(report.errors()[0].location() == "headings", msg=report.render())
  assert_true(
    report.errors()[0].detail().contains("排障"),
    msg=report.render(),
  )
  let english = pc_parse(
    pc_page_json(
      [
        "Responsibilities", "Files and Symbols", "Dependencies", "Key Flows", "Common Changes",
        "Troubleshooting",
      ],
      true,
      true,
      true,
      5,
      4200,
    ),
  )
  let english_report = @document.validate_page_contract(
    english,
    @document.DocKind::Module,
    evidence=pc_pool(),
  )
  assert_true(english_report.is_ok(), msg=english_report.render())
}

///|
test "page contract requires diagrams and sourced Mermaid for diagram kinds" {
  let no_diagram = pc_parse(
    pc_page_json(pc_module_sections(), true, false, true, 5, 4200),
  )
  let report = @document.validate_page_contract(
    no_diagram,
    @document.DocKind::Module,
    evidence=pc_pool(),
  )
  assert_true(report.errors().length() == 1, msg=report.render())
  assert_true(
    report.errors()[0].code() ==
    @document.ValidationCode::ContractMissingDiagram,
    msg=report.render(),
  )
  let unsourced = pc_parse(
    pc_page_json(pc_module_sections(), true, true, false, 5, 4200),
  )
  let unsourced_report = @document.validate_page_contract(
    unsourced,
    @document.DocKind::Module,
    evidence=pc_pool(),
  )
  assert_true(
    unsourced_report.errors().length() == 1,
    msg=unsourced_report.render(),
  )
  assert_true(
    unsourced_report.errors()[0].code() ==
    @document.ValidationCode::ContractDiagramWithoutEvidence,
    msg=unsourced_report.render(),
  )
  assert_true(
    unsourced_report.errors()[0].location().has_suffix(".evidence_ids"),
    msg=unsourced_report.render(),
  )
  let other_kind = pc_parse(
    pc_page_json(["术语表"], true, false, false, 5, 4200),
  )
  let other_report = @document.validate_page_contract(
    other_kind,
    @document.DocKind::Glossary,
    evidence=pc_pool(),
  )
  assert_true(other_report.is_ok(), msg=other_report.render())
}

///|
test "page contract requires five distinct sources and kind character minimum" {
  let few_sources = pc_parse(
    pc_page_json(pc_module_sections(), true, true, true, 4, 4200),
  )
  let report = @document.validate_page_contract(
    few_sources,
    @document.DocKind::Module,
    evidence=pc_pool(),
  )
  assert_true(report.errors().length() == 1, msg=report.render())
  assert_true(
    report.errors()[0].code() ==
    @document.ValidationCode::ContractInsufficientSources,
    msg=report.render(),
  )
  let short = pc_parse(
    pc_page_json(pc_module_sections(), true, true, true, 5, 2_400),
  )
  let short_report = @document.validate_page_contract(
    short,
    @document.DocKind::Module,
    evidence=pc_pool(),
  )
  assert_true(short_report.errors().length() == 1, msg=short_report.render())
  assert_true(
    short_report.errors()[0].code() ==
    @document.ValidationCode::ContractTooShort,
    msg=short_report.render(),
  )
  assert_true(
    short_report.errors()[0].detail().contains("4000"),
    msg=short_report.render(),
  )
}

///|
test "page contract requires a toc block and rendered toc consistency" {
  let no_toc = pc_parse(
    pc_page_json(pc_module_sections(), false, true, true, 5, 4200),
  )
  let report = @document.validate_page_contract(
    no_toc,
    @document.DocKind::Module,
    evidence=pc_pool(),
  )
  assert_true(report.errors().length() == 1, msg=report.render())
  assert_true(
    report.errors()[0].code() == @document.ValidationCode::ContractMissingToc,
    msg=report.render(),
  )
  let context = pc_context()
  let page = pc_valid_module_page()
  let tampered = context.render_frontmatter() + "\n# Different\n"
  let mismatch = @document.validate_page_contract(
    page,
    @document.DocKind::Module,
    markdown=tampered,
    context~,
    evidence=pc_pool(),
  )
  assert_true(mismatch.errors().length() == 1, msg=mismatch.render())
  assert_true(
    mismatch.errors()[0].code() == @document.ValidationCode::ContractTocMismatch,
    msg=mismatch.render(),
  )
}

///|
test "page contract merges rendered frontmatter validation findings" {
  let page = pc_valid_module_page()
  let context = pc_context()
  let no_frontmatter = "# Title\n"
  let report = @document.validate_page_contract(
    page,
    @document.DocKind::Module,
    markdown=no_frontmatter,
    context~,
    evidence=pc_pool(),
  )
  assert_true(
    pc_has_error(report, @document.ValidationCode::FrontmatterMalformed),
    msg=report.render(),
  )
  assert_true(
    pc_has_error(report, @document.ValidationCode::ContractTocMismatch),
    msg=report.render(),
  )
}

///|
test "document kind exposes canonical names, sections and thresholds" {
  assert_true(
    @document.DocKind::Architecture.to_string() == "architecture",
    msg="architecture name",
  )
  assert_true(
    @document.DocKind::Module.required_sections().length() == 6,
    msg="module sections",
  )
  assert_true(
    @document.DocKind::Architecture.min_chars() == 8000,
    msg="architecture chars",
  )
  assert_true(@document.DocKind::Module.min_chars() == 4000, msg="module chars")
  assert_true(
    @document.DocKind::Architecture.min_diagrams() == 1,
    msg="architecture diagram",
  )
  assert_true(@document.DocKind::Flow.min_diagrams() == 1, msg="flow diagram")
  assert_true(
    @document.DocKind::Overview.min_diagrams() == 0,
    msg="overview allows no diagram",
  )
  assert_true(
    @document.DocKind::Overview.min_sources() == 5,
    msg="sources minimum",
  )
}

///|
test "tree path maps deterministically to doc kind and available sources can waive" {
  assert_true(
    @document.doc_kind_for_tree_path("overview/overview.md") ==
    Some(@document.DocKind::Overview),
    msg="overview",
  )
  assert_true(
    @document.doc_kind_for_tree_path("modules/packages/a/a.md") ==
    Some(@document.DocKind::Module),
    msg="modules",
  )
  assert_true(
    @document.doc_kind_for_tree_path("architecture/core/core.md") ==
    Some(@document.DocKind::Architecture),
    msg="architecture",
  )
  assert_true(
    @document.doc_kind_for_tree_path("freeform/page.md") == None,
    msg="unknown tree root",
  )
  // A tiny scope offering only two distinct sources may cite two.
  let two = pc_parse(
    pc_page_json(pc_module_sections(), true, true, true, 2, 4200),
  )
  let with_limit = @document.validate_page_contract(
    two,
    @document.DocKind::Module,
    evidence=pc_pool(),
    available_sources=2,
  )
  assert_true(with_limit.is_ok(), msg=with_limit.render())
  let without_limit = @document.validate_page_contract(
    two,
    @document.DocKind::Module,
    evidence=pc_pool(),
  )
  assert_true(
    pc_has_error(
      without_limit,
      @document.ValidationCode::ContractInsufficientSources,
    ),
    msg="without the available-source waiver five sources stay required",
  )
}

///|
/// True when the report carries a warning with `code`.
fn pc_has_warning(
  report : @document.ValidationReport,
  code : @document.ValidationCode,
) -> Bool {
  for issue in report.warnings() {
    if issue.code() == code {
      return true
    }
  }
  false
}

///|
/// Module page whose required headings all exist but the final `排障` section
/// body is only the renderer placeholder paragraph, with `pad_chars`
/// characters of real prose spread over the other sections.
fn pc_page_with_placeholder(pad_chars : Int32) -> @document.PageIr {
  let mut blocks = "{\"type\":\"heading\",\"level\":1,\"text\":\"模块 P\"},{\"type\":\"toc\"}"
  let sections = pc_module_sections()
  let per_section_pad = if sections.length() > 1 {
    pad_chars / (sections.length() - 1)
  } else {
    0
  }
  for section in sections {
    blocks = blocks +
      ",{\"type\":\"heading\",\"level\":2,\"text\":\"" +
      section +
      "\"}"
    if section != "排障" && per_section_pad > 0 {
      let mut pad = ""
      let mut i = 0
      while i < per_section_pad {
        pad = pad + "文"
        i = i + 1
      }
      blocks = blocks + ",{\"type\":\"paragraph\",\"text\":\"" + pad + "\"}"
    }
  }
  blocks = blocks +
    ",{\"type\":\"paragraph\",\"text\":\"" +
    @document.placeholder_paragraph_prefix() +
    "排障。\"}" +
    ",{\"type\":\"mermaid\",\"source\":\"flowchart TD\\n  A --> B\",\"evidence_ids\":[\"ev_1\"]}"
  let mut index = 0
  while index < 5 {
    blocks = blocks +
      ",{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"来源 " +
      index.to_string() +
      "。\",\"evidence_ids\":[\"ev_" +
      (index + 1).to_string() +
      "\"]}"
    index = index + 1
  }
  pc_parse(
    "{\"schema_version\":1,\"page_id\":\"modules/p\",\"confidence\":\"high\",\"blocks\":[" +
    blocks +
    "]}",
  )
}

///|
test "page contract flags placeholder sections and excludes them from the length minimum" {
  // A page whose only body content is the placeholder must still be too short:
  // the placeholder never pads the character count.
  let placeholder_only = pc_page_with_placeholder(0)
  let short_report = @document.validate_page_contract(
    placeholder_only,
    @document.DocKind::Module,
    evidence=pc_pool(),
  )
  assert_true(
    pc_has_error(short_report, @document.ValidationCode::ContractTooShort),
    msg="placeholder text does not count toward min_chars: " +
      short_report.render(),
  )
  assert_true(
    pc_has_warning(
      short_report,
      @document.ValidationCode::ContractPlaceholderSections,
    ),
    msg="placeholder sections are reported: " + short_report.render(),
  )
  let mut detail = ""
  for issue in short_report.warnings() {
    if issue.code() == @document.ValidationCode::ContractPlaceholderSections {
      detail = issue.detail()
    }
  }
  assert_true(
    detail.contains("排障"),
    msg="detail names the section: " + detail,
  )
  assert_true(
    detail.contains("1"),
    msg="detail carries the placeholder count: " + detail,
  )
  assert_true(
    detail.length() < 120,
    msg="detail never echoes model prose: " + detail,
  )
  // ADR-012 §D: a page with one placeholder-only required section is no longer
  // publishable even when the other sections are long -- the per-section
  // minimum blocks it (the old advisory warning is still recorded).
  let padded = pc_page_with_placeholder(4200)
  let padded_report = @document.validate_page_contract(
    padded,
    @document.DocKind::Module,
    evidence=pc_pool(),
  )
  assert_true(
    pc_has_error(
      padded_report,
      @document.ValidationCode::ContractSectionTooShort,
    ),
    msg="placeholder-only section is now blocking: " + padded_report.render(),
  )
  assert_true(
    pc_has_warning(
      padded_report,
      @document.ValidationCode::ContractPlaceholderSections,
    ),
    msg="legacy warning survives on a blocked page: " + padded_report.render(),
  )
}

///|
test "page contract stays warning-free for a fully populated page" {
  let report = @document.validate_page_contract(
    pc_valid_module_page(),
    @document.DocKind::Module,
    evidence=pc_pool(),
  )
  assert_true(report.warnings().length() == 0, msg=report.render())
  assert_true(
    !pc_has_warning(
      report,
      @document.ValidationCode::ContractPlaceholderSections,
    ),
    msg=report.render(),
  )
}

///|
/// A module page whose required sections appear in a non-canonical order.
fn pc_out_of_order_page() -> @document.PageIr {
  pc_parse(
    pc_page_json(
      [
        "定位与职责", "依赖与被依赖", "文件与符号", "关键流程",
        "常见改动点", "排障",
      ],
      true,
      true,
      true,
      5,
      4200,
    ),
  )
}

///|
test "page contract rejects a non-canonical section order" {
  let report = @document.validate_page_contract(
    pc_out_of_order_page(),
    @document.DocKind::Module,
    evidence=pc_pool(),
  )
  assert_true(
    pc_has_error(report, @document.ValidationCode::ContractSectionOrder),
    msg="out-of-order sections are named: " + report.render(),
  )
  assert_true(
    !pc_has_error(report, @document.ValidationCode::ContractMissingSection),
    msg="all required sections are present: " + report.render(),
  )
  assert_true(
    !pc_has_error(report, @document.ValidationCode::ContractUnexpectedSection),
    msg="no extra section is reported for a permutation: " + report.render(),
  )
}

///|
test "page contract rejects an extra section outside the appendix" {
  let page = pc_parse(
    pc_page_json(
      [
        "定位与职责", "文件与符号", "依赖与被依赖", "关键流程",
        "常见改动点", "排障", "背景",
      ],
      true,
      true,
      true,
      5,
      4200,
    ),
  )
  let report = @document.validate_page_contract(
    page,
    @document.DocKind::Module,
    evidence=pc_pool(),
  )
  assert_true(
    pc_has_error(report, @document.ValidationCode::ContractUnexpectedSection),
    msg="extra section is named: " + report.render(),
  )
  let mut detail = ""
  for issue in report.errors() {
    if issue.code() == @document.ValidationCode::ContractUnexpectedSection {
      detail = issue.detail()
    }
  }
  assert_true(
    detail.contains("背景"),
    msg="detail names the section: " + detail,
  )
}

///|
test "page contract rejects an appendix that is not the final section" {
  let page = pc_parse(
    pc_page_json(
      [
        "定位与职责", "文件与符号", "依赖与被依赖", "关键流程",
        "常见改动点", "排障", "补充说明", "背景",
      ],
      true,
      true,
      true,
      5,
      4200,
    ),
  )
  let report = @document.validate_page_contract(
    page,
    @document.DocKind::Module,
    evidence=pc_pool(),
  )
  assert_true(
    pc_has_error(report, @document.ValidationCode::ContractAppendixMisplaced),
    msg="misplaced appendix is named: " + report.render(),
  )
}

///|
/// A module page whose required sections contain only renderer placeholders,
/// with a long paragraph after the appendix so appendix text cannot pad the
/// required-section count.
fn pc_placeholder_with_appendix_page() -> @document.PageIr {
  let mut blocks = "{\"type\":\"heading\",\"level\":1,\"text\":\"模块 P\"},{\"type\":\"toc\"}"
  for section in pc_module_sections() {
    blocks = blocks +
      ",{\"type\":\"heading\",\"level\":2,\"text\":\"" +
      section +
      "\"}" +
      ",{\"type\":\"paragraph\",\"text\":\"" +
      @document.placeholder_paragraph_prefix() +
      section +
      "。\"}"
  }
  blocks = blocks +
    ",{\"type\":\"heading\",\"level\":2,\"text\":\"" +
    @document.appendix_section_title() +
    "\"}"
  let mut pad = ""
  let mut i = 0
  while i < 4200 {
    pad = pad + "文"
    i = i + 1
  }
  blocks = blocks + ",{\"type\":\"paragraph\",\"text\":\"" + pad + "\"}"
  blocks = blocks +
    ",{\"type\":\"mermaid\",\"source\":\"flowchart TD\\n  A --> B\",\"evidence_ids\":[\"ev_1\"]}"
  let mut cited = 0
  while cited < 5 {
    blocks = blocks +
      ",{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"来源 " +
      cited.to_string() +
      "。\",\"evidence_ids\":[\"ev_" +
      (cited + 1).to_string() +
      "\"]}"
    cited = cited + 1
  }
  pc_parse(
    "{\"schema_version\":1,\"page_id\":\"modules/p\",\"confidence\":\"high\",\"blocks\":[" +
    blocks +
    "]}",
  )
}

///|
test "page contract excludes placeholder and appendix text from the minimum" {
  let report = @document.validate_page_contract(
    pc_placeholder_with_appendix_page(),
    @document.DocKind::Module,
    evidence=pc_pool(),
  )
  assert_true(
    pc_has_error(report, @document.ValidationCode::ContractTooShort),
    msg="appendix prose may not pad required sections: " + report.render(),
  )
  assert_true(
    !pc_has_error(report, @document.ValidationCode::ContractAppendixMisplaced),
    msg="a final appendix is well placed: " + report.render(),
  )
  assert_true(
    !pc_has_error(report, @document.ValidationCode::ContractUnexpectedSection),
    msg="the appendix heading is not an unexpected section: " + report.render(),
  )
  assert_true(
    pc_has_warning(
      report,
      @document.ValidationCode::ContractPlaceholderSections,
    ),
    msg="placeholders remain a warning: " + report.render(),
  )
}

///|

///|
/// Architecture page fixture with padding, five cited sources, and optionally
/// a model diagram inside the anchored section `架构概览` (ADR-008 C2).
fn pc_architecture_anchor_page(with_anchor_mermaid : Bool) -> @document.PageIr {
  let sections = @document.DocKind::Architecture.required_sections()
  let mut blocks = "{\"type\":\"heading\",\"level\":1,\"text\":\"架构\"}," +
    "{\"type\":\"toc\"}"
  let mut index = 0
  while index < sections.length() {
    blocks = blocks +
      ",{\"type\":\"heading\",\"level\":2,\"text\":\"" +
      sections[index] +
      "\"}"
    if index == 0 && with_anchor_mermaid {
      blocks = blocks +
        ",{\"type\":\"mermaid\",\"source\":\"flowchart TD\\n  A --> B\",\"evidence_ids\":[\"ev_1\"]}"
    }
    blocks = blocks +
      ",{\"type\":\"paragraph\",\"text\":\"" +
      "文".repeat(2400) +
      "\"}"
    index = index + 1
  }
  let mut cited = 0
  while cited < 5 {
    blocks = blocks +
      ",{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"来源 " +
      cited.to_string() +
      "。\",\"evidence_ids\":[\"ev_" +
      (cited + 1).to_string() +
      "\"]}"
    cited = cited + 1
  }
  pc_parse(
    "{\"schema_version\":1,\"page_id\":\"architecture/demo\",\"confidence\":\"high\",\"blocks\":[" +
    blocks +
    "]}",
  )
}

///|
test "architecture contract requires an evidence-bearing diagram in the anchored section" {
  // ADR-008 C2 / ADR-014: a diagram elsewhere does not satisfy Architecture;
  // the anchor section 架构概览 must carry a grounded Mermaid diagram.
  let elsewhere = pc_parse(
    pc_page_json(
      @document.DocKind::Architecture.required_sections(),
      true,
      true,
      true,
      5,
      9000,
    ),
  )
  let elsewhere_report = @document.validate_page_contract(
    elsewhere,
    @document.DocKind::Architecture,
    evidence=pc_pool(),
  )
  assert_true(
    pc_has_error(
      elsewhere_report,
      @document.ValidationCode::ContractMissingSystemDiagram,
    ),
    msg="architecture without a diagram in 架构概览 fails: " +
      elsewhere_report.render(),
  )
  assert_true(
    !pc_has_error(
      elsewhere_report,
      @document.ValidationCode::ContractMissingDiagram,
    ),
    msg="a model diagram in another section still counts toward min_diagrams: " +
      elsewhere_report.render(),
  )
  let anchored = pc_architecture_anchor_page(true)
  let anchored_report = @document.validate_page_contract(
    anchored,
    @document.DocKind::Architecture,
    evidence=pc_pool(),
  )
  assert_true(
    anchored_report.is_ok(),
    msg="a grounded model diagram inside 架构概览 satisfies the contract: " +
      anchored_report.render(),
  )
}

///|
test "template-injected system diagram satisfies the architecture anchor contract" {
  // ADR-008 C2: the system-injected diagram lands in 架构概览 as the first
  // content block and satisfies both min_diagrams and the anchor rule.
  let page = pc_architecture_anchor_page(false)
  let diagram = @document.SystemDiagram::make(
    "flowchart TD\n  A[\"pkg_a\"] --> B[\"pkg_b\"]",
    ["ev_1"],
  )
  let templated = match
    @document.apply_page_template(
      page,
      @document.DocKind::Architecture,
      system_diagram=diagram,
    ) {
    Ok(value) => value
    Err(e) => abort("template failed: " + e.message())
  }
  let rendered = templated.render_body()
  assert_true(
    rendered.contains(
      "## 架构概览\n\n```mermaid\nflowchart TD\nA[\"pkg_a\"] --> B[\"pkg_b\"]\n```",
    ),
    msg="system diagram is injected into the anchored section: " + rendered,
  )
  let report = @document.validate_page_contract(
    templated,
    @document.DocKind::Architecture,
    evidence=pc_pool(),
  )
  assert_true(
    report.is_ok(),
    msg="templated architecture page passes the contract: " + report.render(),
  )
}

///|
test "page contract pins diagram thresholds and evidence requirements" {
  assert_true(
    @document.DocKind::Architecture.min_diagrams() == 1,
    msg="architecture requires one diagram",
  )
  assert_true(
    @document.DocKind::Module.min_diagrams() == 1,
    msg="module requires one diagram",
  )
  assert_true(
    @document.DocKind::Overview.min_diagrams() == 0 &&
    @document.DocKind::Glossary.min_diagrams() == 0,
    msg="other kinds do not force a diagram",
  )
  let no_diagram = pc_parse(
    pc_page_json(
      ["架构概览", "组件边界", "依赖方向", "关键流程"],
      true,
      false,
      true,
      5,
      9000,
    ),
  )
  let report = @document.validate_page_contract(
    no_diagram,
    @document.DocKind::Architecture,
    evidence=pc_pool(),
  )
  assert_true(
    pc_has_error(report, @document.ValidationCode::ContractMissingDiagram),
    msg="architecture without a diagram fails: " + report.render(),
  )
  let unsourced = pc_parse(
    pc_page_json(
      ["架构概览", "组件边界", "依赖方向", "关键流程"],
      true,
      true,
      false,
      5,
      9000,
    ),
  )
  let unsourced_report = @document.validate_page_contract(
    unsourced,
    @document.DocKind::Architecture,
    evidence=pc_pool(),
  )
  assert_true(
    pc_has_error(
      unsourced_report,
      @document.ValidationCode::ContractDiagramWithoutEvidence,
    ),
    msg="model diagrams must carry evidence: " + unsourced_report.render(),
  )
}
