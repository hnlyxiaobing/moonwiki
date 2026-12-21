// Page contract validation (quality report L3-2, architecture §5.3).
//
// A page contract is the machine-checkable subset of the wiki page
// requirements: required section skeleton for the document kind, diagram
// count and per-diagram sourcing, minimum distinct source count, minimum body
// length, table-of-contents presence/consistency and (when rendered Markdown is
// supplied) the rendered frontmatter block. All checks are pure functions of
// the PageIr plus optional rendered artifacts; nothing reads fs/clock/env.

///|
/// The document kinds a wiki plan can request (quality report L1-3).
#derive(Eq, Debug)
pub(all) enum DocKind {
  /// Project overview and quick start.
  Overview
  /// Cross-module architecture.
  Architecture
  /// One architectural layer.
  Layer
  /// One package/module.
  Module
  /// One runtime flow.
  Flow
  /// Public API reference.
  Api
  /// Configuration reference.
  Config
  /// Build/run/operations guide.
  Ops
  /// Testing and quality gates.
  Testing
  /// Glossary of terms.
  Glossary
  /// Frequently asked questions.
  Faq
  /// Coverage report page.
  Coverage
  /// Navigation index page.
  Index
}

///|
/// Deterministic document kind implied by an output-tree page path
/// (`overview/overview.md` -> Overview, `modules/**` -> Module,
/// `architecture/**` -> Architecture, ...). Returns `None` for paths outside
/// the known tree roots so callers can apply their own fallback.
pub fn doc_kind_for_tree_path(path : String) -> DocKind? {
  let normalized = path.replace_all(old="\\", new="/")
  let segments : Array[String] = []
  for raw in normalized.split("/") {
    let seg = raw.trim().to_owned()
    if seg.length() > 0 && seg != "." {
      segments.push(ascii_lower_segment(seg))
    }
  }
  if segments.length() == 0 {
    return None
  }
  match segments[0] {
    "overview" => Some(Overview)
    "architecture" => Some(Architecture)
    "layers" => Some(Layer)
    "layer" => Some(Layer)
    "modules" => Some(Module)
    "module" => Some(Module)
    "flows" => Some(Flow)
    "flow" => Some(Flow)
    "api" => Some(Api)
    "config" => Some(Config)
    "ops" => Some(Ops)
    "testing" => Some(Testing)
    "glossary" => Some(Glossary)
    "faq" => Some(Faq)
    "coverage" => Some(Coverage)
    "index" => Some(Index)
    _ => None
  }
}

///|
/// ASCII lowercase helper for tree-path matching (keeps non-ASCII unchanged).
fn ascii_lower_segment(text : String) -> String {
  let buf = StringBuilder()
  for c in text {
    let code = c.to_int()
    if code >= 65 && code <= 90 {
      buf.write_char((code + 32).unsafe_to_char())
    } else {
      buf.write_char(c)
    }
  }
  buf.to_string()
}

///|
/// The canonical lowercase spelling of the document kind.
pub fn DocKind::to_string(self : DocKind) -> String {
  match self {
    Overview => "overview"
    Architecture => "architecture"
    Layer => "layer"
    Module => "module"
    Flow => "flow"
    Api => "api"
    Config => "config"
    Ops => "ops"
    Testing => "testing"
    Glossary => "glossary"
    Faq => "faq"
    Coverage => "coverage"
    Index => "index"
  }
}

///|
/// The required section skeleton for the kind, in fixed order.
pub fn DocKind::required_sections(self : DocKind) -> Array[String] {
  match self {
    Overview => ["项目概览", "核心组件", "快速开始"]
    Architecture =>
      ["架构概览", "组件边界", "依赖方向", "关键流程"]
    Layer => ["定位与职责", "组成模块", "依赖关系"]
    Module =>
      [
        "定位与职责", "文件与符号", "依赖与被依赖", "关键流程",
        "常见改动点", "排障",
      ]
    Flow => ["流程概述", "参与组件", "执行步骤"]
    Api => ["接口概览", "公开类型", "公开函数"]
    Config => ["配置项", "默认值", "安全约束"]
    Ops => ["构建", "运行", "排障"]
    Testing => ["测试分层", "运行方式", "质量门禁"]
    Glossary => ["术语表"]
    Faq => ["常见问题"]
    Coverage => ["覆盖率概览", "未覆盖文件"]
    Index => ["目录"]
  }
}

