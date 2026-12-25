// Test-only PageJson fixture adapter for legacy Markdown model scripts (ADR-010 §B).
//
// The legacy CLI/API tests scripted plain Markdown responses. Under ADR-010 the
// only publishable page protocol is strict PageIr JSON, so this adapter converts a
// scripted legacy Markdown body into a contract-compliant PageJson page that is
// grounded in the exact fenced evidence headers of the request it answers. It is
// test-only (`_test.mbt`) and never part of the product binary.

///|
/// JSON-escape a string for embedding inside a PageJson literal.
///
/// Quotes, backslashes and C0 controls are escaped; NUL and other control
/// characters stay escaped (`\u0000`) so the strict parser rejects the page
/// instead of silently publishing provider content with control bytes.
fn lj_json_escape(text : String) -> String {
  let mut out = ""
  for c in text {
    let code = c.to_int()
    if c == '"' {
      out = out + "\\\""
    } else if c == '\\' {
      out = out + "\\\\"
    } else if code == 10 {
      out = out + "\\n"
    } else if code == 13 {
      out = out + "\\r"
    } else if code == 9 {
      out = out + "\\t"
    } else if code < 32 || code == 127 {
      out = out + "\\u" + lj_hex4(code)
    } else {
      out = out + c.to_string()
    }
  }
  out
}

///|
/// Lowercase four-hex-digit form of a control code point.
fn lj_hex4(code : Int32) -> String {
  let digits = "0123456789abcdef"
  let d0 = code / 4096 % 16
  let d1 = code / 256 % 16
  let d2 = code / 16 % 16
  let d3 = code % 16
  // Slice the digit string (String::at returns a UTF-16 code unit whose
  // to_string is the decimal code point, not the character).
  digits[d0:d0 + 1].to_owned() +
  digits[d1:d1 + 1].to_owned() +
  digits[d2:d2 + 1].to_owned() +
  digits[d3:d3 + 1].to_owned()
}

///|
/// Distinct `(evidence_id, path)` pairs from the request's fenced evidence
/// headers (first id per path wins).
fn lj_evidence_bindings(user : String) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  for raw in user.split("\n") {
    let line = raw.to_owned()
    if !line.has_prefix("<<<MOONWIKI_UNTRUSTED_EVIDENCE id=") {
      continue
    }
    let mut id = ""
    let mut path = ""
    for part in line.split(" ") {
      let token = part.to_owned()
      if token.has_prefix("id=") {
        id = token[3:token.length()].to_owned()
      } else if token.has_prefix("path=") {
        path = token[5:token.length()].to_owned()
      }
    }
    if id.length() == 0 || path.length() == 0 {
      continue
    }
    let mut seen = false
    for pair in out {
      if pair.1 == path {
        seen = true
        break
      }
    }
    if !seen {
      out.push((id, path))
    }
  }
  out
}

///|
/// Package root named by the request prompt (empty for the repository root).
fn lj_page_root(user : String) -> String {
  let prefix = "Generate the wiki page for package: "
  for raw in user.split("\n") {
    let line = raw.trim().to_owned()
    if line.has_prefix(prefix) {
      return line[prefix.length():line.length()].trim().to_owned()
    }
  }
  ""
}

///|
/// `Page kind:` label carried by the request prompt.
fn lj_page_kind_label(user : String) -> String {
  let prefix = "Page kind: "
  for raw in user.split("\n") {
    let line = raw.trim().to_owned()
    if line.has_prefix(prefix) {
      return line[prefix.length():line.length()].trim().to_owned()
    }
  }
  ""
}

///|
/// Required H2 sections for the page kind: parse the prompt's system-enforced
/// structure contract line (`- Use exactly these H2 sections in this order:
/// A、B、C。`) so every DocKind (Overview/Module/Testing/Config/... signal
/// pages) matches the actual contract; fall back to the historical root /
/// Architecture / Module shapes when the line is absent.
fn lj_required_sections(user : String) -> Array[String] {
  let marker = "- Use exactly these H2 sections in this order: "
  for raw in user.split("\n") {
    let line = raw.trim().to_owned()
    if line.has_prefix(marker) {
      let list = line[marker.length():line.length()].trim().to_owned()
      let stripped = if list.has_suffix("。") {
        list[:list.length() - 1].to_owned()
      } else {
        list
      }
      let out : Array[String] = []
      for part in stripped.split("、") {
        let section = part.trim().to_owned()
        if section.length() > 0 {
          out.push(section)
        }
      }
      if out.length() > 0 {
        return out
      }
    }
  }
  if lj_page_root(user).length() == 0 {
    ["项目概览", "核心组件", "快速开始"]
  } else if lj_page_kind_label(user) == "Architecture" {
    ["架构概览", "组件边界", "依赖方向", "关键流程"]
  } else {
    [
      "定位与职责", "文件与符号", "依赖与被依赖", "关键流程",
      "常见改动点", "排障",
    ]
  }
}

///|
/// Contract body minimum for the page kind, with a conservative margin.
fn lj_padding(user : String) -> String {
  let base = if lj_page_root(user).length() == 0 {
    1500
  } else if lj_page_kind_label(user) == "Architecture" {
    8000
  } else {
    4000
  }
  // Extra margin covers rendered escaping and heading text differences.
  "x".repeat(base + 2500)
}

///|
/// First H1 of the legacy Markdown body (else the page id).
fn lj_legacy_title(body : String, page_id : String) -> String {
  for raw in body.split("\n") {
    let line = raw.trim().to_owned()
    if line.has_prefix("# ") {
      let title = line[2:line.length()].trim().to_owned()
      if title.length() > 0 {
        return title
      }
    }
  }
  if page_id.length() > 0 {
    page_id
  } else {
    "Page"
  }
}

