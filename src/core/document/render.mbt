// Deterministic Markdown rendering and frontmatter generation.
//
// Rendering is a pure function of its inputs: the same `PageIr` (and the same
// `RenderContext`) always produces byte-identical output. All system metadata
// comes from `RenderContext`; the model IR can never supply or override it.

///|
/// Escape model-supplied text into literal Markdown text.
///
/// Security rules (architecture §5.3):
/// - `<`, `>`, `&` become HTML entities, so raw HTML can never be emitted;
/// - every ASCII punctuation character gets a CommonMark backslash escape,
///   which neutralizes image/link syntax (`![...](...)`), emphasis, headings,
///   lists, tables and URI schemes (`javascript:` becomes `javascript\:`).
///
/// The rendered Markdown is byte-stable and visually equal to the input text.
fn escape_text(text : String) -> String {
  let mut out = ""
  for c in text {
    if c == '&' {
      out = out + "&amp;"
    } else if c == '<' {
      out = out + "&lt;"
    } else if c == '>' {
      out = out + "&gt;"
    } else if c.is_ascii_punctuation() {
      out = out + "\\" + c.to_string()
    } else {
      out = out + c.to_string()
    }
  }
  out
}

///|
/// Join strings with a separator.
fn join_strings(items : Array[String], sep : String) -> String {
  let mut out = ""
  let mut index = 0
  while index < items.length() {
    if index > 0 {
      out = out + sep
    }
    out = out + items[index]
    index = index + 1
  }
  out
}

///|
/// Push `value` onto `out` unless already present.
fn push_unique_string(out : Array[String], value : String) -> Unit {
  for existing in out {
    if existing == value {
      return
    }
  }
  out.push(value)
}

///|
/// The callout blockquote prefix for each kind. `Inference` reuses the same
/// `> 推断：` marker as inference claims so an inference never looks like a fact.
fn callout_prefix(kind : CalloutKind) -> String {
  match kind {
    Note => "> 注意："
    Warning => "> 警告："
    Inference => "> 推断："
  }
}

///|
/// Render a validated Mermaid diagram as a fenced block (no trailing newline).
fn render_mermaid_fence(diagram : MermaidDiagram) -> String {
  "```mermaid\n" + diagram.source() + "```"
}

///|
/// Render a table block deterministically. Cells are escaped with
/// `escape_text`, so `|` and markup characters cannot break the table.
fn render_table(headers : Array[String], rows : Array[Array[String]]) -> String {
  let lines : Array[String] = []
  let mut header_line = "|"
  for cell in headers {
    header_line = header_line + " " + escape_text(cell) + " |"
  }
  lines.push(header_line)
  let mut sep_line = "|"
  let mut sep_index = 0
  while sep_index < headers.length() {
    sep_line = sep_line + " --- |"
    sep_index = sep_index + 1
  }
  lines.push(sep_line)
  for row in rows {
    let mut line = "|"
    for cell in row {
      line = line + " " + escape_text(cell) + " |"
    }
    lines.push(line)
  }
  join_strings(lines, "\n")
}

///|
/// Length of the longest run of backticks in `text`.
fn longest_backtick_run(text : String) -> Int32 {
  let mut longest = 0
  let mut current = 0
  for c in text {
    if c == '`' {
      current = current + 1
      if current > longest {
        longest = current
      }
    } else {
      current = 0
    }
  }
  longest
}

///|
/// Render a code block with a fence longer than any backtick run in the text,
/// so literal code containing fences can never close the block early.
fn render_code_fence(language : String, text : String) -> String {
  let run = longest_backtick_run(text)
  let fence_len = if run + 1 > 3 { run + 1 } else { 3 }
  let fence = "`".repeat(fence_len)
  let ends_with_newline = text.length() > 0 &&
    text.at(text.length() - 1).to_int() == 10
  let tail = if ends_with_newline { "" } else { "\n" }
  fence + language + "\n" + text + tail + fence
}

