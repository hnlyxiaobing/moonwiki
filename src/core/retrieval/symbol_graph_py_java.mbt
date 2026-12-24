// Pure MoonBit Python and Java symbol/import subset extractors (ADR-051).
//
// Line-oriented heuristics over masked source: Python tracks indentation width
// and masks comments/quoted strings/triple-quoted strings; Java masks comments,
// string/char literals and text blocks and uses brace/paren matching for exact
// closing lines. Imports resolve only to an exact or unique repository path;
// ambiguous or wildcard imports never fabricate a target file.

// ---------------------------------------------------------------------------
// Shared small helpers
// ---------------------------------------------------------------------------

///|
fn sg_chars_range_to_string(
  chars : Array[Char],
  start : Int32,
  end : Int32,
) -> String {
  let buf = StringBuilder()
  let mut i = start
  while i < end && i < chars.length() {
    if i >= 0 {
      buf.write_char(chars[i])
    }
    i = i + 1
  }
  buf.to_string()
}

///|
fn sg_split_char(text : String, sep : Char) -> Array[String] {
  let chars = text.to_array()
  let out : Array[String] = []
  let mut start : Int32 = 0
  let mut i : Int32 = 0
  while i < chars.length() {
    if chars[i] == sep {
      out.push(sg_chars_range_to_string(chars, start, i))
      start = i + 1
    }
    i = i + 1
  }
  out.push(sg_chars_range_to_string(chars, start, chars.length()))
  out
}

///|
fn sg_split_ws(text : String) -> Array[String] {
  let chars = text.to_array()
  let out : Array[String] = []
  let mut i : Int32 = 0
  while i < chars.length() {
    while i < chars.length() && chars[i].is_whitespace() {
      i = i + 1
    }
    if i >= chars.length() {
      break
    }
    let start = i
    while i < chars.length() && !chars[i].is_whitespace() {
      i = i + 1
    }
    out.push(sg_chars_range_to_string(chars, start, i))
  }
  out
}

///|
fn sg_join_strings(parts : Array[String], sep : String) -> String {
  let buf = StringBuilder()
  let mut i = 0
  while i < parts.length() {
    if i > 0 {
      buf.write_string(sep)
    }
    buf.write_string(parts[i])
    i = i + 1
  }
  buf.to_string()
}

///|
fn sg_py_is_ident_start(c : Char) -> Bool {
  let code = c.to_int()
  (code >= 65 && code <= 90) || (code >= 97 && code <= 122) || c == '_'
}

///|
fn sg_py_is_ident_char(c : Char) -> Bool {
  sg_py_is_ident_start(c) || (c.to_int() >= 48 && c.to_int() <= 57)
}

///|
fn sg_py_ident(chars : Array[Char], start : Int32) -> String {
  if start < 0 || start >= chars.length() || !sg_py_is_ident_start(chars[start]) {
    return ""
  }
  let mut end = start + 1
  while end < chars.length() && sg_py_is_ident_char(chars[end]) {
    end = end + 1
  }
  sg_chars_range_to_string(chars, start, end)
}

///|
fn sg_unique_suffix_match(
  candidates : Array[String],
  path_index : SgPathIndex,
) -> String? {
  for cand in candidates {
    if path_index.file_set.contains(cand) {
      return Some(cand)
    }
    let suffix = "/" + cand
    let matches : Array[String] = []
    for p in path_index.files {
      if p == cand || p.has_suffix(suffix) {
        matches.push(p)
      }
    }
    if matches.length() == 1 {
      return Some(matches[0])
    }
    if matches.length() > 1 {
      return None
    }
  }
  None
}

// ---------------------------------------------------------------------------
// Python subset
// ---------------------------------------------------------------------------

