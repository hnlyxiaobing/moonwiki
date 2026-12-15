// Mermaid subset validation and deterministic serialization (product spec
// §8.3, architecture §5.3).
//
// Only the five v0.1 diagram kinds are accepted. The source is treated as
// untrusted model output: `click`, directive blocks, callback/href tokens,
// `javascript:`/`data:` URIs and raw HTML are rejected. A rejected source
// yields no diagram, so a bad chart can never be published.

///|
/// The five Mermaid diagram kinds supported by v0.1.
#derive(Eq, Debug)
pub(all) enum MermaidKind {
  /// `flowchart` (including a direction such as `TD` or `LR`).
  Flowchart
  /// `sequenceDiagram`.
  Sequence
  /// `classDiagram`.
  Class
  /// `stateDiagram`.
  State
  /// `erDiagram`.
  Er
}

///|
/// The canonical header keyword of the kind.
pub fn MermaidKind::to_string(self : MermaidKind) -> String {
  match self {
    Flowchart => "flowchart"
    Sequence => "sequenceDiagram"
    Class => "classDiagram"
    State => "stateDiagram"
    Er => "erDiagram"
  }
}

///|
/// A validated, canonically serialized Mermaid diagram.
///
/// Lines are stored trimmed and non-blank, in source order, so the serialized
/// form is a deterministic function of the accepted source (CRLF, trailing
/// whitespace and blank lines are normalized away).
#derive(Eq, Debug)
pub struct MermaidDiagram {
  kind : MermaidKind
  lines : Array[String]
}

///|
/// The validated diagram kind.
pub fn MermaidDiagram::kind(self : MermaidDiagram) -> MermaidKind {
  self.kind
}

///|
/// The canonical non-blank lines in order (a view, not a copy).
pub fn MermaidDiagram::lines(self : MermaidDiagram) -> ArrayView[String] {
  self.lines[:]
}

///|
/// Serialize the diagram deterministically: each line followed by `\n`.
pub fn MermaidDiagram::source(self : MermaidDiagram) -> String {
  let mut out = ""
  for line in self.lines {
    out = out + line + "\n"
  }
  out
}

///|
/// Wrap the diagram in a ```mermaid fenced block, ending with a newline.
///
/// The fence uses the fixed `` ```mermaid `` info string required by product
/// spec §8.3.
pub fn MermaidDiagram::render_fenced(self : MermaidDiagram) -> String {
  "```mermaid\n" + self.source() + "```\n"
}

///|
/// Return the first whitespace-delimited token of `line`, or the whole line.
fn first_token(line : String) -> String {
  let mut i = 0
  while i < line.length() {
    let code = line.at(i).to_int()
    if code == 32 || code == 9 {
      return line[:i].to_owned()
    }
    i = i + 1
  }
  line
}

///|
/// Map the header token to a supported kind, or `None`.
fn kind_of_header(token : String) -> MermaidKind? {
  if token == "flowchart" {
    Some(Flowchart)
  } else if token == "sequenceDiagram" {
    Some(Sequence)
  } else if token == "classDiagram" {
    Some(Class)
  } else if token == "stateDiagram" {
    Some(State)
  } else if token == "erDiagram" {
    Some(Er)
  } else {
    None
  }
}

///|
/// Case-insensitive ASCII substring search.
fn contains_ascii_ci(text : String, needle : String) -> Bool {
  let n = text.length()
  let m = needle.length()
  if m == 0 {
    return true
  }
  if m > n {
    return false
  }
  let mut start = 0
  while start + m <= n {
    let mut matched = true
    let mut j = 0
    while j < m {
      if ascii_lower_code(text.at(start + j).to_int()) !=
        ascii_lower_code(needle.at(j).to_int()) {
        matched = false
        break
      }
      j = j + 1
    }
    if matched {
      return true
    }
    start = start + 1
  }
  false
}

///|
/// True when `line` contains an HTML tag opener (`<` followed by a letter,
/// `/` or `!`), as opposed to a Mermaid inheritance arrow such as `<|--`.
fn has_raw_html(line : String) -> Bool {
  let mut i = 0
  while i + 1 < line.length() {
    if line.at(i).to_int() == 60 {
      let next = line.at(i + 1).to_int()
      let is_letter = (next >= 65 && next <= 90) || (next >= 97 && next <= 122)
      if is_letter || next == 47 || next == 33 {
        return true
      }
    }
    i = i + 1
  }
  false
}

///|
/// Reject forbidden constructs in one canonical line.
fn check_mermaid_line(line : String) -> Result[Unit, DocumentError] {
  let forbidden : Array[String] = [
    "click", "callback", "onclick", "href", "javascript:", "data:",
  ]
  for token in forbidden {
    if contains_ascii_ci(line, token) {
      return Err(
        MermaidForbidden("forbidden token `" + token + "` in: " + line),
      )
    }
  }
  if line.contains("%%{") {
    return Err(MermaidForbidden("directive blocks are not allowed: " + line))
  }
  if has_raw_html(line) {
    return Err(MermaidForbidden("raw HTML is not allowed: " + line))
  }
  Ok(())
}