///|
/// Required section titles for the page output language (ADR-024).
///
/// Chinese and empty/default tags keep the canonical Chinese titles; every
/// other tag gets the canonical English titles that `heading_matches_required`
/// already accepts. The validation aliases stay unchanged for both languages.
pub fn DocKind::required_sections_for_language(
  self : DocKind,
  language : String,
) -> Array[String] {
  let lower = language.trim().to_owned().to_lower()
  if lower.length() == 0 || lower.has_prefix("zh") {
    return self.required_sections()
  }
  let out : Array[String] = []
  for section in self.required_sections() {
    let aliases = required_section_aliases(section)
    if aliases.length() > 0 {
      out.push(aliases[0])
    } else {
      out.push(section)
    }
  }
  out
}

///|
/// Minimum body character count for the kind (quality report §8.6; first
/// version targets: Architecture 8000, Module 4000).
pub fn DocKind::min_chars(self : DocKind) -> Int32 {
  match self {
    Overview => 1500
    Architecture => 8000
    Layer => 2000
    Module => 4000
    Flow => 1000
    Api => 1000
    Config => 500
    Ops => 500
    Testing => 1000
    Glossary => 200
    Faq => 300
    Coverage => 200
    Index => 100
  }
}

///|
/// Minimum Mermaid diagram count for the kind. Architecture, Flow and Module
/// pages require at least one diagram; all other kinds allow none.
pub fn DocKind::min_diagrams(self : DocKind) -> Int32 {
  match self {
    Architecture | Flow | Module => 1
    _ => 0
  }
}

///|
/// Small-scope floor for the scaled length minimum (ADR-012 §C): below this
/// value a tiny source scope would demand more prose than its evidence can
/// honestly support, so the effective minimum never drops under this floor
/// (but never exceeds the kind's own minimum either).
const SMALL_SCOPE_MIN_CHARS_FLOOR : Int32 = 240

///|
/// Effective body-length minimum for the kind given how many distinct source
/// files the page's evidence scope can honestly offer (ADR-012 §C).
///
/// `available_sources >= 5` or an unknown (negative) value keeps the original
/// `min_chars()` unchanged -- large scopes never get a lower bar. Below five
/// sources the minimum scales linearly with the available count, with a small
/// deterministic floor. This is the single rule shared by the generate gate
/// and `mw validate --strict`.
pub fn DocKind::min_chars_for_available_sources(
  self : DocKind,
  available_sources : Int32,
) -> Int32 {
  let base = self.min_chars()
  if available_sources < 0 || available_sources >= self.min_sources() {
    return base
  }
  let scaled = base * available_sources / self.min_sources()
  let floor = if base < SMALL_SCOPE_MIN_CHARS_FLOOR {
    base
  } else {
    SMALL_SCOPE_MIN_CHARS_FLOOR
  }
  if scaled < floor {
    floor
  } else {
    scaled
  }
}

///|
/// Minimum per-section body length derived from one effective overall minimum
/// (ADR-012 §D, ADR-027).
///
/// The overall minimum is split across the required sections, leaving room for
/// uneven prose while still rejecting a section that is only a heading plus a
/// token sentence: `max(40, effective_min / (section_count * 4))`.
pub fn section_min_chars_for_effective_min(
  effective_min : Int32,
  section_count : Int32,
) -> Int32 {
  let scaled = if section_count > 0 {
    effective_min / (section_count * 4)
  } else {
    effective_min
  }
  if scaled < 40 {
    40
  } else {
    scaled
  }
}

///|
/// Deterministic minimum real content per required section (ADR-012 §D).
///
/// The overall minimum is split across the required sections, leaving room for
/// uneven prose while still rejecting a section that is only a heading plus a
/// token sentence. `max(40, effective_min / (section_count * 4))`.
pub fn DocKind::section_min_chars(
  self : DocKind,
  available_sources : Int32,
) -> Int32 {
  let effective = self.min_chars_for_available_sources(available_sources)
  let sections = self.required_sections().length()
  section_min_chars_for_effective_min(effective, sections)
}