///|
/// Mask Python `#` comments and `'`, `"`, `'''`, `"""` strings to spaces while
/// keeping leading indentation and line numbers. Unterminated single-quote
/// strings reset at end of line so one stray quote cannot poison later lines.
fn sg_python_mask_lines(lines : Array[String]) -> Array[String] {
  let out : Array[String] = []
  // state: 0 code, 1 ''' triple, 2 """ triple, 3 ' single, 4 " double
  let mut state = 0
  for raw in lines {
    let chars = raw.to_array()
    let buf = StringBuilder()
    let mut i = 0
    while i < chars.length() {
      if state == 1 || state == 2 {
        let delim = if state == 1 { '\'' } else { '"' }
        if chars[i] == delim &&
          i + 2 < chars.length() &&
          chars[i + 1] == delim &&
          chars[i + 2] == delim {
          buf.write_string("   ")
          state = 0
          i = i + 3
        } else {
          buf.write_char(' ')
          i = i + 1
        }
      } else if state == 3 || state == 4 {
        let delim = if state == 3 { '\'' } else { '"' }
        if chars[i] == '\\' && i + 1 < chars.length() {
          buf.write_string("  ")
          i = i + 2
        } else if chars[i] == delim {
          buf.write_char(' ')
          state = 0
          i = i + 1
        } else {
          buf.write_char(' ')
          i = i + 1
        }
      } else {
        let c = chars[i]
        if c == '#' {
          break
        } else if c == '\\' && i + 1 < chars.length() {
          buf.write_string("  ")
          i = i + 2
        } else if c == '\'' || c == '"' {
          if i + 2 < chars.length() && chars[i + 1] == c && chars[i + 2] == c {
            state = if c == '\'' { 1 } else { 2 }
            buf.write_string("   ")
            i = i + 3
          } else {
            state = if c == '\'' { 3 } else { 4 }
            buf.write_char(' ')
            i = i + 1
          }
        } else {
          buf.write_char(c)
          i = i + 1
        }
      }
    }
    if state == 3 || state == 4 {
      state = 0
    }
    out.push(buf.to_string())
  }
  out
}

///|
fn sg_py_indent_width(line : String) -> Int32 {
  let mut width : Int32 = 0
  for c in line {
    if c == ' ' {
      width = width + 1
    } else if c == '\t' {
      width = width + 4
    } else {
      break
    }
  }
  width
}

///|
fn sg_py_is_keyword(word : String) -> Bool {
  for
    kw in [
      "and", "as", "assert", "async", "await", "break", "case", "class", "continue",
      "def", "del", "elif", "else", "except", "finally", "for", "from", "global",
      "if", "import", "in", "is", "lambda", "match", "nonlocal", "not", "or", "pass",
      "raise", "return", "try", "while", "with", "yield", "True", "False", "None",
    ] {
    if word == kw {
      return true
    }
  }
  false
}

///|
fn sg_bracket_balance(line : String) -> Int32 {
  let mut bal : Int32 = 0
  for c in line {
    if c == '(' || c == '[' || c == '{' {
      bal = bal + 1
    } else if c == ')' || c == ']' || c == '}' {
      bal = bal - 1
    }
  }
  bal
}

///|
/// Join a bracket-continued statement starting at `start_idx` (masked lines).
fn sg_python_logical_line(
  code_lines : Array[String],
  start_idx : Int32,
) -> (String, Int32) {
  let parts : Array[String] = []
  let mut end_idx = start_idx
  let mut bal : Int32 = 0
  let limit = code_lines.length() - 1
  let mut running = true
  while running {
    let line = code_lines[end_idx]
    bal = bal + sg_bracket_balance(line)
    parts.push(line.trim().to_owned())
    if bal <= 0 || end_idx >= limit || end_idx - start_idx >= 19 {
      running = false
    } else {
      end_idx = end_idx + 1
    }
  }
  (sg_join_strings(parts, " "), end_idx)
}

///|
fn sg_is_all_dots(text : String) -> Bool {
  if text.length() == 0 {
    return false
  }
  for c in text {
    if c != '.' {
      return false
    }
  }
  true
}

///|
fn sg_py_valid_module_name(text : String) -> Bool {
  if text.length() == 0 {
    return false
  }
  let segs = sg_split_char(text, '.')
  for seg in segs {
    if seg.length() == 0 {
      return false
    }
    let chars = seg.to_array()
    if sg_py_ident(chars, 0) != seg {
      return false
    }
  }
  true
}

///|
fn sg_py_first_ws_token(text : String) -> String {
  let toks = sg_split_ws(text)
  if toks.length() > 0 {
    toks[0]
  } else {
    ""
  }
}

///|
fn sg_py_imported_names(after_import : String) -> Array[String] {
  let cleaned_buf = StringBuilder()
  for c in after_import {
    if c == '(' || c == ')' {
      cleaned_buf.write_char(' ')
    } else {
      cleaned_buf.write_char(c)
    }
  }
  let out : Array[String] = []
  for part in sg_split_char(cleaned_buf.to_string(), ',') {
    let token = sg_py_first_ws_token(part.trim().to_owned())
    if token.length() > 0 && token != "*" && token != "as" {
      let tchars = token.to_array()
      if sg_py_ident(tchars, 0) == token {
        out.push(token)
      }
    }
  }
  out
}