///|
/// Render a list block (`-` bullets or `1.` numbering), escaping every item.
fn render_list(ordered : Bool, items : Array[String]) -> String {
  let lines : Array[String] = []
  let mut index : Int32 = 0
  for item in items {
    let marker = if ordered { (index + 1).to_string() + ". " } else { "- " }
    lines.push(marker + escape_text(item))
    index = index + 1
  }
  join_strings(lines, "\n")
}

///|
/// Expand a `toc` block from the page's actual heading blocks, so the table of
/// contents always matches the rendered headings. Indentation follows heading
/// depth; heading text is escaped like any other model text.
fn render_toc(headings : Array[HeadingBlock]) -> String {
  if headings.length() == 0 {
    return "**目录**\n\n_（本页暂无标题）_"
  }
  let lines : Array[String] = []
  for heading in headings {
    let level = heading.level()
    let indent = if level > 1 { "  ".repeat(level - 1) } else { "" }
    lines.push(indent + "- " + escape_text(heading.text()))
  }
  "**目录**\n\n" + join_strings(lines, "\n")
}

///|
/// Render one block as a Markdown chunk without citation links (no trailing
/// newline). New evidence-carrying blocks render their readable content; the
/// cited renderer adds the resolver-generated links.
fn render_block(block : Block, headings : Array[HeadingBlock]) -> String {
  match block {
    Heading(heading) =>
      "#".repeat(heading.level()) + " " + escape_text(heading.text())
    Claim(claim) =>
      match claim.kind() {
        Fact => escape_text(claim.text())
        Inference => "> 推断：" + escape_text(claim.text())
      }
    Paragraph(paragraph) => escape_text(paragraph.text())
    Mermaid(block) => render_mermaid_fence(block.diagram)
    Table(block) => render_table(block.headers, block.rows)
    Code(block) => render_code_fence(block.language, block.text)
    List(block) => render_list(block.ordered, block.items)
    Callout(block) => callout_prefix(block.kind) + escape_text(block.text)
    Toc => render_toc(headings)
    Citation(block) => {
      let ids : Array[String] = []
      for evidence_id in block.evidence_ids {
        ids.push(evidence_id)
      }
      "**来源**：" + join_strings(ids, "、")
    }
  }
}

///|
/// Render the page body as deterministic Markdown.
///
/// Rules:
/// - blocks are rendered in IR order and separated by exactly one blank line
///   (`\n\n`);
/// - a heading renders as `#` repeated `level` times, one space, then escaped
///   text;
/// - an inference claim is prefixed with `> 推断：` so it can never masquerade
///   as a fact; a fact is rendered as plain escaped text;
/// - the output ends with exactly one `\n`; an empty block list renders as the
///   empty string;
/// - evidence links are not fabricated here: `render_body_with_citations`
///   resolves evidence ids to resolver-generated links, so this variant only
///   renders readable body text (raw evidence ids for a standalone citation).
pub fn PageIr::render_body(self : PageIr) -> String {
  let headings : Array[HeadingBlock] = []
  for block in self.blocks {
    match block {
      Heading(heading) => headings.push(heading)
      _ => ()
    }
  }
  let chunks : Array[String] = []
  for block in self.blocks {
    chunks.push(render_block(block, headings))
  }
  let mut out = ""
  let mut index = 0
  while index < chunks.length() {
    if index > 0 {
      out = out + "\n\n"
    }
    out = out + chunks[index]
    index = index + 1
  }
  if chunks.length() > 0 {
    out = out + "\n"
  }
  out
}

///|
/// Resolve one evidence id against `pool` and the caller's `resolver`.
///
/// Returns the rendered `Citation` and the source path. An id missing from the
/// pool yields `InvalidEvidenceId` (the message never echoes model content);
/// an unsafe target yields `UnsafeLink`.
fn resolve_citation_for_id(
  pool : Array[@model.Evidence],
  resolver : LinkResolver,
  evidence_id : String,
) -> Result[(Citation, String), DocumentError] {
  match find_evidence(pool, evidence_id) {
    None =>
      Err(
        InvalidEvidenceId(
          "citation evidence id is not in the supplied evidence pool",
        ),
      )
    Some(evidence) =>
      match resolver.resolve(evidence) {
        Ok(citation) => Ok((citation, evidence.path().to_string()))
        Err(e) => Err(e)
      }
  }
}