///|
/// Effective body-length minimum for contract validation (ADR-027).
///
/// `full_min` is the small-scope-adjusted kind minimum. A compact budget
/// override may lower it, but the override is clamped into
/// `[min(full_min, full_nominal * 50%), full_min]` so a tampered or stale
/// persisted value can never make the contract vacuous or raise it above the
/// full minimum.
fn contract_effective_min_chars(
  doc_kind : DocKind,
  full_min : Int32,
  compact_min_chars : Int32?,
) -> Int32 {
  match compact_min_chars {
    None => full_min
    Some(value) => {
      let nominal = doc_kind.min_chars()
      let ratio_floor = nominal * PAGE_COMPACT_MIN_RATIO_PERCENT / 100
      let lower = if ratio_floor < full_min { ratio_floor } else { full_min }
      if value < lower {
        lower
      } else if value > full_min {
        full_min
      } else {
        value
      }
    }
  }
}

///|
/// Maximum share of placeholder characters inside required sections, in basis
/// points (2500 = 25%; ADR-012 §D).
pub const CONTRACT_PLACEHOLDER_RATIO_MAX_BPS : Int32 = 2_500

///|
/// Whether this document kind is a package-identity page (ADR-012 §E).
///
/// Package visibility counts only these kinds so documentation-signal pages
/// (config/ops/testing/glossary/faq/coverage/index) never inflate the
/// recognized/deep ratio.
pub fn DocKind::is_package_page(self : DocKind) -> Bool {
  match self {
    Overview | Architecture | Layer | Module | Flow | Api => true
    _ => false
  }
}

///|
/// Minimum distinct source count for the kind (product spec §8.2: five).
pub fn DocKind::min_sources(self : DocKind) -> Int32 {
  match self {
    _ => 5
  }
}

///|
/// Count Unicode scalar values (characters), not UTF-8 bytes.
fn contract_char_count(text : String) -> Int32 {
  let mut count = 0
  for _c in text {
    count = count + 1
  }
  count
}

///|
/// One H2 section collected while checking a page against its contract.
priv struct ContractSection {
  title : String
  blocks : Array[Block]
}

///|
/// Position of the required section matching `text`, if any.
fn contract_required_position(
  required : Array[String],
  text : String,
) -> Int32? {
  let mut index = 0
  while index < required.length() {
    if heading_matches_required(text, required[index]) {
      return Some(index)
    }
    index = index + 1
  }
  None
}

///|
/// Split a page into its H2 sections. The H1 title and `toc` block are
/// structural and belong to no section; nested headings (level >= 3) stay with
/// the H2 section they appear under.
fn contract_sections(page : PageIr) -> Array[ContractSection] {
  let sections : Array[ContractSection] = []
  let mut current : Int32? = None
  for block in page.blocks() {
    match block {
      Heading(heading) =>
        if heading.level() == 1 {
          ()
        } else if heading.level() == 2 {
          sections.push(ContractSection::{
            title: heading.text().trim().to_owned(),
            blocks: [],
          })
          current = Some(sections.length() - 1)
        } else {
          match current {
            Some(index) => sections[index].blocks.push(block)
            None => ()
          }
        }
      Toc => ()
      _ =>
        match current {
          Some(index) => sections[index].blocks.push(block)
          None => ()
        }
    }
  }
  sections
}

///|
/// One required section after placeholder removal, with the placeholder
/// characters it carried (ADR-012 §D).
priv struct ContractSectionBody {
  title : String
  text : String
  placeholder_chars : Int32
}

///|
/// Render every required section body separately: only the body of required
/// sections counts, placeholder paragraphs are removed from `text` and their
/// character count is preserved for the placeholder-ratio check. The H1,
/// `toc`, preamble and `补充说明` appendix never count.
fn contract_required_section_bodies(
  page : PageIr,
  sections : Array[ContractSection],
  required : Array[String],
  body_limit : Int32,
) -> Array[ContractSectionBody] {
  let out : Array[ContractSectionBody] = []
  let mut index = 0
  while index < body_limit {
    let section = sections[index]
    match contract_required_position(required, section.title) {
      Some(_) => {
        let blocks : Array[Block] = []
        blocks.push(Heading(HeadingBlock::{ level: 2, text: section.title, }))
        let mut placeholders = 0
        for block in section.blocks {
          match block {
            Paragraph(paragraph) =>
              if is_placeholder_paragraph(paragraph.text()) {
                placeholders = placeholders +
                  contract_char_count(paragraph.text())
              } else {
                blocks.push(block)
              }
            _ => blocks.push(block)
          }
        }
        let text = match
          PageIr::from_blocks(page.page_id(), page.confidence(), blocks) {
          Ok(filtered) => filtered.render_body()
          Err(_) => ""
        }
        out.push(ContractSectionBody::{
          title: section.title,
          text,
          placeholder_chars: placeholders,
        })
      }
      None => ()
    }
    index = index + 1
  }
  out
}