///|
fn sg_py_push_import_refs(
  refs : Array[SgRawRef],
  trimmed : String,
  line_no : Int32,
) -> Bool {
  match sg_prefix_rest(trimmed, "import") {
    Some(rest) => {
      for part in sg_split_char(rest, ',') {
        let token = sg_py_first_ws_token(part.trim().to_owned())
        if token.length() > 0 &&
          !token.has_prefix(".") &&
          sg_py_valid_module_name(token) {
          refs.push(SgRawRef::{ specifier: token, kind: Import, line: line_no, })
        }
      }
      return true
    }
    None => ()
  }
  match sg_prefix_rest(trimmed, "from") {
    Some(rest) => {
      let tokens = sg_split_ws(rest)
      if tokens.length() >= 2 && tokens[1] == "import" {
        let mod_name = tokens[0]
        if sg_is_all_dots(mod_name) {
          let after_parts : Array[String] = []
          let mut k = 2
          while k < tokens.length() {
            after_parts.push(tokens[k])
            k = k + 1
          }
          let names = sg_py_imported_names(sg_join_strings(after_parts, " "))
          let mut pushed = false
          for name in names {
            refs.push(SgRawRef::{
              specifier: mod_name + name,
              kind: Import,
              line: line_no,
            })
            pushed = true
          }
          if !pushed {
            refs.push(SgRawRef::{
              specifier: mod_name,
              kind: Import,
              line: line_no,
            })
          }
        } else {
          let mchars = mod_name.to_array()
          let mut d : Int32 = 0
          while d < mchars.length() && mchars[d] == '.' {
            d = d + 1
          }
          let tail = sg_chars_range_to_string(mchars, d, mchars.length())
          if tail.length() > 0 && sg_py_valid_module_name(tail) {
            refs.push(SgRawRef::{
              specifier: mod_name,
              kind: Import,
              line: line_no,
            })
          }
        }
      }
      return true
    }
    None => false
  }
}

///|
fn sg_extract_python(
  path : String,
  lines : Array[String],
) -> (Array[SymbolEntry], Array[SgRawRef]) {
  let code_lines = sg_python_mask_lines(lines)
  let raw_symbols : Array[SgRawSymbol] = []
  let refs : Array[SgRawRef] = []
  let class_stack : Array[(String, Int32)] = []
  let def_indents : Array[Int32] = []
  let mut i : Int32 = 0
  while i < code_lines.length() {
    let line_no = i + 1
    let raw_line = code_lines[i]
    let trimmed = raw_line.trim().to_owned()
    if trimmed.length() == 0 {
      i = i + 1
      continue
    }
    let indent = sg_py_indent_width(raw_line)
    while class_stack.length() > 0 {
      let top = class_stack[class_stack.length() - 1]
      if indent <= top.1 {
        let _ = class_stack.pop()
      } else {
        break
      }
    }
    while def_indents.length() > 0 {
      let dtop = def_indents[def_indents.length() - 1]
      if indent <= dtop {
        let _ = def_indents.pop()
      } else {
        break
      }
    }
    let is_import = sg_prefix_rest(trimmed, "import") is Some(_) ||
      sg_prefix_rest(trimmed, "from") is Some(_)
    if is_import {
      let (joined, end_idx) = sg_python_logical_line(code_lines, i)
      let _ = sg_py_push_import_refs(refs, joined.trim().to_owned(), line_no)
      i = end_idx + 1
      continue
    }
    let direct_class = if class_stack.length() > 0 {
      let cls_indent = class_stack[class_stack.length() - 1].1
      if def_indents.length() > 0 {
        cls_indent > def_indents[def_indents.length() - 1]
      } else {
        true
      }
    } else {
      false
    }
    let container : String? = if direct_class && class_stack.length() > 0 {
      Some(class_stack[class_stack.length() - 1].0)
    } else {
      None
    }
    let chars = raw_line.to_array()
    let def_rest = match sg_prefix_rest(trimmed, "def") {
      Some(rest) => Some(rest)
      None =>
        match sg_prefix_rest(trimmed, "async") {
          Some(arest) => sg_prefix_rest(arest, "def")
          None => None
        }
    }
    match def_rest {
      Some(rest) => {
        let rchars = rest.to_array()
        let name = sg_py_ident(rchars, 0)
        if name.length() > 0 {
          raw_symbols.push(SgRawSymbol::{
            name,
            kind: Function,
            start_line: line_no,
            scope_depth: indent,
            container,
          })
          def_indents.push(indent)
        }
      }
      None => {
        let is_class = match sg_prefix_rest(trimmed, "class") {
          Some(rest) => {
            let rchars = rest.to_array()
            let name = sg_py_ident(rchars, 0)
            if name.length() > 0 {
              raw_symbols.push(SgRawSymbol::{
                name,
                kind: Type,
                start_line: line_no,
                scope_depth: indent,
                container,
              })
              class_stack.push((name, indent))
              true
            } else {
              false
            }
          }
          None => false
        }
        if !is_class && indent == 0 {
          let name = sg_py_ident(chars, 0)
          if name.length() > 0 && !sg_py_is_keyword(name) {
            let mut after_idx : Int32 = name.to_array().length()
            while after_idx < chars.length() && chars[after_idx].is_whitespace() {
              after_idx = after_idx + 1
            }
            let is_assign = after_idx < chars.length() &&
              chars[after_idx] == '=' &&
              (after_idx + 1 >= chars.length() || chars[after_idx + 1] != '=')
            let is_annot_assign = after_idx < chars.length() &&
              chars[after_idx] == ':' &&
              trimmed.contains("=")
            if is_assign || is_annot_assign {
              raw_symbols.push(SgRawSymbol::{
                name,
                kind: Value,
                start_line: line_no,
                scope_depth: 0,
                container: None,
              })
            }
          }
        }
      }
    }
    i = i + 1
  }
  (sg_finalize_symbols(path, raw_symbols, lines.length()), refs)
}