///|
/// Render inline citations for `ids`: each id resolves through the resolver and
/// the rendered citations are joined with a single space. Empty ids render an
/// empty suffix, so callers can append directly.
fn render_inline_citations(
  ids : Array[String],
  pool : Array[@model.Evidence],
  resolver : LinkResolver,
) -> Result[String, DocumentError] {
  let rendered : Array[String] = []
  for evidence_id in ids {
    match resolve_citation_for_id(pool, resolver, evidence_id) {
      Ok(pair) => rendered.push(pair.0.render())
      Err(e) => return Err(e)
    }
  }
  Ok(join_strings(rendered, " "))
}

///|
/// Render a deduplicated citation list joined by `、`. With `dedupe_by_path`
/// true only the first citation per distinct source path is kept (page-header
/// file list); otherwise duplicates are removed by evidence id (section and
/// figure source lines).
fn render_citation_list(
  ids : Array[String],
  pool : Array[@model.Evidence],
  resolver : LinkResolver,
  dedupe_by_path : Bool,
) -> Result[String, DocumentError] {
  let seen : Array[String] = []
  let rendered : Array[String] = []
  for evidence_id in ids {
    match resolve_citation_for_id(pool, resolver, evidence_id) {
      Ok(pair) => {
        let key = if dedupe_by_path { pair.1 } else { evidence_id }
        let mut duplicate = false
        for existing in seen {
          if existing == key {
            duplicate = true
            break
          }
        }
        if !duplicate {
          seen.push(key)
          rendered.push(pair.0.render())
        }
      }
      Err(e) => return Err(e)
    }
  }
  Ok(join_strings(rendered, "、"))
}

///|
/// Render one block with resolver-generated citations.
///
/// Every evidence-carrying block gets a visible source: claims and callouts
/// append inline citations; `mermaid` / `table` / `code` / `list` append a
/// source line after the original block (`**图表来源**` / `**表格来源**` /
/// `**代码来源**` / `**列表来源**`); a `citation` block renders `**来源**`.
/// Blocks without evidence ids keep their plain rendering unchanged.
fn render_block_with_citations(
  block : Block,
  headings : Array[HeadingBlock],
  pool : Array[@model.Evidence],
  resolver : LinkResolver,
) -> Result[String, DocumentError] {
  let block_ids = block.evidence_ids()
  match block {
    Heading(heading) =>
      Ok("#".repeat(heading.level()) + " " + escape_text(heading.text()))
    Claim(claim) => {
      let base = match claim.kind() {
        Fact => escape_text(claim.text())
        Inference => "> 推断：" + escape_text(claim.text())
      }
      match render_inline_citations(block_ids, pool, resolver) {
        Ok(suffix) => Ok(base + suffix)
        Err(e) => Err(e)
      }
    }
    Paragraph(paragraph) => Ok(escape_text(paragraph.text()))
    Mermaid(block) => {
      let fence = render_mermaid_fence(block.diagram)
      if block_ids.length() == 0 {
        Ok(fence)
      } else {
        match render_citation_list(block_ids, pool, resolver, false) {
          Ok(sources) => Ok(fence + "\n\n**图表来源**：" + sources)
          Err(e) => Err(e)
        }
      }
    }
    Table(block) => {
      let table = render_table(block.headers, block.rows)
      if block_ids.length() == 0 {
        Ok(table)
      } else {
        match render_citation_list(block_ids, pool, resolver, false) {
          Ok(sources) => Ok(table + "\n\n**表格来源**：" + sources)
          Err(e) => Err(e)
        }
      }
    }
    Code(block) => {
      let fence = render_code_fence(block.language, block.text)
      if block_ids.length() == 0 {
        Ok(fence)
      } else {
        match render_citation_list(block_ids, pool, resolver, false) {
          Ok(sources) => Ok(fence + "\n\n**代码来源**：" + sources)
          Err(e) => Err(e)
        }
      }
    }
    List(block) => {
      let rendered = render_list(block.ordered, block.items)
      if block_ids.length() == 0 {
        Ok(rendered)
      } else {
        match render_citation_list(block_ids, pool, resolver, false) {
          Ok(sources) => Ok(rendered + "\n\n**列表来源**：" + sources)
          Err(e) => Err(e)
        }
      }
    }
    Callout(block) => {
      let base = callout_prefix(block.kind) + escape_text(block.text)
      match render_inline_citations(block_ids, pool, resolver) {
        Ok(suffix) => Ok(base + suffix)
        Err(e) => Err(e)
      }
    }
    Toc => Ok(render_toc(headings))
    Citation(_) =>
      match render_citation_list(block_ids, pool, resolver, false) {
        Ok(sources) => Ok("**来源**：" + sources)
        Err(e) => Err(e)
      }
  }
}

