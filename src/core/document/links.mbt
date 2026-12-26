///|
#derive(Eq, Debug)
pub(all) enum SourceLinkMode {
  Relative
  Remote
  NoLinks
}

///|
pub fn SourceLinkMode::parse(
  input : String,
) -> Result[SourceLinkMode, DocumentError] {
  if input == "relative" {
    Ok(Relative)
  } else if input == "remote" {
    Ok(Remote)
  } else if input == "none" {
    Ok(NoLinks)
  } else {
    Err(InvalidLinkMode(input))
  }
}

///|
pub fn SourceLinkMode::to_string(self : SourceLinkMode) -> String {
  match self {
    Relative => "relative"
    Remote => "remote"
    NoLinks => "none"
  }
}

///|
fn ascii_lower_code(code : Int32) -> Int32 {
  if code >= 65 && code <= 90 {
    code + 32
  } else {
    code
  }
}

///|
fn equals_ascii_ci(a : String, b : String) -> Bool {
  if a.length() != b.length() {
    return false
  }
  let mut i = 0
  while i < a.length() {
    if ascii_lower_code(a.at(i).to_int()) != ascii_lower_code(b.at(i).to_int()) {
      return false
    }
    i = i + 1
  }
  true
}

///|
fn scheme_of(target : String) -> String? {
  let mut i = 0
  while i < target.length() {
    let code = target.at(i).to_int()
    if code == 58 {
      return Some(target[:i].to_owned())
    }
    if code == 47 || code == 63 || code == 35 {
      return None
    }
    i = i + 1
  }
  None
}

///|
fn authority_start(url : String) -> Int32? {
  let mut i = 0
  while i + 2 < url.length() {
    if url.at(i).to_int() == 58 &&
      url.at(i + 1).to_int() == 47 &&
      url.at(i + 2).to_int() == 47 {
      return Some(i + 3)
    }
    i = i + 1
  }
  None
}

///|
fn authority_has_userinfo(url : String) -> Bool {
  let start = match authority_start(url) {
    Some(s) => s
    None => return false
  }
  let mut i = start
  while i < url.length() {
    let code = url.at(i).to_int()
    if code == 47 || code == 63 || code == 35 {
      return false
    }
    if code == 64 {
      return true
    }
    i = i + 1
  }
  false
}

///|
fn check_link_target(target : String) -> Result[Unit, DocumentError] {
  if target.length() == 0 {
    return Err(UnsafeLink("link target must not be empty"))
  }
  if has_control_char(target) {
    return Err(UnsafeLink("link target must be a single printable line"))
  }
  for c in target {
    if c == ' ' {
      return Err(UnsafeLink("link target must not contain whitespace"))
    }
    if c == '<' || c == '>' || c == '"' || c == '\'' || c == '`' || c == '\\' {
      return Err(
        UnsafeLink(
          "link target must not contain raw HTML, quoting or backslash characters",
        ),
      )
    }
  }
  if target.length() >= 2 &&
    target.at(0).to_int() == 47 &&
    target.at(1).to_int() == 47 {
    return Err(UnsafeLink("protocol-relative links are not allowed"))
  }
  match scheme_of(target) {
    Some(scheme) =>
      if !equals_ascii_ci(scheme, "http") && !equals_ascii_ci(scheme, "https") {
        return Err(UnsafeLink("link scheme is not allowed: " + scheme))
      } else if authority_has_userinfo(target) {
        return Err(
          UnsafeLink("link target must not carry userinfo credentials"),
        )
      }
    None => ()
  }
  Ok(())
}

///|
fn in_allowlist(target : String, allowed_hrefs : Array[String]) -> Bool {
  for allowed in allowed_hrefs {
    if allowed == target {
      return true
    }
  }
  false
}

///|
#derive(Eq, Debug)
pub struct Citation {
  label : String
  href : String?
}

///|
pub fn Citation::label(self : Citation) -> String {
  self.label
}

///|
pub fn Citation::href(self : Citation) -> String? {
  self.href
}

///|
pub fn Citation::render(self : Citation) -> String {
  match self.href {
    Some(href) => "[" + self.label + "](" + href + ")"
    None => self.label
  }
}

///|
pub fn relative_source_prefix(
  out_dir_depth : Int32,
  page_dir_depth : Int32,
) -> String {
  let out_depth = if out_dir_depth < 0 { 0 } else { out_dir_depth }
  let page_depth = if page_dir_depth < 0 { 0 } else { page_dir_depth }
  let mut levels = out_depth + page_depth
  if levels < 1 {
    levels = 1
  }
  let mut prefix = ""
  let mut i = 0
  while i < levels {
    prefix = prefix + "../"
    i = i + 1
  }
  prefix
}

///|
#derive(Eq, Debug)
pub struct LinkResolver {
  mode : SourceLinkMode
  commit : String?
  remote_base : String?
  relative_prefix : String
}