///|
/// Parse and validate a Mermaid source block.
///
/// Accepted kinds: `flowchart`, `sequenceDiagram`, `classDiagram`,
/// `stateDiagram`, `erDiagram` (product spec §8.3). The header is the first
/// non-blank line's first token; any other kind yields
/// `MermaidUnsupportedKind`.
///
/// Every canonical line is rejected when it contains `click`, a `%%{`
/// directive (including `%%{init ...}%%`), `callback`/`onclick`/`href`,
/// `javascript:`/`data:` or raw HTML. Lines are trimmed, blank lines dropped
/// and CRLF normalized, so serialization is deterministic.
///
/// Failure returns `Err` and no diagram: the caller must never emit a chart
/// that failed validation.
pub fn parse_mermaid(source : String) -> Result[MermaidDiagram, DocumentError] {
  let lines : Array[String] = []
  for raw_line in source.split("\n") {
    let line = raw_line.trim().to_owned()
    if line.length() > 0 {
      lines.push(line)
    }
  }
  if lines.length() == 0 {
    return Err(MermaidEmpty)
  }
  let header = first_token(lines[0])
  let kind = match kind_of_header(header) {
    Some(k) => k
    None => return Err(MermaidUnsupportedKind(header))
  }
  for line in lines {
    match check_mermaid_line(line) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  Ok(MermaidDiagram::{ kind, lines, })
}

///|
/// Validate every Mermaid fenced block in a rendered Markdown fragment.
///
/// The scanner is fence-aware in the CommonMark sense: ordinary code fences
/// (`bash`, `moonbit`, ...) are skipped, and a longer fence (for example four
/// backticks) protects a literal ```` ```mermaid ```` example inside it from
/// being validated as a diagram. A closed block whose info string is exactly
/// `mermaid` is parsed with `parse_mermaid`; an unsupported kind, forbidden
/// construct or raw HTML yields `MermaidInvalid`, and an unclosed Mermaid
/// fence yields `MermaidUnterminated`. Both carry the offending 1-based start
/// line in `detail` and `mermaid[i]` as the stable location.
///
/// Issues are appended in source order, so the report is deterministic.
pub fn validate_markdown_mermaid(markdown : String) -> ValidationReport {
  let errors : Array[ValidationIssue] = []
  let mut in_fence = false
  let mut fence_char : Int32 = 0
  let mut fence_len = 0
  let mut fence_is_mermaid = false
  let mut start_line = 0
  let mut block_index = 0
  let mut buf = ""
  let mut line_no = 0
  for raw in markdown.split("\n") {
    line_no = line_no + 1
    let trimmed = raw.trim()
    if !in_fence {
      let mut run = 0
      let mut ch : Int32 = 0
      if trimmed.length() > 0 {
        let first = trimmed.at(0).to_int()
        if first == 96 || first == 126 {
          ch = first
          while run < trimmed.length() && trimmed.at(run).to_int() == ch {
            run = run + 1
          }
        }
      }
      if run >= 3 {
        in_fence = true
        fence_char = ch
        fence_len = run
        let info = trimmed[run:trimmed.length()].trim()
        fence_is_mermaid = ch == 96 && info == "mermaid"
        if fence_is_mermaid {
          start_line = line_no
          buf = ""
        }
      }
    } else {
      let mut run = 0
      while run < trimmed.length() && trimmed.at(run).to_int() == fence_char {
        run = run + 1
      }
      let mut closes = run >= fence_len
      if closes {
        let mut k = run
        while k < trimmed.length() {
          let code = trimmed.at(k).to_int()
          if code != 32 && code != 9 {
            closes = false
            break
          }
          k = k + 1
        }
      }
      if closes {
        if fence_is_mermaid {
          match parse_mermaid(buf) {
            Ok(_) => ()
            Err(e) =>
              errors.push(
                ValidationIssue::make(
                  MermaidInvalid,
                  "mermaid[" + block_index.to_string() + "]",
                  "mermaid block at line " +
                  start_line.to_string() +
                  ": " +
                  e.message(),
                ),
              )
          }
          block_index = block_index + 1
        }
        in_fence = false
        fence_is_mermaid = false
        buf = ""
      } else if fence_is_mermaid {
        buf = buf + raw.to_owned() + "\n"
      }
    }
  }
  if in_fence && fence_is_mermaid {
    errors.push(
      ValidationIssue::make(
        MermaidUnterminated,
        "mermaid[" + block_index.to_string() + "]",
        "unterminated mermaid block at line " + start_line.to_string(),
      ),
    )
  }
  ValidationReport::{ errors, warnings: [], source_exemption: None, }
}