///|
/// Accepted English aliases for one canonical required section, with the
/// canonical English title first (used by language-localized prompts and
/// heading matching alike; ADR-024).
fn required_section_aliases(required : String) -> Array[String] {
  if required == "项目概览" {
    ["Overview", "Project Overview"]
  } else if required == "核心组件" {
    ["Core Components", "Key Components", "Components"]
  } else if required == "快速开始" {
    ["Quick Start", "Getting Started"]
  } else if required == "架构概览" {
    ["Architecture Overview"]
  } else if required == "组件边界" {
    ["Component Boundaries", "Boundaries"]
  } else if required == "依赖方向" {
    ["Dependency Direction", "Dependencies"]
  } else if required == "关键流程" {
    ["Key Flows", "Key Flow", "Flows"]
  } else if required == "定位与职责" {
    ["Responsibilities", "Positioning and Responsibilities"]
  } else if required == "文件与符号" {
    ["Files and Symbols"]
  } else if required == "依赖与被依赖" {
    ["Dependencies", "Depends On and Used By"]
  } else if required == "常见改动点" {
    ["Common Changes", "Where to Change"]
  } else if required == "排障" {
    ["Troubleshooting"]
  } else if required == "组成模块" {
    ["Modules", "Components"]
  } else if required == "依赖关系" {
    ["Dependencies", "Dependency Relationships"]
  } else if required == "流程概述" {
    ["Flow Overview"]
  } else if required == "参与组件" {
    ["Participants", "Participating Components"]
  } else if required == "执行步骤" {
    ["Execution Steps", "Steps"]
  } else if required == "接口概览" {
    ["API Overview", "Interface Overview"]
  } else if required == "公开类型" {
    ["Public Types"]
  } else if required == "公开函数" {
    ["Public Functions"]
  } else if required == "配置项" {
    ["Configuration", "Configuration Options"]
  } else if required == "默认值" {
    ["Defaults"]
  } else if required == "安全约束" {
    ["Security Constraints"]
  } else if required == "构建" {
    ["Build", "Building"]
  } else if required == "运行" {
    ["Run", "Running"]
  } else if required == "测试分层" {
    ["Test Layers", "Testing Layers"]
  } else if required == "运行方式" {
    ["How to Run", "Running Tests"]
  } else if required == "质量门禁" {
    ["Quality Gates"]
  } else if required == "术语表" {
    ["Glossary"]
  } else if required == "常见问题" {
    ["FAQ", "Frequently Asked Questions"]
  } else if required == "覆盖率概览" {
    ["Coverage Overview"]
  } else if required == "未覆盖文件" {
    ["Uncovered Files"]
  } else if required == "目录" {
    ["Contents", "Table of Contents"]
  } else {
    []
  }
}

///|
/// True when a heading text satisfies a required section, accepting the
/// canonical Chinese name or a small set of common English equivalents.
fn heading_matches_required(text : String, required : String) -> Bool {
  let h = text.trim().to_owned()
  if h == required {
    return true
  }
  for candidate in required_section_aliases(required) {
    if h == candidate {
      return true
    }
  }
  false
}

///|
/// Push `value` onto `out` unless already present.
fn contract_push_unique(out : Array[String], value : String) -> Unit {
  for existing in out {
    if existing == value {
      return
    }
  }
  out.push(value)
}

