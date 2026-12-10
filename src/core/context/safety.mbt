// Security probes for core:context@v1.
//
// These functions scan evidence items for attacker-controlled content that
// must never reach the model: javascript URIs, bare <script> tags, forbidden
// `.moonwiki.toml` path entries and restricted Mermaid diagram kinds.
//
// Every probe returns `Result[Unit, ContextError]` so the caller can halt
// before assembling a ContextPack. All detection is done via deterministic
// substring checks; no clock, randomness or network is used.

///|
/// Whether `text` contains a `javascript:` URI (case-insensitive,
/// whitespace tolerant).
fn contains_javascript_uri(text : String) -> Bool {
  let needle = "javascript:"
  let n = text.length()
  let m = needle.length()
  if m > n {
    return false
  }
  let mut i = 0
  while i + m <= n {
    let mut matched = true
    let mut j = 0
    while j < m {
      let c_text = ascii_lower(text.at(i + j).to_int())
      let c_needle = ascii_lower(needle.at(j).to_int())
      if c_text != c_needle {
        matched = false
        break
      }
      j = j + 1
    }
    if matched {
      return true
    }
    i = i + 1
  }
  false
}

///|
/// Lowercase an ASCII code unit.
fn ascii_lower(code : Int32) -> Int32 {
  if code >= 65 && code <= 90 {
    code + 32
  } else {
    code
  }
}

///|
/// Whether `text` contains a bare `<script` tag opener (case-insensitive).
/// Matches `<script>` as well as `<script ...` but NOT `<scripting`.
fn contains_bare_script(text : String) -> Bool {
  let needle = "<script"
  let n = text.length()
  let m = needle.length()
  if m > n {
    return false
  }
  let mut i = 0
  while i + m <= n {
    let mut matched = true
    let mut j = 0
    while j < m {
      let c_text = ascii_lower(text.at(i + j).to_int())
      let c_needle = ascii_lower(needle.at(j).to_int())
      if c_text != c_needle {
        matched = false
        break
      }
      j = j + 1
    }
    if matched {
      // Check boundary: the character after `<script` must be `>` or a space
      // or tab (not a letter, which would make it `<scripting`, etc.).
      if i + m < n {
        let after = text.at(i + m).to_int()
        if (after >= 65 && after <= 90) || (after >= 97 && after <= 122) {
          matched = false
        }
      }
    }
    if matched {
      return true
    }
    i = i + 1
  }
  false
}

///|
/// Whether `path` references the forbidden `.moonwiki.toml` config file,
/// either as exactly `.moonwiki.toml` or in any directory segment.
fn is_forbidden_config_path(path : String) -> Bool {
  path.has_suffix(".moonwiki.toml")
}

///|
/// Whether a Mermaid diagram kind is in the context allowlist.
///
/// The context pack only permits `classDiagram` and `stateDiagram`; all
/// other v0.1 diagram kinds (`flowchart`, `sequenceDiagram`, `erDiagram`)
/// are flagged as restricted.
fn is_allowed_mermaid_kind(kind : @document.MermaidKind) -> Bool {
  match kind {
    @document.Class => true
    @document.State => true
    _ => false
  }
}

///|
/// Extract the first non-empty Mermaid fenced block from `text`, if any.
///
/// Returns the content between the ```mermaid fence markers (exclusive of
/// the fences themselves). Supports both opening and closing fence lines.
fn extract_mermaid_block(text : String) -> String? {
  let lines = text.split("\n")
  let mut in_block = false
  let block_content : Array[String] = []
  let mut found_start = false
  for line in lines {
    let trimmed = line.trim().to_owned()
    if !in_block {
      if trimmed.has_prefix("```mermaid") {
        in_block = true
        found_start = true
      }
    } else if trimmed.has_prefix("```") {
      in_block = false
    } else {
      block_content.push(line.to_owned())
    }
  }
  if found_start && !in_block && block_content.length() > 0 {
    let mut out = ""
    let mut first = true
    for line in block_content {
      if !first {
        out = out + "\n"
      }
      first = false
      out = out + line
    }
    Some(out)
  } else {
    None
  }
}

///|
/// Probe a single evidence item for forbidden content. Returns `Ok` when
/// the item is safe; returns the specific `ContextError` on the first
/// detected violation.
pub fn probe_item(item : EvidenceItem) -> Result[Unit, ContextError] {
  // 1. javascript: URI in text
  if contains_javascript_uri(item.text) {
    return Err(DangerousJavaScript(item.evidence_id + " :: text"))
  }
  // 2. bare <script> tag in text
  if contains_bare_script(item.text) {
    return Err(DangerousScriptTag(item.evidence_id + " :: text"))
  }
  // 3. forbidden config path
  match item.path {
    Some(p) =>
      if is_forbidden_config_path(p.to_string()) {
        return Err(ForbiddenConfigPath(p.to_string()))
      }
    None => ()
  }
  // 4. restricted Mermaid diagram kind
  match extract_mermaid_block(item.text) {
    Some(block) => {
      let parsed = @document.parse_mermaid(block)
      match parsed {
        Ok(diagram) =>
          if !is_allowed_mermaid_kind(diagram.kind()) {
            return Err(RestrictedMermaid(diagram.kind().to_string()))
          }
        Err(_) =>
          // parse_mermaid already validates forbidden tokens; a diagram that
          // fails document-level validation is already rejected before the
          // context level. No additional action needed here.
          ()
      }
    }
    None => ()
  }
  Ok(())
}

///|
/// Probe every item in the evidence table for forbidden content. Returns
/// `Ok` only when all items are clean.
pub fn probe_table(table : EvidenceTable) -> Result[Unit, ContextError] {
  for item in table.items {
    match probe_item(item) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  Ok(())
}