///|
/// Render the page body with resolver-generated citation links.
///
/// Citation links never come from the model: every `evidence_id` is looked up
/// in `pool` and resolved through `resolver` (`relative`, `remote` or `none`).
/// Every evidence-bearing block therefore has a visible source: inline
/// citations on claims/callouts; `**图表来源**` / `**表格来源**` /
/// `**代码来源**` / `**列表来源**` lines after the original `mermaid` / `table`
/// / `code` / `list` block; and `**来源**` for a standalone `citation` block.
/// The renderer also emits a page-header cited-files line
/// (`> **本文引用的文件**：...`, de-duplicated by source path) and a
/// `**本节来源**：...` line at the end of every section that cited at least one
/// evidence id (flushed before each H1/H2 heading and at the end of the page).
/// The output is deterministic and never contains a bare evidence id: model
/// text is escaped, and every source appears as a resolver-generated
/// `[path:Lstart-Lend](href)` citation (or the plain label in `none` mode).
pub fn PageIr::render_body_with_citations(
  self : PageIr,
  resolver : LinkResolver,
  pool : Array[@model.Evidence],
) -> Result[String, DocumentError] {
  let headings : Array[HeadingBlock] = []
  let all_ids : Array[String] = []
  for block in self.blocks {
    match block {
      Heading(heading) => headings.push(heading)
      _ => ()
    }
    for evidence_id in block.evidence_ids() {
      all_ids.push(evidence_id)
    }
  }
  let chunks : Array[String] = []
  if all_ids.length() > 0 {
    match render_citation_list(all_ids, pool, resolver, true) {
      Ok(header_sources) =>
        if header_sources.length() > 0 {
          chunks.push("> **本文引用的文件**：" + header_sources)
        }
      Err(e) => return Err(e)
    }
  }
  let mut section_ids : Array[String] = []
  for block in self.blocks {
    match block {
      Heading(heading) =>
        if heading.level() <= 2 && section_ids.length() > 0 {
          match render_citation_list(section_ids, pool, resolver, false) {
            Ok(sources) => chunks.push("**本节来源**：" + sources)
            Err(e) => return Err(e)
          }
          section_ids = []
        }
      _ => ()
    }
    let rendered = match
      render_block_with_citations(block, headings, pool, resolver) {
      Ok(s) => s
      Err(e) => return Err(e)
    }
    chunks.push(rendered)
    for evidence_id in block.evidence_ids() {
      push_unique_string(section_ids, evidence_id)
    }
  }
  if section_ids.length() > 0 {
    match render_citation_list(section_ids, pool, resolver, false) {
      Ok(sources) => chunks.push("**本节来源**：" + sources)
      Err(e) => return Err(e)
    }
  }
  let mut out = ""
  let mut index = 0
  while index < chunks.length() {
    if index > 0 {
      out = out + "\n\n"
    }
    out = out + chunks[index]
    index = index + 1
  }
  if chunks.length() > 0 {
    out = out + "\n"
  }
  Ok(out)
}

///|
/// System-injected page metadata used to generate frontmatter.
///
/// These values come from the caller (plan, config and the actual accepted
/// evidence), never from the model IR. Construct instances with
/// `RenderContext::make`, which validates every field.
#derive(Eq, Debug)
pub struct RenderContext {
  title : String
  slug : @model.RepoPath
  order : Int32
  generated_at : String
  commit : String
  model : String
  language : String
  confidence : Confidence
  sources : Array[@model.RepoPath]
}