///|
/// Plain prose carried over from the legacy Markdown body (headings and fenced
/// code are dropped; control characters stay so the parser rejects them).
fn lj_legacy_paragraph(body : String) -> String {
  let kept : Array[String] = []
  let mut in_fence = false
  for raw in body.split("\n") {
    let line = raw.trim().to_owned()
    if line.has_prefix("```") || line.has_prefix("~~~") {
      in_fence = !in_fence
      continue
    }
    if in_fence {
      continue
    }
    if line.length() == 0 ||
      line.has_prefix("#") ||
      line.has_prefix("|") ||
      line.has_prefix("---") {
      continue
    }
    kept.push(line)
  }
  let mut text = ""
  for piece in kept {
    if text.length() > 0 {
      text = text + " "
    }
    text = text + piece
  }
  if text.length() == 0 {
    "Legacy page body."
  } else {
    text
  }
}

///|
/// Build a contract-compliant PageJson page for `user` from a legacy Markdown
/// body: H1 + the kind's required H2 sections in order, the legacy prose and
/// fact claims (up to 8 distinct evidence sources) in the first section, short
/// paragraphs elsewhere and enough filler to clear the body minimum.
fn lj_legacy_page_json(user : String, legacy_body : String) -> String {
  let root = lj_page_root(user)
  let page_id = if root.length() == 0 { "overview" } else { root }
  let sections = lj_required_sections(user)
  let title = lj_legacy_title(legacy_body, page_id)
  let paragraph = lj_legacy_paragraph(legacy_body)
  let bindings = lj_evidence_bindings(user)
  let padding = lj_padding(user)
  let per_section_pad = if sections.length() > 0 {
    padding[:padding.length() / sections.length()].to_owned()
  } else {
    ""
  }
  let mut blocks = "{\"type\":\"heading\",\"level\":1,\"text\":\"" +
    lj_json_escape(title) +
    "\"}"
  let mut si = 0
  while si < sections.length() {
    let section = sections[si]
    blocks = blocks +
      ",{\"type\":\"heading\",\"level\":2,\"text\":\"" +
      lj_json_escape(section) +
      "\"}"
    if si == 0 {
      blocks = blocks +
        ",{\"type\":\"paragraph\",\"text\":\"" +
        lj_json_escape(paragraph) +
        "\"}"
      let mut cited = 0
      for pair in bindings {
        if cited >= 8 {
          break
        }
        blocks = blocks +
          ",{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"Cited source " +
          cited.to_string() +
          "\",\"evidence_ids\":[\"" +
          lj_json_escape(pair.0) +
          "\"]}"
        cited = cited + 1
      }
    } else {
      blocks = blocks +
        ",{\"type\":\"paragraph\",\"text\":\"Section " +
        lj_json_escape(section) +
        " notes.\"}"
    }
    // ADR-012 §D: spread the filler across every required section so each one
    // clears the deterministic per-section minimum.
    if per_section_pad.length() > 0 {
      blocks = blocks +
        ",{\"type\":\"paragraph\",\"text\":\"" +
        lj_json_escape(per_section_pad) +
        "\"}"
    }
    si = si + 1
  }
  "{\"schema_version\":1,\"page_id\":\"" +
  lj_json_escape(page_id) +
  "\",\"confidence\":\"high\",\"blocks\":[" +
  blocks +
  "]}"
}

///|
/// Convert one legacy Markdown response for `request`. JSON-shaped bodies are
/// returned unchanged (malformed/forged-JSON tests keep their intent); an empty
/// body also stays empty so the strict parser withholds it.
fn lj_compat_body(request : @spi.ModelRequest, legacy_body : String) -> String {
  let trimmed = legacy_body.trim()
  if trimmed.length() == 0 || trimmed.has_prefix("{") {
    return legacy_body
  }
  let user = if request.messages().length() >= 2 {
    request.messages()[1].content()
  } else {
    ""
  }
  lj_legacy_page_json(user, legacy_body)
}

///|
/// Test-only wrapper around `RecordingModelProvider` that converts legacy
/// Markdown responses into PageJson while preserving the inner provider's
/// recording/script observability.
struct LjCompatModel {
  inner : @spi.RecordingModelProvider
}

///|
fn LjCompatModel::make(inner : @spi.RecordingModelProvider) -> LjCompatModel {
  LjCompatModel::{ inner, }
}

///|
pub fn LjCompatModel::recorded_count(self : LjCompatModel) -> Int32 {
  @spi.RecordingModelProvider::recorded_count(self.inner)
}

///|
pub fn LjCompatModel::recorded_requests(
  self : LjCompatModel,
) -> ArrayView[@spi.ModelRequest] {
  @spi.RecordingModelProvider::recorded_requests(self.inner)
}

///|
pub fn LjCompatModel::scripted_remaining(self : LjCompatModel) -> Int32 {
  @spi.RecordingModelProvider::scripted_remaining(self.inner)
}

///|
pub fn LjCompatModel::capabilities(
  self : LjCompatModel,
) -> @spi.ModelCapabilities {
  @spi.RecordingModelProvider::capabilities(self.inner)
}

///|
impl @spi.ModelProvider for LjCompatModel with fn capabilities(
  self : LjCompatModel,
) -> @spi.ModelCapabilities {
  LjCompatModel::capabilities(self)
}

///|
impl @spi.ModelProvider for LjCompatModel with fn[T : @spi.CancellationToken] complete(
  self : LjCompatModel,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  match @spi.RecordingModelProvider::complete(self.inner, request, cancel) {
    Ok(resp) =>
      Ok(
        @spi.ModelResponse::make(
          lj_compat_body(request, resp.text()),
          resp.finish_reason(),
          resp.usage(),
          resp.usage_estimated(),
        ),
      )
    Err(e) => Err(e)
  }
}
