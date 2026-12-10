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
/// Render one block as a Markdown chunk (no trailing newline).
fn render_block(block : Block) -> String {
  match block {
    Heading(heading) =>
      "#".repeat(heading.level()) + " " + escape_text(heading.text())
    Claim(claim) =>
      match claim.kind() {
        Fact => escape_text(claim.text())
        Inference => "> 推断：" + escape_text(claim.text())
      }
    Paragraph(paragraph) => escape_text(paragraph.text())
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
/// - evidence links are not fabricated here: `M1-core-document-002` resolves
///   evidence ids to links, so this segment only renders readable body text.
pub fn PageIr::render_body(self : PageIr) -> String {
  let chunks : Array[String] = []
  for block in self.blocks {
    chunks.push(render_block(block))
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