///|
fn sg_resolve_python_specifier(
  from_path : String,
  spec : String,
  path_index : SgPathIndex,
) -> String? {
  if spec.length() == 0 {
    return None
  }
  for c in spec {
    if c.is_whitespace() {
      return None
    }
  }
  let schars = spec.to_array()
  let mut d : Int32 = 0
  while d < schars.length() && schars[d] == '.' {
    d = d + 1
  }
  let mod_part = sg_chars_range_to_string(schars, d, schars.length())
  let dir_parts_all = sg_split_char(from_path, '/')
  let dir_count = dir_parts_all.length() - 1
  let segments : Array[String] = []
  if d == 0 {
    if !sg_py_valid_module_name(mod_part) {
      return None
    }
    for seg in sg_split_char(mod_part, '.') {
      segments.push(seg)
    }
  } else {
    let pops = d - 1
    if dir_count < pops {
      return None
    }
    let mut k = 0
    while k < dir_count - pops {
      segments.push(dir_parts_all[k])
      k = k + 1
    }
    if mod_part.length() > 0 {
      if !sg_py_valid_module_name(mod_part) {
        return None
      }
      for seg in sg_split_char(mod_part, '.') {
        segments.push(seg)
      }
    }
  }
  if segments.length() == 0 {
    return None
  }
  let rel = sg_join_strings(segments, "/")
  sg_unique_suffix_match([rel + ".py", rel + "/__init__.py"], path_index)
}

// ---------------------------------------------------------------------------
// Java subset
// ---------------------------------------------------------------------------