///|
pub fn LinkResolver::make(
  mode : SourceLinkMode,
  commit? : String,
  remote_base? : String,
  relative_prefix~ : String = "../",
) -> Result[LinkResolver, DocumentError] {
  match commit {
    Some(value) =>
      if has_control_char(value) || value.contains_char(' ') {
        return Err(UnsafeLink("commit must be a single printable token"))
      }
    None => ()
  }
  let mut normalized_base : String? = None
  match remote_base {
    Some(base) => {
      match check_link_target(base) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      if base.contains_char('#') || base.contains_char('?') {
        return Err(UnsafeLink("remote base must not carry a query or fragment"))
      }
      match scheme_of(base) {
        Some(_) => ()
        None => return Err(UnsafeLink("remote base must be an absolute URL"))
      }
      let mut trimmed = base
      while trimmed.length() > 0 &&
            trimmed.at(trimmed.length() - 1).to_int() == 47 {
        trimmed = trimmed[:trimmed.length() - 1].to_owned()
      }
      normalized_base = Some(trimmed)
    }
    None => ()
  }
  let mut prefix = relative_prefix
  if has_control_char(prefix) || prefix.contains_char(' ') {
    return Err(UnsafeLink("relative prefix must be a single printable token"))
  }
  if prefix.length() > 0 {
    match check_link_target(prefix) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  match scheme_of(prefix) {
    Some(_) => return Err(UnsafeLink("relative prefix must not carry a scheme"))
    None => ()
  }
  if prefix.length() > 0 && prefix.at(prefix.length() - 1).to_int() != 47 {
    prefix = prefix + "/"
  }
  match mode {
    Remote => {
      match commit {
        Some(value) =>
          if value.length() == 0 {
            return Err(RemoteLinkRequiresCommit)
          }
        None => return Err(RemoteLinkRequiresCommit)
      }
      match normalized_base {
        Some(_) => ()
        None => return Err(UnsafeLink("remote mode requires a remote base"))
      }
    }
    _ => ()
  }
  Ok(LinkResolver::{
    mode,
    commit,
    remote_base: normalized_base,
    relative_prefix: prefix,
  })
}

///|
pub fn LinkResolver::mode(self : LinkResolver) -> SourceLinkMode {
  self.mode
}

///|
fn citation_label(evidence : @model.Evidence) -> String {
  evidence.path().to_string() +
  ":L" +
  evidence.start_line().to_string() +
  "-L" +
  evidence.end_line().to_string()
}

///|
pub fn LinkResolver::resolve(
  self : LinkResolver,
  evidence : @model.Evidence,
) -> Result[Citation, DocumentError] {
  let label = citation_label(evidence)
  let anchor = "#L" +
    evidence.start_line().to_string() +
    "-L" +
    evidence.end_line().to_string()
  match self.mode {
    NoLinks => Ok(Citation::{ label, href: None, })
    Relative => {
      let href = self.relative_prefix + evidence.path().to_string() + anchor
      match check_link_target(href) {
        Ok(_) => Ok(Citation::{ label, href: Some(href), })
        Err(e) => Err(e)
      }
    }
    Remote => {
      let base = match self.remote_base {
        Some(b) => b
        None => return Err(UnsafeLink("remote mode requires a remote base"))
      }
      let commit = match self.commit {
        Some(c) => c
        None => return Err(RemoteLinkRequiresCommit)
      }
      let href = base +
        "/" +
        commit +
        "/" +
        evidence.path().to_string() +
        anchor
      match check_link_target(href) {
        Ok(_) => Ok(Citation::{ label, href: Some(href), })
        Err(e) => Err(e)
      }
    }
  }
}

///|
fn blank_fenced_code(markdown : String) -> String {
  let mut out = ""
  let mut in_fence = false
  let mut fence_char : Int32 = 0
  let mut fence_len : Int32 = 0
  for line in markdown.split("\n") {
    let trimmed = line.trim()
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
        out = out + "\n"
      } else {
        out = out + line.to_owned() + "\n"
      }
    } else {
      let mut run = 0
      while run < trimmed.length() && trimmed.at(run).to_int() == fence_char {
        run = run + 1
      }
      let mut closes = run >= fence_len
      if closes {
        let mut rest = run
        while rest < trimmed.length() {
          let code = trimmed.at(rest).to_int()
          if code != 32 && code != 9 {
            closes = false
            break
          }
          rest = rest + 1
        }
      }
      if closes {
        in_fence = false
      }
      out = out + "\n"
    }
  }
  out
}

///|
pub fn validate_markdown_links(
  markdown : String,
  allowed_hrefs : Array[String],
) -> ValidationReport {
  let errors : Array[ValidationIssue] = []
  let renderable = blank_fenced_code(markdown)
  let has_html_tag = has_raw_html(renderable)
  let has_image = renderable.contains("![")
  if has_html_tag {
    errors.push(
      ValidationIssue::make(
        UnsafeLink,
        "markdown",
        "raw HTML is not allowed in rendered output",
      ),
    )
  }
  if has_image {
    errors.push(
      ValidationIssue::make(
        UnsafeLink,
        "markdown",
        "image syntax is not allowed in rendered output",
      ),
    )
  }
  let n = renderable.length()
  let mut cursor = 0
  let mut link_index = 0
  while cursor < n {
    let code = renderable.at(cursor).to_int()
    if code == 93 && cursor + 1 < n && renderable.at(cursor + 1).to_int() == 40 {
      let target_start = cursor + 2
      let mut close = -1
      let mut j = target_start
      while j < n {
        let cj = renderable.at(j).to_int()
        if cj == 41 {
          close = j
          break
        }
        if cj == 10 || cj == 13 {
          break
        }
        j = j + 1
      }
      let location = "links[" + link_index.to_string() + "]"
      link_index = link_index + 1
      if close < 0 {
        errors.push(
          ValidationIssue::make(
            UnsafeLink,
            location,
            "unterminated link target",
          ),
        )
        cursor = j + 1
      } else {
        let target = renderable[target_start:close].to_owned()
        match check_link_target(target) {
          Err(e) =>
            errors.push(
              ValidationIssue::make(UnsafeLink, location, e.message()),
            )
          Ok(_) =>
            if !in_allowlist(target, allowed_hrefs) {
              errors.push(
                ValidationIssue::make(
                  UnsafeLink,
                  location,
                  "link target is not in the resolver allowlist: " + target,
                ),
              )
            }
        }
        cursor = close + 1
      }
    } else {
      cursor = cursor + 1
    }
  }
  ValidationReport::{ errors, warnings: [], source_exemption: None, }
}
