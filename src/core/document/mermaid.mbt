///|
#derive(Eq, Debug)
pub(all) enum MermaidKind {
  Flowchart
  Sequence
  Class
  State
  Er
}

///|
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
#derive(Eq, Debug)
pub struct MermaidDiagram {
  kind : MermaidKind
  lines : Array[String]
}

///|
pub fn MermaidDiagram::kind(self : MermaidDiagram) -> MermaidKind {
  self.kind
}

///|
pub fn MermaidDiagram::lines(self : MermaidDiagram) -> ArrayView[String] {
  self.lines[:]
}

///|
pub fn MermaidDiagram::source(self : MermaidDiagram) -> String {
  let mut out = ""
  for line in self.lines {
    out = out + line + "\n"
  }
  out
}

///|
pub fn MermaidDiagram::render_fenced(self : MermaidDiagram) -> String {
  "```mermaid\n" + self.source() + "```\n"
}

///|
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