///|
/// Mask Java line/block comments, string and char literals, and `"""` text
/// blocks to spaces without shifting line numbers.
fn sg_java_mask_lines(lines : Array[String]) -> Array[String] {
  let out : Array[String] = []
  // state: 0 code, 1 block comment, 2 text block
  let mut state = 0
  for raw in lines {
    let chars = raw.to_array()
    let buf = StringBuilder()
    let mut i : Int32 = 0
    while i < chars.length() {
      if state == 1 {
        if chars[i] == '*' && i + 1 < chars.length() && chars[i + 1] == '/' {
          buf.write_string("  ")
          state = 0
          i = i + 2
        } else {
          buf.write_char(' ')
          i = i + 1
        }
      } else if state == 2 {
        if chars[i] == '"' &&
          i + 2 < chars.length() &&
          chars[i + 1] == '"' &&
          chars[i + 2] == '"' {
          buf.write_string("   ")
          state = 0
          i = i + 3
        } else {
          buf.write_char(' ')
          i = i + 1
        }
      } else {
        let c = chars[i]
        if c == '/' && i + 1 < chars.length() && chars[i + 1] == '/' {
          break
        } else if c == '/' && i + 1 < chars.length() && chars[i + 1] == '*' {
          buf.write_string("  ")
          state = 1
          i = i + 2
        } else if c == '"' &&
          i + 2 < chars.length() &&
          chars[i + 1] == '"' &&
          chars[i + 2] == '"' {
          buf.write_string("   ")
          state = 2
          i = i + 3
        } else if c == '"' || c == '\'' {
          let quote = c
          buf.write_char(' ')
          i = i + 1
          while i < chars.length() {
            if chars[i] == '\\' && i + 1 < chars.length() {
              buf.write_string("  ")
              i = i + 2
            } else if chars[i] == quote {
              buf.write_char(' ')
              i = i + 1
              break
            } else {
              buf.write_char(' ')
              i = i + 1
            }
          }
        } else {
          buf.write_char(c)
          i = i + 1
        }
      }
    }
    out.push(buf.to_string())
  }
  out
}

///|
fn sg_java_skip_annotations(chars : Array[Char], start : Int32) -> Int32 {
  let mut i = start
  let n = chars.length()
  while i < n {
    while i < n && chars[i].is_whitespace() {
      i = i + 1
    }
    if i < n && chars[i] == '@' {
      // `@interface` is a type declaration, not an annotation.
      let rest = sg_chars_range_to_string(chars, i + 1, i + 10)
      if rest == "interface" {
        return i
      }
      i = i + 1
      while i < n && sg_is_ident_char(chars[i]) {
        i = i + 1
      }
      while i < n && chars[i].is_whitespace() {
        i = i + 1
      }
      if i < n && chars[i] == '(' {
        let mut bal = 0
        while i < n {
          if chars[i] == '(' {
            bal = bal + 1
          } else if chars[i] == ')' {
            bal = bal - 1
            if bal == 0 {
              i = i + 1
              break
            }
          }
          i = i + 1
        }
      }
    } else {
      break
    }
  }
  i
}

///|
fn sg_java_keyword_pos(
  chars : Array[Char],
  start : Int32,
  keyword : String,
) -> Int32? {
  let kchars = keyword.to_array()
  let kn = kchars.length()
  let n = chars.length()
  let mut i = start
  while i + kn <= n {
    let mut ok = true
    let mut j = 0
    while j < kn {
      if chars[i + j] != kchars[j] {
        ok = false
        break
      }
      j = j + 1
    }
    if ok {
      let before_ok = i == 0 || chars[i - 1].is_whitespace()
      let after_ok = i + kn == n || chars[i + kn].is_whitespace()
      if before_ok && after_ok {
        return Some(i)
      }
    }
    i = i + 1
  }
  None
}

///|
fn sg_java_find_type_kw(chars : Array[Char], start : Int32) -> (Int32, Int32)? {
  let kws = ["@interface", "class", "interface", "enum", "record"]
  let mut best : (Int32, Int32)? = None
  for kw in kws {
    match sg_java_keyword_pos(chars, start, kw) {
      Some(pos) =>
        match best {
          Some((bp, _)) => if pos < bp { best = Some((pos, kw.length())) }
          None => best = Some((pos, kw.length()))
        }
      None => ()
    }
  }
  best
}

///|
fn sg_depth_at(
  code_lines : Array[String],
  line_idx : Int32,
  char_idx : Int32,
) -> Int32 {
  let mut d : Int32 = 0
  let mut k = 0
  while k < line_idx && k < code_lines.length() {
    d = d + sg_brace_delta(code_lines[k])
    k = k + 1
  }
  let chars = code_lines[line_idx].to_array()
  let mut j = 0
  while j < char_idx && j < chars.length() {
    if chars[j] == '{' {
      d = d + 1
    } else if chars[j] == '}' {
      d = d - 1
    }
    j = j + 1
  }
  d
}

