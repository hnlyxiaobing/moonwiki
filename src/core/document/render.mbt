///|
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
fn push_unique_string(out : Array[String], value : String) -> Unit {
  for existing in out {
    if existing == value {
      return
    }
  }
  out.push(value)
}

///|
fn callout_prefix(kind : CalloutKind) -> String {
  match kind {
    Note => "> 注意："
    Warning => "> 警告："
    Inference => "> 推断："
  }
}

///|
fn render_mermaid_fence(diagram : MermaidDiagram) -> String {
  "```mermaid\n" + diagram.source() + "```"
}

///|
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
pub fn RenderContext::title(self : RenderContext) -> String {
  self.title
}

///|
pub fn RenderContext::slug(self : RenderContext) -> @model.RepoPath {
  self.slug
}

///|
pub fn RenderContext::order(self : RenderContext) -> Int32 {
  self.order
}

///|
pub fn RenderContext::generated_at(self : RenderContext) -> String {
  self.generated_at
}

///|
pub fn RenderContext::commit(self : RenderContext) -> String {
  self.commit
}

///|
pub fn RenderContext::model(self : RenderContext) -> String {
  self.model
}

///|
pub fn RenderContext::language(self : RenderContext) -> String {
  self.language
}

///|
pub fn RenderContext::confidence(self : RenderContext) -> Confidence {
  self.confidence
}

///|
pub fn RenderContext::sources(
  self : RenderContext,
) -> ArrayView[@model.RepoPath] {
  self.sources[:]
}

///|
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
pub fn RenderContext::render_page(
  self : RenderContext,
  page : PageIr,
) -> String {
  self.render_frontmatter() + "\n" + page.render_body()
}

///|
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