///|
/// True when `text` is not a single printable line.
///
/// Rejected: C0 controls (`< 0x20`), DEL (`0x7F`), C1 controls (`0x80..0x9F`,
/// including NEL), and the Unicode line/paragraph separators U+2028/U+2029.
/// The Unicode line breaks matter because YAML parsers treat them as line
/// breaks inside double-quoted scalars, which would silently rewrite the value.
fn has_control_char(text : String) -> Bool {
  for c in text {
    let code = c.to_int()
    if code < 32 ||
      (code >= 127 && code <= 159) ||
      code == 0x2028 ||
      code == 0x2029 {
      return true
    }
  }
  false
}

///|
/// Sort repository paths by code-unit order and drop duplicate paths.
///
/// This makes the `sources` frontmatter list canonical regardless of the order
/// in which accepted evidence was handed to the document layer.
fn canonical_sources(input : Array[@model.RepoPath]) -> Array[@model.RepoPath] {
  let sorted : Array[@model.RepoPath] = []
  for path in input {
    sorted.push(path)
  }
  let n = sorted.length()
  let mut i = 1
  while i < n {
    let current = sorted[i]
    let mut place = i
    let mut j = i - 1
    while j >= 0 && sorted[j].compare(current) > 0 {
      sorted[j + 1] = sorted[j]
      place = j
      j = j - 1
    }
    sorted[place] = current
    i = i + 1
  }
  let out : Array[@model.RepoPath] = []
  for path in sorted {
    let duplicate = out.length() > 0 &&
      out[out.length() - 1].to_string() == path.to_string()
    if !duplicate {
      out.push(path)
    }
  }
  out
}

///|
/// Build a validated `RenderContext`.
///
/// `slug` must be a valid repository-relative path (validated by
/// `@model.RepoPath::parse`) **and** a single printable line; every source path
/// is held to the same single-line rule. `@model.RepoPath` alone only rejects
/// NUL/backslash, so a path containing `\n`, C1 controls or U+2028/U+2029 would
/// otherwise survive into the YAML frontmatter and be silently rewritten by a
/// YAML parser. `sources` is sorted and de-duplicated so the frontmatter is
/// canonical. Never panics; invalid input yields a `DocumentError`.
pub fn RenderContext::make(
  title : String,
  slug : String,
  order : Int32,
  generated_at : String,
  commit : String,
  model : String,
  language : String,
  confidence : Confidence,
  sources : Array[@model.RepoPath],
) -> Result[RenderContext, DocumentError] {
  if title.length() == 0 {
    return Err(EmptyTitle)
  }
  if has_control_char(title) {
    return Err(InvalidText("title"))
  }
  if has_control_char(slug) {
    return Err(InvalidText("slug"))
  }
  let parsed_slug = match @model.RepoPath::parse(slug) {
    Ok(p) => p
    Err(e) => return Err(InvalidSlug(e.message()))
  }
  if generated_at.length() == 0 {
    return Err(EmptyGeneratedAt)
  }
  if has_control_char(generated_at) {
    return Err(InvalidText("generated_at"))
  }
  if commit.length() == 0 {
    return Err(EmptyCommit)
  }
  if has_control_char(commit) {
    return Err(InvalidText("commit"))
  }
  if model.length() == 0 {
    return Err(EmptyModel)
  }
  if has_control_char(model) {
    return Err(InvalidText("model"))
  }
  if language.length() == 0 {
    return Err(EmptyLanguage)
  }
  if has_control_char(language) {
    return Err(InvalidText("language"))
  }
  let mut source_index = 0
  for source in sources {
    if has_control_char(source.to_string()) {
      return Err(InvalidText("sources[" + source_index.to_string() + "]"))
    }
    source_index = source_index + 1
  }
  Ok(RenderContext::{
    title,
    slug: parsed_slug,
    order,
    generated_at,
    commit,
    model,
    language,
    confidence,
    sources: canonical_sources(sources),
  })
}

///|
/// The system-injected page title.
pub fn RenderContext::title(self : RenderContext) -> String {
  self.title
}