///|
/// Find the next `{` (returning `(line_idx, char_idx, depth_inside_body)`) or
/// `None` if a `;` or end of search window comes first.
fn sg_java_find_body_open(
  code_lines : Array[String],
  start_idx : Int32,
  start_char : Int32,
  max_lines : Int32,
) -> (Int32, Int32, Int32)? {
  let mut d = sg_depth_at(code_lines, start_idx, start_char)
  let last = code_lines.length() - 1
  let limit = if start_idx + max_lines < last {
    start_idx + max_lines
  } else {
    last
  }
  let mut k = start_idx
  while k <= limit {
    let chars = code_lines[k].to_array()
    let mut j : Int32 = if k == start_idx { start_char } else { 0 }
    while j < chars.length() {
      let c = chars[j]
      if c == '{' {
        return Some((k, j, d + 1))
      } else if c == '}' {
        d = d - 1
      } else if c == ';' {
        return None
      }
      j = j + 1
    }
    k = k + 1
  }
  None
}

///|
fn sg_java_matching_paren(
  code_lines : Array[String],
  start_idx : Int32,
  open_char_idx : Int32,
) -> (Int32, Int32)? {
  let mut bal = 0
  let last = code_lines.length() - 1
  let limit = if start_idx + 39 < last { start_idx + 39 } else { last }
  let mut k = start_idx
  while k <= limit {
    let chars = code_lines[k].to_array()
    let mut j : Int32 = if k == start_idx { open_char_idx } else { 0 }
    while j < chars.length() {
      if chars[j] == '(' {
        bal = bal + 1
      } else if chars[j] == ')' {
        bal = bal - 1
        if bal == 0 {
          return Some((k, j))
        }
      }
      j = j + 1
    }
    k = k + 1
  }
  None
}

///|
/// Skip optional `throws ...` after a method's closing `)` and return the end
/// line of its `{ ... }` body or `;` declaration. Rejects enum-constant lists
/// (`FOO(1), BAR(2);`) where `,` follows `)`.
fn sg_java_after_parens(
  code_lines : Array[String],
  close_idx : Int32,
  close_char : Int32,
) -> Int32? {
  let last = code_lines.length() - 1
  let mut k = close_idx
  let mut j = close_char + 1
  let mut steps = 0
  while steps < 400 {
    steps = steps + 1
    if k > last {
      return None
    }
    let chars = code_lines[k].to_array()
    if j >= chars.length() {
      k = k + 1
      j = 0
      continue
    }
    if chars[j].is_whitespace() {
      j = j + 1
      continue
    }
    if chars[j] == '{' {
      return Some(sg_go_matching_brace_line(code_lines, k, j))
    }
    if chars[j] == ';' {
      return Some(k + 1)
    }
    if chars[j] == 't' {
      let tail = sg_chars_range_to_string(chars, j, j + 6)
      if tail == "throws" &&
        (j + 6 >= chars.length() || chars[j + 6].is_whitespace()) {
        j = j + 6
        let mut tsteps = 0
        let mut done = false
        while tsteps < 400 && !done {
          tsteps = tsteps + 1
          if k > last {
            return None
          }
          let tc = code_lines[k].to_array()
          if j >= tc.length() {
            k = k + 1
            j = 0
          } else {
            let ch = tc[j]
            if ch == '{' {
              return Some(sg_go_matching_brace_line(code_lines, k, j))
            }
            if ch == ';' {
              return Some(k + 1)
            }
            if ch.is_whitespace() ||
              ch == '.' ||
              ch == ',' ||
              sg_is_ident_char(ch) {
              j = j + 1
            } else {
              done = true
            }
          }
        }
      }
    }
    return None
  }
  None
}

///|
fn sg_java_is_method_excluded_word(word : String) -> Bool {
  for
    kw in [
      "if", "for", "while", "switch", "catch", "return", "new", "throw", "do", "else",
      "try", "synchronized", "assert", "package", "import", "this", "super", "break",
      "continue", "yield", "class", "interface", "enum", "record", "extends", "implements",
      "throws", "finally", "case", "default", "instanceof", "var",
    ] {
    if word == kw {
      return true
    }
  }
  false
}