///|
/// Count distinct cited sources, resolving evidence ids to source paths when
/// an evidence pool is supplied.
fn contract_distinct_sources(
  page : PageIr,
  evidence_pool : Array[@model.Evidence]?,
) -> Int32 {
  let distinct : Array[String] = []
  let cited = page.cited_evidence_ids()
  match evidence_pool {
    None =>
      for evidence_id in cited {
        contract_push_unique(distinct, evidence_id)
      }
    Some(pool) =>
      for evidence_id in cited {
        let mut matched : String? = None
        for candidate in pool {
          if candidate.evidence_id() == evidence_id {
            matched = Some(candidate.path().to_string())
            break
          }
        }
        match matched {
          Some(path) => contract_push_unique(distinct, path)
          None => ()
        }
      }
  }
  distinct.length()
}

///|
/// Validate one page against its document-kind contract.
///
/// Always checks:
/// - every required section for `doc_kind` appears as an H2 heading in the page
///   body (canonical Chinese name or an accepted English alias); a heading that
///   only exists inside the `补充说明` appendix does not satisfy it;
/// - the body H2 sequence matches `required_sections()` exactly: missing
///   sections (`ContractMissingSection`), out-of-order sections
///   (`ContractSectionOrder`) and extra sections outside the appendix
///   (`ContractUnexpectedSection`) are blocking;
/// - the `补充说明` appendix, when present, is the single final H2 group
///   (`ContractAppendixMisplaced`);
/// - a kind that requires diagrams has at least `min_diagrams` Mermaid blocks,
///   and every Mermaid block carries at least one evidence id (a diagram
///   without a source is blocking for every kind);
/// - an Architecture page also carries at least one evidence-bearing Mermaid
///   diagram inside its anchored required section `架构概览`
///   (`ContractMissingSystemDiagram`, ADR-008 C2 / ADR-014);
/// - at least `min_sources` distinct sources are cited (paths resolved through
///   `evidence` when supplied, distinct evidence ids otherwise); when the
///   caller supplies `available_sources` below that target (a small page scope
///   with fewer usable source files), the target is lowered to that available
///   count, mirroring the documented `SourcesWaived` exemption;
/// - the body text inside required sections has at least `min_chars` Unicode
///   characters. The H1 title, `toc`, preamble and appendix do not count, and
///   renderer placeholder paragraphs are always excluded (a `待补充：<章节>。`
///   gap can never pad a page up to the minimum);
/// - a `toc` block is present.
///
/// Renderer placeholder paragraphs are reported as a non-blocking
/// `ContractPlaceholderSections` warning naming the affected sections; the
/// detail carries only counts and section names, never model prose.
///
/// When `markdown` (the complete rendered page) is supplied:
/// - the rendered TOC must match the page headings (`ContractTocMismatch`);
/// - the rendered frontmatter block is validated against `context` when
///   supplied, otherwise by shape (`FrontmatterMalformed`,
///   `FrontmatterMissingField`, ...).
///
/// When `compact_min_chars` is supplied (ADR-027), it is the compact floor
/// derived from the granted output budget; the effective body and per-section
/// minima are lowered to it (clamped to the deterministic 50% floor and the
/// full minimum) so generation and `validate --strict` share one contract.
///
/// Issues are appended in a fixed order, so the result is deterministic.
pub fn validate_page_contract(
  page : PageIr,
  doc_kind : DocKind,
  markdown? : String,
  context? : RenderContext,
  evidence? : Array[@model.Evidence],
  available_sources? : Int32,
  compact_min_chars? : Int32,
) -> ValidationReport {
  let errors : Array[ValidationIssue] = []
  let all_headings : Array[HeadingBlock] = []
  let placeholder_sections : Array[String] = []
  let mut placeholder_count = 0
  let mut current_section = ""
  let mut diagram_count = 0
  let mut has_toc = false
  let required_sections = doc_kind.required_sections()
  let sections = contract_sections(page)
  // ADR-008 C2 / ADR-014: an Architecture page must carry at least one
  // evidence-bearing Mermaid diagram inside its anchored section `架构概览`
  // (either the injected system diagram or a supplementary model diagram).
  if doc_kind == Architecture {
    let mut anchor_grounded = false
    for section in sections {
      if heading_matches_required(section.title, "架构概览") {
        for block in section.blocks {
          match block {
            Mermaid(mermaid) =>
              if mermaid.evidence_ids().length() > 0 {
                anchor_grounded = true
              }
            _ => ()
          }
        }
      }
    }
    if !anchor_grounded {
      errors.push(
        ValidationIssue::make(
          ContractMissingSystemDiagram,
          "sections",
          "architecture page requires at least one evidence-bearing Mermaid diagram in the anchored section 架构概览",
        ),
      )
    }
  }
  let blocks = page.blocks()
  let mut block_index = 0
  while block_index < blocks.length() {
    match blocks[block_index] {
      Heading(heading) => {
        current_section = heading.text().trim().to_owned()
        all_headings.push(heading)
      }
      Paragraph(paragraph) =>
        if is_placeholder_paragraph(paragraph.text()) {
          placeholder_count = placeholder_count + 1
          if current_section.length() > 0 {
            contract_push_unique(placeholder_sections, current_section)
          }
        }
      Mermaid(mermaid) => {
        diagram_count = diagram_count + 1
        if mermaid.evidence_ids().length() == 0 {
          errors.push(
            ValidationIssue::make(
              ContractDiagramWithoutEvidence,
              "blocks[" + block_index.to_string() + "].evidence_ids",
              "Mermaid diagram must carry at least one evidence id",
            ),
          )
        }
      }
      Toc => has_toc = true
      _ => ()
    }
    block_index = block_index + 1
  }
  let appendix_title = appendix_section_title()
  let mut appendix_count = 0
  let mut first_appendix = -1
  let mut section_index = 0
  while section_index < sections.length() {
    if sections[section_index].title == appendix_title {
      appendix_count = appendix_count + 1
      if first_appendix < 0 {
        first_appendix = section_index
      }
    }
    section_index = section_index + 1
  }
  let mut body_limit = sections.length()
  let mut appendix_misplaced = false
  if appendix_count > 0 {
    body_limit = first_appendix
    if appendix_count > 1 || first_appendix != sections.length() - 1 {
      appendix_misplaced = true
    }
  }
  let headings : Array[String] = []
  let mut body_index = 0
  while body_index < body_limit {
    headings.push(sections[body_index].title)
    body_index = body_index + 1
  }
  for required in required_sections {
    let mut found = false
    for heading in headings {
      if heading_matches_required(heading, required) {
        found = true
        break
      }
    }
    if !found {
      errors.push(
        ValidationIssue::make(
          ContractMissingSection,
          "headings",
          "missing required section for " +
          doc_kind.to_string() +
          ": " +
          required,
        ),
      )
    }
  }
  let matched : Array[Int32] = []
  let unexpected : Array[String] = []
  for heading in headings {
    match contract_required_position(required_sections, heading) {
      Some(position) => matched.push(position)
      None => contract_push_unique(unexpected, heading)
    }
  }
  let present_expected : Array[Int32] = []
  let mut required_index = 0
  while required_index < required_sections.length() {
    let mut present = false
    for position in matched {
      if position == required_index {
        present = true
        break
      }
    }
    if present {
      present_expected.push(required_index)
    }
    required_index = required_index + 1
  }
  let mut order_ok = matched.length() == present_expected.length()
  let mut order_index = 0
  while order_ok && order_index < matched.length() {
    if matched[order_index] != present_expected[order_index] {
      order_ok = false
    }
    order_index = order_index + 1
  }
  if !order_ok {
    errors.push(
      ValidationIssue::make(
        ContractSectionOrder,
        "headings",
        "sections do not follow the required order for " + doc_kind.to_string(),
      ),
    )
  }
  for heading in unexpected {
    errors.push(
      ValidationIssue::make(
        ContractUnexpectedSection,
        "headings",
        "section outside the appendix is not required for " +
        doc_kind.to_string() +
        ": " +
        heading,
      ),
    )
  }
  if appendix_misplaced {
    errors.push(
      ValidationIssue::make(
        ContractAppendixMisplaced,
        "headings",
        "the " + appendix_title + " appendix must be the single final H2 group",
      ),
    )
  }
  let required_diagrams = doc_kind.min_diagrams()
  if diagram_count < required_diagrams {
    errors.push(
      ValidationIssue::make(
        ContractMissingDiagram,
        "blocks",
        "page kind " +
        doc_kind.to_string() +
        " requires at least " +
        required_diagrams.to_string() +
        " Mermaid diagram(s), found " +
        diagram_count.to_string(),
      ),
    )
  }
  let distinct_sources = contract_distinct_sources(page, evidence)
  let base_required_sources = doc_kind.min_sources()
  let required_sources = match available_sources {
    Some(available) =>
      if available >= 0 && available < base_required_sources {
        available
      } else {
        base_required_sources
      }
    None => base_required_sources
  }
  if distinct_sources < required_sources {
    errors.push(
      ValidationIssue::make(
        ContractInsufficientSources,
        "page",
        "cited " +
        distinct_sources.to_string() +
        " distinct source(s), required " +
        required_sources.to_string(),
      ),
    )
  }
  let section_bodies = contract_required_section_bodies(
    page, sections, required_sections, body_limit,
  )
  let mut body_chars = 0
  let mut placeholder_chars = 0
  for section_body in section_bodies {
    body_chars = body_chars + contract_char_count(section_body.text)
    placeholder_chars = placeholder_chars + section_body.placeholder_chars
  }
  let chars = body_chars
  let full_min = doc_kind.min_chars_for_available_sources(required_sources)
  let min_chars = contract_effective_min_chars(
    doc_kind, full_min, compact_min_chars,
  )
  if chars < min_chars {
    errors.push(
      ValidationIssue::make(
        ContractTooShort,
        "page",
        "page body has " +
        chars.to_string() +
        " chars, minimum for " +
        doc_kind.to_string() +
        " is " +
        min_chars.to_string(),
      ),
    )
  }
  // ADR-012 §D: every required section must carry real content, and
  // placeholder text may not dominate the counted body.
  let section_min = section_min_chars_for_effective_min(
    min_chars,
    required_sections.length(),
  )
  for section_body in section_bodies {
    let section_chars = contract_char_count(section_body.text)
    if section_chars < section_min {
      errors.push(
        ValidationIssue::make(
          ContractSectionTooShort,
          "headings",
          "section " +
          section_body.title +
          " has " +
          section_chars.to_string() +
          " chars, minimum is " +
          section_min.to_string(),
        ),
      )
    }
  }
  if placeholder_chars > 0 {
    let total = chars + placeholder_chars
    if total > 0 &&
      placeholder_chars * 10_000 / total > CONTRACT_PLACEHOLDER_RATIO_MAX_BPS {
      errors.push(
        ValidationIssue::make(
          ContractPlaceholderRatio,
          "blocks",
          "placeholder text is " +
          (placeholder_chars * 10_000 / total).to_string() +
          " bps of the required-section body, maximum is " +
          CONTRACT_PLACEHOLDER_RATIO_MAX_BPS.to_string(),
        ),
      )
    }
  }
  if !has_toc {
    errors.push(
      ValidationIssue::make(
        ContractMissingToc,
        "blocks",
        "page contract requires a toc block",
      ),
    )
  }
  let warnings : Array[ValidationIssue] = []
  if placeholder_count > 0 {
    let mut names = ""
    for section in placeholder_sections {
      if names.length() > 0 {
        names = names + "、"
      }
      names = names + section
    }
    let suffix = if names.length() > 0 { ": " + names } else { "" }
    warnings.push(
      ValidationIssue::make(
        ContractPlaceholderSections,
        "blocks",
        "page contains " +
        placeholder_count.to_string() +
        " placeholder section paragraph(s)" +
        suffix,
      ),
    )
  }
  let mut report = ValidationReport::{
    errors,
    warnings,
    source_exemption: None,
  }
  match markdown {
    Some(rendered) => {
      if has_toc {
        let expected_toc = render_toc(all_headings)
        if !rendered.contains(expected_toc) {
          report = report.merge(ValidationReport::{
            errors: [
              ValidationIssue::make(
                ContractTocMismatch,
                "toc",
                "rendered table of contents does not match the page headings",
              ),
            ],
            warnings: [],
            source_exemption: None,
          })
        }
      }
      let frontmatter_report = match context {
        Some(ctx) => validate_rendered_frontmatter(rendered, ctx)
        None => validate_rendered_frontmatter_shape(rendered)
      }
      report = report.merge(frontmatter_report)
    }
    None => ()
  }
  report
}