///|
/// The validated system-injected slug.
pub fn RenderContext::slug(self : RenderContext) -> @model.RepoPath {
  self.slug
}

///|
/// The system-injected navigation order.
pub fn RenderContext::order(self : RenderContext) -> Int32 {
  self.order
}

///|
/// The caller-supplied generation timestamp (this package never reads a clock).
pub fn RenderContext::generated_at(self : RenderContext) -> String {
  self.generated_at
}

///|
/// The caller-supplied commit the page was generated from.
pub fn RenderContext::commit(self : RenderContext) -> String {
  self.commit
}

///|
/// The caller-supplied model identity.
pub fn RenderContext::model(self : RenderContext) -> String {
  self.model
}

///|
/// The caller-supplied output language.
pub fn RenderContext::language(self : RenderContext) -> String {
  self.language
}

///|
/// The system-injected page confidence (independent of `PageIr.confidence`).
pub fn RenderContext::confidence(self : RenderContext) -> Confidence {
  self.confidence
}

///|
/// The canonical (sorted, de-duplicated) source paths.
pub fn RenderContext::sources(
  self : RenderContext,
) -> ArrayView[@model.RepoPath] {
  self.sources[:]
}

///|
/// Quote a scalar for YAML using a double-quoted string with `"` and `\`
/// escaped. `RenderContext::make` rejects control characters and Unicode line
/// separators for every field (including slug and sources), so this output is
/// always a single physical line and no YAML parser can rewrite the value.
fn yaml_quote(value : String) -> String {
  let mut out = "\""
  for c in value {
    if c == '"' {
      out = out + "\\\""
    } else if c == '\\' {
      out = out + "\\\\"
    } else {
      out = out + c.to_string()
    }
  }
  out + "\""
}

///|
/// Render the project-spec frontmatter (product spec §8.1).
///
/// Field order is fixed:
/// `title, slug, order, generated_at, commit, model, language, confidence,
/// sources`. Sources are emitted as a YAML sequence in canonical order; an
/// empty list renders as `sources: []`. The block always ends with `---\n`.
pub fn RenderContext::render_frontmatter(self : RenderContext) -> String {
  let mut out = "---\n"
  out = out + "title: " + yaml_quote(self.title) + "\n"
  out = out + "slug: " + yaml_quote(self.slug.to_string()) + "\n"
  out = out + "order: " + self.order.to_string() + "\n"
  out = out + "generated_at: " + yaml_quote(self.generated_at) + "\n"
  out = out + "commit: " + yaml_quote(self.commit) + "\n"
  out = out + "model: " + yaml_quote(self.model) + "\n"
  out = out + "language: " + yaml_quote(self.language) + "\n"
  out = out + "confidence: " + yaml_quote(self.confidence.to_string()) + "\n"
  if self.sources.length() == 0 {
    out = out + "sources: []\n"
  } else {
    out = out + "sources:\n"
    for source in self.sources {
      out = out + "  - " + yaml_quote(source.to_string()) + "\n"
    }
  }
  out = out + "---\n"
  out
}

///|
/// Render a complete page: frontmatter, one blank line, then the body.
///
/// The result is deterministic and always ends with a newline (a page with no
/// blocks ends right after the blank line following the frontmatter).
pub fn RenderContext::render_page(
  self : RenderContext,
  page : PageIr,
) -> String {
  self.render_frontmatter() + "\n" + page.render_body()
}

///|
/// Render a complete page with resolver-generated citation links.
///
/// The frontmatter is identical to `render_page`; the body comes from
/// `PageIr::render_body_with_citations`, so every Markdown link in the result
/// was produced by `resolver` from validated evidence and matches the caller's
/// link allowlist exactly.
pub fn RenderContext::render_page_with_citations(
  self : RenderContext,
  page : PageIr,
  resolver : LinkResolver,
  pool : Array[@model.Evidence],
) -> Result[String, DocumentError] {
  match page.render_body_with_citations(resolver, pool) {
    Ok(body) => Ok(self.render_frontmatter() + "\n" + body)
    Err(e) => Err(e)
  }
}