///|
/// Extract method name immediately before `(` given `(` position and the line's
/// first non-annotation offset. Rejects field initializers and call sites.
fn sg_java_method_name_before(
  code_lines : Array[String],
  start_idx : Int32,
  start_off : Int32,
  open_idx : Int32,
  open_char : Int32,
) -> String? {
  let mut k = start_idx
  while k <= open_idx && k < code_lines.length() {
    let chars = code_lines[k].to_array()
    let from : Int32 = if k == start_idx { start_off } else { 0 }
    let to : Int32 = if k == open_idx { open_char } else { chars.length() }
    let mut j = from
    while j < to {
      let ch = chars[j]
      if ch == '=' || ch == ';' || ch == '{' || ch == '}' {
        return None
      }
      j = j + 1
    }
    k = k + 1
  }
  let name_line_idx = if open_idx == start_idx { open_idx } else { start_idx }
  let line_chars = code_lines[name_line_idx].to_array()
  let mut end_pos : Int32 = if open_idx == start_idx {
    open_char - 1
  } else {
    line_chars.length() - 1
  }
  while end_pos >= 0 && line_chars[end_pos].is_whitespace() {
    end_pos = end_pos - 1
  }
  if end_pos < 0 {
    return None
  }
  let mut begin_pos = end_pos
  while begin_pos >= 0 && sg_is_ident_char(line_chars[begin_pos]) {
    begin_pos = begin_pos - 1
  }
  begin_pos = begin_pos + 1
  let name = sg_chars_range_to_string(line_chars, begin_pos, end_pos + 1)
  if name.length() == 0 || sg_java_is_method_excluded_word(name) {
    return None
  }
  let mut prev = begin_pos - 1
  while prev >= 0 && line_chars[prev].is_whitespace() {
    prev = prev - 1
  }
  if prev >= 0 && line_chars[prev] == '.' {
    return None
  }
  if prev >= 0 {
    let mut wend = prev
    while wend >= 0 && sg_is_ident_char(line_chars[wend]) {
      wend = wend - 1
    }
    let w = sg_chars_range_to_string(line_chars, wend + 1, prev + 1)
    if w == "new" {
      return None
    }
  }
  Some(name)
}

///|
fn sg_java_find_first_paren_from(
  code_lines : Array[String],
  start_idx : Int32,
  start_off : Int32,
  max_lines : Int32,
) -> (Int32, Int32)? {
  let last = code_lines.length() - 1
  let limit = if start_idx + max_lines < last {
    start_idx + max_lines
  } else {
    last
  }
  let mut k = start_idx
  while k <= limit {
    let chars = code_lines[k].to_array()
    let mut j : Int32 = if k == start_idx { start_off } else { 0 }
    while j < chars.length() {
      let c = chars[j]
      if c == '(' {
        return Some((k, j))
      }
      if c == '{' || c == '}' || c == ';' || c == '=' {
        return None
      }
      j = j + 1
    }
    k = k + 1
  }
  None
}

///|
fn sg_extract_java(
  path : String,
  lines : Array[String],
) -> (Array[SymbolEntry], Array[SgRawRef]) {
  let code_lines = sg_java_mask_lines(lines)
  let symbols : Array[SymbolEntry] = []
  let refs : Array[SgRawRef] = []
  let line_start_depth : Array[Int32] = []
  let mut depth : Int32 = 0
  for line in code_lines {
    line_start_depth.push(depth)
    depth = depth + sg_brace_delta(line)
  }
  // Stack entries: (type_name, body_depth, end_line)
  let type_stack : Array[(String, Int32, Int32)] = []
  let mut i : Int32 = 0
  while i < code_lines.length() {
    let line_no = i + 1
    while type_stack.length() > 0 {
      let top = type_stack[type_stack.length() - 1]
      if top.2 < line_no {
        let _ = type_stack.pop()
      } else {
        break
      }
    }
    let chars = code_lines[i].to_array()
    let start_off = sg_java_skip_annotations(chars, 0)
    if line_start_depth[i] == 0 {
      let trimmed = sg_chars_range_to_string(chars, start_off, chars.length())
        .trim()
        .to_owned()
      let import_rest = match sg_prefix_rest(trimmed, "import") {
        Some(rest) =>
          match sg_prefix_rest(rest, "static") {
            Some(srest) => Some(srest)
            None => Some(rest)
          }
        None => None
      }
      match import_rest {
        Some(rest) => {
          let buf = StringBuilder()
          buf.write_string(rest)
          let mut end_line = i
          if !rest.contains(";") {
            let mut k = i + 1
            let limit = if i + 10 < code_lines.length() {
              i + 10
            } else {
              code_lines.length() - 1
            }
            while k <= limit {
              let next_trim = code_lines[k].trim().to_owned()
              buf.write_string(next_trim)
              end_line = k
              if next_trim.contains(";") {
                break
              }
              k = k + 1
            }
          }
          let full = buf.to_string()
          let spec_buf = StringBuilder()
          for c in full {
            if c == ';' {
              break
            }
            if !c.is_whitespace() {
              spec_buf.write_char(c)
            }
          }
          let spec = spec_buf.to_string()
          if spec.length() > 0 && !spec.has_prefix(".") {
            refs.push(SgRawRef::{
              specifier: spec,
              kind: Import,
              line: line_no,
            })
          }
          i = end_line + 1
          continue
        }
        None => ()
      }
    }
    let enclosing : String? = if type_stack.length() > 0 {
      Some(type_stack[type_stack.length() - 1].0)
    } else {
      None
    }
    let mut handled_type = false
    match sg_java_find_type_kw(chars, start_off) {
      Some((kw_pos, kw_len)) => {
        let mut name_start = kw_pos + kw_len
        while name_start < chars.length() && chars[name_start].is_whitespace() {
          name_start = name_start + 1
        }
        let mut name_end = name_start
        while name_end < chars.length() && sg_is_ident_char(chars[name_end]) {
          name_end = name_end + 1
        }
        let type_name = sg_chars_range_to_string(chars, name_start, name_end)
        if type_name.length() > 0 {
          let mut after_name = name_end
          while after_name < chars.length() && chars[after_name].is_whitespace() {
            after_name = after_name + 1
          }
          let next_ch = if after_name < chars.length() {
            chars[after_name]
          } else {
            ' '
          }
          if next_ch == ' ' ||
            next_ch == '{' ||
            next_ch == '(' ||
            next_ch == '<' ||
            next_ch == '\t' {
            match sg_java_find_body_open(code_lines, i, after_name, 15) {
              Some((bl, bc, body_depth)) => {
                let end_line = sg_go_matching_brace_line(code_lines, bl, bc)
                symbols.push(SymbolEntry::{
                  name: type_name,
                  kind: Type,
                  path,
                  start_line: line_no,
                  end_line,
                  container: enclosing,
                })
                type_stack.push((type_name, body_depth, end_line))
                handled_type = true
              }
              None => ()
            }
          }
        }
      }
      None => ()
    }
    if !handled_type && type_stack.length() > 0 {
      let top = type_stack[type_stack.length() - 1]
      let rest_nonempty = sg_chars_range_to_string(
          chars,
          start_off,
          chars.length(),
        )
        .trim()
        .length() >
        0
      if line_start_depth[i] == top.1 && rest_nonempty {
        match sg_java_find_first_paren_from(code_lines, i, start_off, 0) {
          Some((open_idx, open_char)) =>
            match
              sg_java_method_name_before(
                code_lines, i, start_off, open_idx, open_char,
              ) {
              Some(mname) =>
                match sg_java_matching_paren(code_lines, open_idx, open_char) {
                  Some((close_idx, close_char)) =>
                    match
                      sg_java_after_parens(code_lines, close_idx, close_char) {
                      Some(end_line) =>
                        symbols.push(SymbolEntry::{
                          name: mname,
                          kind: Function,
                          path,
                          start_line: line_no,
                          end_line,
                          container: Some(top.0),
                        })
                      None => ()
                    }
                  None => ()
                }
              None => ()
            }
          None => ()
        }
      }
    }
    i = i + 1
  }
  (symbols, refs)
}

///|
fn sg_resolve_java_specifier(
  spec : String,
  path_index : SgPathIndex,
) -> String? {
  if spec.length() == 0 {
    return None
  }
  for c in spec {
    if c == '*' || c == '/' || c.is_whitespace() {
      return None
    }
  }
  let segs = sg_split_char(spec, '.')
  if segs.length() < 2 {
    return None
  }
  for seg in segs {
    if seg.length() == 0 {
      return None
    }
  }
  let mut n = segs.length()
  while n >= 2 {
    let parts : Array[String] = []
    let mut k = 0
    while k < n {
      parts.push(segs[k])
      k = k + 1
    }
    let rel = sg_join_strings(parts, "/") + ".java"
    if path_index.file_set.contains(rel) {
      return Some(rel)
    }
    let suffix = "/" + rel
    let matches : Array[String] = []
    for p in path_index.files {
      if p == rel || p.has_suffix(suffix) {
        matches.push(p)
      }
    }
    if matches.length() == 1 {
      return Some(matches[0])
    }
    if matches.length() > 1 {
      return None
    }
    n = n - 1
  }
  None
}
