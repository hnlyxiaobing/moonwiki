///|
priv struct ExpectedCitation {
  evidence_id : String
  path : String
  label : String
  href : String?
  known : Bool
  resolvable : Bool
  first_block : Int32
  first_id_index : Int32
  mut covered : Bool
}

///|
priv struct ExpectedSet {
  items : Array[ExpectedCitation]
  ids : Array[String]
  paths : Array[String]
}

///|
fn audit_array_contains(items : Array[String], value : String) -> Bool {
  for item in items {
    if item == value {
      return true
    }
  }
  false
}

///|
fn build_expected_set(
  page : PageIr,
  evidence_pool : Array[@model.Evidence],
  resolver : LinkResolver,
) -> ExpectedSet {
  let items : Array[ExpectedCitation] = []
  let ids : Array[String] = []
  let paths : Array[String] = []
  let blocks = page.blocks()
  let mut i = 0
  while i < blocks.length() {
    let block_ids = blocks[i].evidence_ids()
    let mut j = 0
    while j < block_ids.length() {
      let id = block_ids[j]
      if !audit_array_contains(ids, id) {
        ids.push(id)
        match find_evidence(evidence_pool, id) {
          None =>
            items.push(ExpectedCitation::{
              evidence_id: id,
              path: "",
              label: "",
              href: None,
              known: false,
              resolvable: false,
              first_block: i,
              first_id_index: j,
              covered: false,
            })
          Some(evidence) => {
            let path = evidence.path().to_string()
            let start = evidence.start_line().to_string()
            let end = evidence.end_line().to_string()
            let label = path + ":L" + start + "-L" + end
            let anchor = "#L" + start + "-L" + end
            let mut href : String? = None
            let mut resolvable = false
            match resolver.resolve(evidence) {
              Ok(citation) =>
                if citation.label() == label {
                  match citation.href() {
                    Some(value) => {
                      href = Some(value)
                      if value.has_suffix(anchor) {
                        resolvable = true
                      }
                    }
                    None => if resolver.mode() == NoLinks { resolvable = true }
                  }
                }
              Err(_) => ()
            }
            if !audit_array_contains(paths, path) {
              paths.push(path)
            }
            items.push(ExpectedCitation::{
              evidence_id: id,
              path,
              label,
              href,
              known: true,
              resolvable,
              first_block: i,
              first_id_index: j,
              covered: false,
            })
          }
        }
      }
      j = j + 1
    }
    i = i + 1
  }
  ExpectedSet::{ items, ids, paths, }
}

///|
priv struct FenceSpan {
  open_line : Int32
  close_line : Int32
  info : String
}

///|
priv struct MarkdownView {
  lines : Array[String]
  frontmatter_end : Int32
  fenced : Array[Bool]
  fences : Array[FenceSpan]
}

///|
fn split_markdown_lines(markdown : String) -> Array[String] {
  let lines : Array[String] = []
  for raw in markdown.split("\n") {
    lines.push(raw.to_owned())
  }
  lines
}

///|
fn audit_is_blank_line(line : String) -> Bool {
  line.trim().length() == 0
}

///|
fn build_markdown_view(markdown : String) -> MarkdownView {
  let lines = split_markdown_lines(markdown)
  let n = lines.length()
  let fenced : Array[Bool] = []
  let mut fill = 0
  while fill < n {
    fenced.push(false)
    fill = fill + 1
  }
  let mut frontmatter_end = 0
  if n > 0 && lines[0].trim() == "---" {
    let mut i = 1
    let mut found = false
    while i < n && !found {
      if lines[i].trim() == "---" {
        frontmatter_end = i + 1
        found = true
      }
      i = i + 1
    }
  }
  let fences : Array[FenceSpan] = []
  let mut in_fence = false
  let mut fence_char = 0
  let mut fence_len = 0
  let mut fence_open = 0
  let mut fence_info = ""
  let mut i = frontmatter_end
  while i < n {
    let trimmed = lines[i].trim()
    if !in_fence {
      let mut run = 0
      let mut ch = 0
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
        fence_open = i
        fence_info = trimmed[run:trimmed.length()].trim().to_owned()
        fenced[i] = true
      }
    } else {
      fenced[i] = true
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
        fences.push(FenceSpan::{
          open_line: fence_open,
          close_line: i,
          info: fence_info,
        })
        in_fence = false
      }
    }
    i = i + 1
  }
  if in_fence {
    fences.push(FenceSpan::{
      open_line: fence_open,
      close_line: -1,
      info: fence_info,
    })
  }
  MarkdownView::{ lines, frontmatter_end, fenced, fences, }
}

///|
priv struct BlockPosition {
  located : Bool
  line : Int32
  text_start : Int32
  text : String
}

///|
fn empty_block_position() -> BlockPosition {
  BlockPosition::{ located: false, line: -1, text_start: 0, text: "", }
}

///|
fn find_exact_nonfenced(
  lines : Array[String],
  fenced : Array[Bool],
  from : Int32,
  target : String,
) -> Int32 {
  let mut i = from
  while i < lines.length() {
    if !fenced[i] && lines[i] == target {
      return i
    }
    i = i + 1
  }
  -1
}

///|
fn find_prefix_nonfenced(
  lines : Array[String],
  fenced : Array[Bool],
  from : Int32,
  prefix : String,
) -> Int32 {
  let mut i = from
  while i < lines.length() {
    if !fenced[i] && lines[i].has_prefix(prefix) {
      return i
    }
    i = i + 1
  }
  -1
}

///|
fn find_consecutive_lines(
  lines : Array[String],
  fenced : Array[Bool],
  from : Int32,
  base_lines : Array[String],
  require_nonfenced : Bool,
) -> Int32 {
  let m = base_lines.length()
  if m == 0 {
    return -1
  }
  let n = lines.length()
  let mut s = from
  while s + m <= n {
    let mut ok = true
    let mut k = 0
    while k < m && ok {
      if require_nonfenced && fenced[s + k] {
        ok = false
      } else if lines[s + k] != base_lines[k] {
        ok = false
      }
      k = k + 1
    }
    if ok {
      return s
    }
    s = s + 1
  }
  -1
}

///|
fn next_non_blank_line(lines : Array[String], from : Int32) -> Int32 {
  let mut i = from
  while i < lines.length() {
    if !audit_is_blank_line(lines[i]) {
      return i
    }
    i = i + 1
  }
  -1
}

///|
fn is_toc_entry_line(line : String) -> Bool {
  let trimmed = line.trim()
  trimmed.has_prefix("- ") || trimmed == "_（本页暂无标题）_"
}

///|
fn is_list_item_line(line : String) -> Bool {
  let trimmed = line.trim()
  if trimmed.has_prefix("- ") {
    return true
  }
  let mut i = 0
  while i < trimmed.length() && is_digit_code(trimmed.at(i).to_int()) {
    i = i + 1
  }
  i > 0 &&
  i + 1 < trimmed.length() &&
  trimmed.at(i).to_int() == 46 &&
  trimmed.at(i + 1).to_int() == 32
}

///|
fn find_fence_span(
  view : MarkdownView,
  from : Int32,
  info : String,
) -> FenceSpan? {
  for span in view.fences {
    if span.open_line >= from && span.info == info {
      return Some(span)
    }
  }
  None
}

///|
fn find_next_table_end(
  lines : Array[String],
  fenced : Array[Bool],
  from : Int32,
) -> Int32 {
  let n = lines.length()
  let mut i = from
  while i < n {
    if !fenced[i] && lines[i].trim().has_prefix("|") {
      let mut end = i
      let mut j = i + 1
      while j < n && !fenced[j] && lines[j].trim().has_prefix("|") {
        end = j
        j = j + 1
      }
      return end
    }
    i = i + 1
  }
  -1
}

///|
fn find_next_list_end(
  lines : Array[String],
  fenced : Array[Bool],
  from : Int32,
) -> Int32 {
  let n = lines.length()
  let mut i = from
  while i < n {
    if !fenced[i] && is_list_item_line(lines[i]) {
      let mut end = i
      let mut j = i + 1
      while j < n && !fenced[j] && is_list_item_line(lines[j]) {
        end = j
        j = j + 1
      }
      return end
    }
    i = i + 1
  }
  -1
}

///|
fn source_block_position(
  view : MarkdownView,
  line : Int32,
  marker : String,
) -> BlockPosition {
  let text = view.lines[line]
  let start = marker.length()
  let tail = if start <= text.length() {
    text[start:text.length()].to_owned()
  } else {
    ""
  }
  BlockPosition::{ located: true, line, text_start: start, text: tail, }
}

///|
fn source_line_after(
  view : MarkdownView,
  after_line : Int32,
  marker : String,
) -> Int32 {
  let k = next_non_blank_line(view.lines, after_line + 1)
  if k >= 0 && view.lines[k].has_prefix(marker) {
    k
  } else {
    -1
  }
}

///|
fn locate_mermaid_block(
  view : MarkdownView,
  cursor : Int32,
  block : MermaidBlock,
) -> (Int32, BlockPosition) {
  let marker = "**图表来源**："
  let base = render_mermaid_fence(block.diagram())
  let base_lines = split_markdown_lines(base)
  let start = find_consecutive_lines(
    view.lines,
    view.fenced,
    cursor,
    base_lines,
    false,
  )
  if start >= 0 {
    let end = start + base_lines.length() - 1
    let source = source_line_after(view, end, marker)
    if source >= 0 {
      return (source + 1, source_block_position(view, source, marker))
    }
    return (end + 1, empty_block_position())
  }
  match find_fence_span(view, cursor, "mermaid") {
    Some(span) =>
      if span.close_line >= 0 {
        let source = source_line_after(view, span.close_line, marker)
        if source >= 0 {
          return (source + 1, source_block_position(view, source, marker))
        }
        return (span.close_line + 1, empty_block_position())
      } else {
        return (cursor, empty_block_position())
      }
    None => {
      let mut i = cursor
      while i < view.lines.length() {
        if !view.fenced[i] &&
          view.lines[i].trim().has_prefix("> [Mermaid diagram omitted") {
          let source = source_line_after(view, i, marker)
          if source >= 0 {
            return (source + 1, source_block_position(view, source, marker))
          }
          return (i + 1, empty_block_position())
        }
        i = i + 1
      }
      (cursor, empty_block_position())
    }
  }
}

///|
fn locate_code_block(
  view : MarkdownView,
  cursor : Int32,
  block : CodeBlock,
) -> (Int32, BlockPosition) {
  let marker = "**代码来源**："
  let base = render_code_fence(block.language(), block.text())
  let base_lines = split_markdown_lines(base)
  let start = find_consecutive_lines(
    view.lines,
    view.fenced,
    cursor,
    base_lines,
    false,
  )
  if start >= 0 {
    let end = start + base_lines.length() - 1
    let source = source_line_after(view, end, marker)
    if source >= 0 {
      return (source + 1, source_block_position(view, source, marker))
    }
    return (end + 1, empty_block_position())
  }
  match find_fence_span(view, cursor, block.language()) {
    Some(span) =>
      if span.close_line >= 0 {
        let source = source_line_after(view, span.close_line, marker)
        if source >= 0 {
          return (source + 1, source_block_position(view, source, marker))
        }
        return (span.close_line + 1, empty_block_position())
      } else {
        return (cursor, empty_block_position())
      }
    None => {
      if block.language() == "mermaid" {
        let mut i = cursor
        while i < view.lines.length() {
          if !view.fenced[i] &&
            view.lines[i].trim().has_prefix("> [Mermaid diagram omitted") {
            let source = source_line_after(view, i, marker)
            if source >= 0 {
              return (source + 1, source_block_position(view, source, marker))
            }
            return (i + 1, empty_block_position())
          }
          i = i + 1
        }
      }
      (cursor, empty_block_position())
    }
  }
}

///|
fn locate_table_block(
  view : MarkdownView,
  cursor : Int32,
  block : TableBlock,
) -> (Int32, BlockPosition) {
  let marker = "**表格来源**："
  let base = render_table(block.headers().to_owned(), block.rows().to_owned())
  let base_lines = split_markdown_lines(base)
  let start = find_consecutive_lines(
    view.lines,
    view.fenced,
    cursor,
    base_lines,
    true,
  )
  if start >= 0 {
    let end = start + base_lines.length() - 1
    let source = source_line_after(view, end, marker)
    if source >= 0 {
      return (source + 1, source_block_position(view, source, marker))
    }
    return (end + 1, empty_block_position())
  }
  let fallback_end = find_next_table_end(view.lines, view.fenced, cursor)
  if fallback_end >= 0 {
    let source = source_line_after(view, fallback_end, marker)
    if source >= 0 {
      return (source + 1, source_block_position(view, source, marker))
    }
    return (fallback_end + 1, empty_block_position())
  }
  (cursor, empty_block_position())
}

///|
fn locate_list_block(
  view : MarkdownView,
  cursor : Int32,
  block : ListBlock,
) -> (Int32, BlockPosition) {
  let marker = "**列表来源**："
  let base = render_list(block.ordered(), block.items().to_owned())
  let base_lines = split_markdown_lines(base)
  let start = find_consecutive_lines(
    view.lines,
    view.fenced,
    cursor,
    base_lines,
    true,
  )
  if start >= 0 {
    let end = start + base_lines.length() - 1
    let source = source_line_after(view, end, marker)
    if source >= 0 {
      return (source + 1, source_block_position(view, source, marker))
    }
    return (end + 1, empty_block_position())
  }
  let fallback_end = find_next_list_end(view.lines, view.fenced, cursor)
  if fallback_end >= 0 {
    let source = source_line_after(view, fallback_end, marker)
    if source >= 0 {
      return (source + 1, source_block_position(view, source, marker))
    }
    return (fallback_end + 1, empty_block_position())
  }
  (cursor, empty_block_position())
}

///|
fn locate_blocks(page : PageIr, view : MarkdownView) -> Array[BlockPosition] {
  let blocks = page.blocks()
  let positions : Array[BlockPosition] = []
  let mut init = 0
  while init < blocks.length() {
    positions.push(empty_block_position())
    init = init + 1
  }
  let headings : Array[HeadingBlock] = []
  for block in blocks {
    match block {
      Heading(heading) => headings.push(heading)
      _ => ()
    }
  }
  let mut cursor = view.frontmatter_end
  let mut i = 0
  while i < blocks.length() {
    match blocks[i] {
      Heading(_) => {
        let base = render_block(blocks[i], headings)
        let found = find_exact_nonfenced(view.lines, view.fenced, cursor, base)
        if found >= 0 {
          cursor = found + 1
        }
      }
      Paragraph(_) => {
        let base = render_block(blocks[i], headings)
        let found = find_exact_nonfenced(view.lines, view.fenced, cursor, base)
        if found >= 0 {
          cursor = found + 1
        }
      }
      Toc => {
        let base = render_block(blocks[i], headings)
        let base_lines = split_markdown_lines(base)
        let start = find_consecutive_lines(
          view.lines,
          view.fenced,
          cursor,
          base_lines,
          true,
        )
        if start >= 0 {
          cursor = start + base_lines.length()
        } else {
          let found = find_exact_nonfenced(
            view.lines,
            view.fenced,
            cursor,
            "**目录**",
          )
          if found >= 0 {
            let mut probe = found + 1
            while probe < view.lines.length() &&
                  audit_is_blank_line(view.lines[probe]) {
              probe = probe + 1
            }
            let mut end = probe
            while end < view.lines.length() &&
                  is_toc_entry_line(view.lines[end]) {
              end = end + 1
            }
            cursor = if end > probe { end } else { found + 1 }
          }
        }
      }
      Claim(_) => {
        let base = render_block(blocks[i], headings)
        let found = find_prefix_nonfenced(view.lines, view.fenced, cursor, base)
        if found >= 0 {
          let line = view.lines[found]
          let start = base.length()
          let tail = if start <= line.length() {
            line[start:line.length()].to_owned()
          } else {
            ""
          }
          positions[i] = BlockPosition::{
            located: true,
            line: found,
            text_start: start,
            text: tail,
          }
          cursor = found + 1
        }
      }
      Callout(_) => {
        let base = render_block(blocks[i], headings)
        let found = find_prefix_nonfenced(view.lines, view.fenced, cursor, base)
        if found >= 0 {
          let line = view.lines[found]
          let start = base.length()
          let tail = if start <= line.length() {
            line[start:line.length()].to_owned()
          } else {
            ""
          }
          positions[i] = BlockPosition::{
            located: true,
            line: found,
            text_start: start,
            text: tail,
          }
          cursor = found + 1
        }
      }
      Citation(_) => {
        let marker = "**来源**："
        let found = find_prefix_nonfenced(
          view.lines,
          view.fenced,
          cursor,
          marker,
        )
        if found >= 0 {
          positions[i] = source_block_position(view, found, marker)
          cursor = found + 1
        }
      }
      Mermaid(mermaid) => {
        let (next_cursor, pos) = locate_mermaid_block(view, cursor, mermaid)
        positions[i] = pos
        cursor = next_cursor
      }
      Code(code) => {
        let (next_cursor, pos) = locate_code_block(view, cursor, code)
        positions[i] = pos
        cursor = next_cursor
      }
      Table(table) => {
        let (next_cursor, pos) = locate_table_block(view, cursor, table)
        positions[i] = pos
        cursor = next_cursor
      }
      List(list) => {
        let (next_cursor, pos) = locate_list_block(view, cursor, list)
        positions[i] = pos
        cursor = next_cursor
      }
    }
    i = i + 1
  }
  positions
}

///|
priv enum AuditTokenKind {
  AuditLinkToken
  AuditBareToken
  AuditRawPathToken
}

///|
priv struct AuditToken {
  line : Int32
  start : Int32
  end : Int32
  kind : AuditTokenKind
  label : String
  target : String
  label_path : String
  target_path : String
  label_has_range : Bool
  target_has_anchor : Bool
  unterminated : Bool
  target_start : Int32
  target_end : Int32
}

///|
fn audit_has_at(text : String, pos : Int32, needle : String) -> Bool {
  if pos < 0 || pos + needle.length() > text.length() {
    return false
  }
  let mut i = 0
  while i < needle.length() {
    if text.at(pos + i).to_int() != needle.at(i).to_int() {
      return false
    }
    i = i + 1
  }
  true
}

///|
fn line_range_suffix_start(text : String, marker : String) -> Int32 {
  let m = marker.length()
  let n = text.length()
  let mut last = -1
  let mut i = 0
  while i + m <= n {
    let mut matched = true
    let mut j = 0
    while j < m {
      if text.at(i + j).to_int() != marker.at(j).to_int() {
        matched = false
        break
      }
      j = j + 1
    }
    if matched {
      last = i
    }
    i = i + 1
  }
  if last <= 0 {
    return -1
  }
  let mut p = last + m
  let d1 = p
  while p < n && is_digit_code(text.at(p).to_int()) {
    p = p + 1
  }
  if p == d1 || p + 2 > n {
    return -1
  }
  if text.at(p).to_int() != 45 || text.at(p + 1).to_int() != 76 {
    return -1
  }
  p = p + 2
  let d2 = p
  while p < n && is_digit_code(text.at(p).to_int()) {
    p = p + 1
  }
  if p != n || p == d2 {
    return -1
  }
  last
}

///|
fn parse_colon_range_at(line : String, colon : Int32) -> Int32 {
  let n = line.length()
  if colon + 2 > n {
    return -1
  }
  if line.at(colon).to_int() != 58 || line.at(colon + 1).to_int() != 76 {
    return -1
  }
  let mut p = colon + 2
  let d1 = p
  while p < n && is_digit_code(line.at(p).to_int()) {
    p = p + 1
  }
  if p == d1 || p + 2 > n {
    return -1
  }
  if line.at(p).to_int() != 45 || line.at(p + 1).to_int() != 76 {
    return -1
  }
  p = p + 2
  let d2 = p
  while p < n && is_digit_code(line.at(p).to_int()) {
    p = p + 1
  }
  if p == d2 {
    return -1
  }
  p
}

///|
fn contains_unescaped_marker(text : String, marker : String) -> Bool {
  let m = marker.length()
  let n = text.length()
  let mut i = 0
  while i + m <= n {
    let mut matched = true
    let mut j = 0
    while j < m {
      if text.at(i + j).to_int() != marker.at(j).to_int() {
        matched = false
        break
      }
      j = j + 1
    }
    if matched && (i == 0 || text.at(i - 1).to_int() != 92) {
      return true
    }
    i = i + 1
  }
  false
}

///|
fn bare_start_boundary(line : String, start : Int32) -> Bool {
  if start <= 0 {
    return true
  }
  if start >= 2 && line.at(start - 2).to_int() == 92 {
    return true
  }
  let prev = line.at(start - 1).to_int()
  if prev == 92 {
    return false
  }
  if prev >= 128 {
    return true
  }
  if prev == 32 || prev == 9 || prev == 13 || prev == 10 {
    return true
  }
  let alnum = (prev >= 48 && prev <= 57) ||
    (prev >= 65 && prev <= 90) ||
    (prev >= 97 && prev <= 122)
  if alnum {
    return true
  }
  if prev == 47 ||
    prev == 46 ||
    prev == 45 ||
    prev == 95 ||
    prev == 126 ||
    prev == 43 ||
    prev == 64 ||
    prev == 37 {
    return false
  }
  true
}

///|
fn bare_stop_before(line : String, pos : Int32) -> Bool {
  if pos <= 0 {
    return true
  }
  let c = line.at(pos - 1).to_int()
  if c == 32 || c == 9 || c == 13 || c == 10 || c >= 128 || c == 92 {
    return true
  }
  c == 33 ||
  c == 34 ||
  c == 39 ||
  c == 40 ||
  c == 41 ||
  c == 42 ||
  c == 44 ||
  c == 58 ||
  c == 59 ||
  c == 60 ||
  c == 62 ||
  c == 91 ||
  c == 93 ||
  c == 96 ||
  c == 123 ||
  c == 124 ||
  c == 125
}

///|
fn scan_links_on_line(line : String, line_index : Int32) -> Array[AuditToken] {
  let tokens : Array[AuditToken] = []
  let n = line.length()
  let mut cursor = 0
  while cursor < n {
    let mut sep = -1
    let mut i = cursor
    while i + 1 < n {
      if line.at(i).to_int() == 93 && line.at(i + 1).to_int() == 40 {
        sep = i
        break
      }
      i = i + 1
    }
    if sep < 0 {
      cursor = n
      continue
    }
    let mut open = -1
    let mut j = sep - 1
    while j >= cursor {
      if line.at(j).to_int() == 91 {
        let mut escaped = false
        if j > 0 && line.at(j - 1).to_int() == 92 {
          escaped = true
        }
        if !escaped {
          open = j
          break
        }
      }
      j = j - 1
    }
    if open < 0 {
      cursor = sep + 2
      continue
    }
    let label = line[open + 1:sep].to_owned()
    let target_start = sep + 2
    let mut close = -1
    let mut k = target_start
    while k < n {
      if line.at(k).to_int() == 41 {
        close = k
        break
      }
      k = k + 1
    }
    let mut target = ""
    let mut end = n
    let mut target_end = n
    let mut unterminated = false
    if close >= 0 {
      target = line[target_start:close].to_owned()
      end = close + 1
      target_end = close
    } else {
      target = line[target_start:n].to_owned()
      end = n
      target_end = n
      unterminated = true
    }
    let label_range = line_range_suffix_start(label, ":L")
    let label_has_range = label_range >= 0
    let label_path = if label_has_range {
      label[:label_range].to_owned()
    } else {
      label
    }
    let target_anchor = line_range_suffix_start(target, "#L")
    let target_has_anchor = target_anchor >= 0
    let target_path = if target_has_anchor {
      target[:target_anchor].to_owned()
    } else {
      target
    }
    tokens.push(AuditToken::{
      line: line_index,
      start: open,
      end,
      kind: AuditLinkToken,
      label,
      target,
      label_path,
      target_path,
      label_has_range,
      target_has_anchor,
      unterminated,
      target_start,
      target_end,
    })
    cursor = end
  }
  tokens
}

///|
fn match_expected_bare_label(
  expected : ExpectedSet,
  line : String,
  range_end : Int32,
) -> (Int32, String)? {
  let mut best_start = -1
  let mut best_len = -1
  let mut best_label = ""
  for e in expected.items {
    if e.known && e.label.length() > 0 && e.label.length() <= range_end {
      let s = range_end - e.label.length()
      if bare_start_boundary(line, s) && audit_has_at(line, s, e.label) {
        if e.label.length() > best_len {
          best_len = e.label.length()
          best_start = s
          best_label = e.label
        }
      }
    }
  }
  if best_start >= 0 {
    Some((best_start, best_label))
  } else {
    None
  }
}

///|
fn scan_bare_on_line(
  line : String,
  line_index : Int32,
  expected : ExpectedSet,
  links : Array[AuditToken],
) -> Array[AuditToken] {
  let tokens : Array[AuditToken] = []
  let n = line.length()
  let mut i = 0
  while i < n {
    let mut skip_to = -1
    for span in links {
      if i >= span.start && i < span.end && span.end > skip_to {
        skip_to = span.end
      }
    }
    if skip_to > i {
      i = skip_to
      continue
    }
    if line.at(i).to_int() == 58 && (i == 0 || line.at(i - 1).to_int() != 92) {
      let range_end = parse_colon_range_at(line, i)
      if range_end >= 0 {
        let mut start = i
        let mut label = ""
        match match_expected_bare_label(expected, line, range_end) {
          Some(pair) => {
            start = pair.0
            label = pair.1
          }
          None => {
            while start > 0 && !bare_stop_before(line, start) {
              start = start - 1
            }
            label = line[start:range_end].to_owned()
          }
        }
        let label_path = line[start:i].to_owned()
        tokens.push(AuditToken::{
          line: line_index,
          start,
          end: range_end,
          kind: AuditBareToken,
          label,
          target: "",
          label_path,
          target_path: "",
          label_has_range: true,
          target_has_anchor: false,
          unterminated: false,
          target_start: -1,
          target_end: -1,
        })
        i = range_end
        continue
      }
    }
    i = i + 1
  }
  tokens
}

///|
fn path_cont_code(code : Int32) -> Bool {
  if code >= 48 && code <= 57 {
    return true
  }
  if code >= 65 && code <= 90 {
    return true
  }
  if code >= 97 && code <= 122 {
    return true
  }
  code == 47 ||
  code == 46 ||
  code == 45 ||
  code == 95 ||
  code == 126 ||
  code == 43 ||
  code == 64 ||
  code == 37
}

///|
fn raw_path_boundary_ok(
  line : String,
  start : Int32,
  path_len : Int32,
  range_start : Int32,
  range_end : Int32,
) -> Bool {
  let end = start + path_len
  if start > range_start && path_cont_code(line.at(start - 1).to_int()) {
    return false
  }
  if end < range_end && path_cont_code(line.at(end).to_int()) {
    return false
  }
  true
}

///|
fn spans_overlap(spans : Array[AuditToken], start : Int32, end : Int32) -> Bool {
  for span in spans {
    if start < span.end && end > span.start {
      return true
    }
  }
  false
}

///|
fn scan_raw_paths_on_line(
  line : String,
  line_index : Int32,
  expected : ExpectedSet,
  links : Array[AuditToken],
  bares : Array[AuditToken],
  range_start : Int32,
  range_end : Int32,
) -> Array[AuditToken] {
  let tokens : Array[AuditToken] = []
  let mut pi = 0
  while pi < expected.paths.length() {
    let path = expected.paths[pi]
    let plen = path.length()
    let mut pos = range_start
    while pos + plen <= range_end {
      if audit_has_at(line, pos, path) &&
        raw_path_boundary_ok(line, pos, plen, range_start, range_end) &&
        !spans_overlap(links, pos, pos + plen) &&
        !spans_overlap(bares, pos, pos + plen) {
        let occ_end = pos + plen
        let next_code = if occ_end < line.length() {
          line.at(occ_end).to_int()
        } else {
          -1
        }
        let followed_by_anchor = next_code == 35
        let followed_by_range = next_code == 58 &&
          parse_colon_range_at(line, occ_end) >= 0
        if !followed_by_anchor && !followed_by_range {
          tokens.push(AuditToken::{
            line: line_index,
            start: pos,
            end: occ_end,
            kind: AuditRawPathToken,
            label: path,
            target: "",
            label_path: path,
            target_path: "",
            label_has_range: false,
            target_has_anchor: false,
            unterminated: false,
            target_start: -1,
            target_end: -1,
          })
        }
        pos = occ_end
      } else {
        pos = pos + 1
      }
    }
    pi = pi + 1
  }
  tokens
}

///|
fn is_citation_marker_line(line : String) -> Bool {
  let trimmed = line.trim()
  trimmed.has_prefix("**图表来源**：") ||
  trimmed.has_prefix("**表格来源**：") ||
  trimmed.has_prefix("**代码来源**：") ||
  trimmed.has_prefix("**列表来源**：") ||
  trimmed.has_prefix("**来源**：") ||
  trimmed.has_prefix("**本节来源**：") ||
  trimmed.has_prefix("> **本文引用的文件**：")
}

///|
fn collect_audit_tokens(
  page : PageIr,
  view : MarkdownView,
  expected : ExpectedSet,
  positions : Array[BlockPosition],
) -> Array[AuditToken] {
  let tokens : Array[AuditToken] = []
  let blocks = page.blocks()
  let mut li = view.frontmatter_end
  while li < view.lines.length() {
    if !view.fenced[li] {
      let line = view.lines[li]
      let links = scan_links_on_line(line, li)
      let bares = scan_bare_on_line(line, li, expected, links)
      let mut raw_start = -1
      if is_citation_marker_line(line) {
        raw_start = 0
      }
      let mut bi = 0
      while bi < positions.length() {
        let p = positions[bi]
        if p.located && p.line == li {
          match blocks[bi] {
            Claim(claim) =>
              if claim.evidence_ids().length() > 0 &&
                (raw_start < 0 || p.text_start < raw_start) {
                raw_start = p.text_start
              }
            Callout(callout) =>
              if callout.evidence_ids().length() > 0 &&
                (raw_start < 0 || p.text_start < raw_start) {
                raw_start = p.text_start
              }
            _ => ()
          }
        }
        bi = bi + 1
      }
      let raws : Array[AuditToken] = if raw_start >= 0 &&
        raw_start < line.length() {
        scan_raw_paths_on_line(
          line,
          li,
          expected,
          links,
          bares,
          raw_start,
          line.length(),
        )
      } else {
        []
      }
      for token in links {
        tokens.push(token)
      }
      for token in bares {
        tokens.push(token)
      }
      for token in raws {
        tokens.push(token)
      }
    }
    li = li + 1
  }
  tokens.sort_by(fn(a, b) {
    if a.line != b.line {
      a.line - b.line
    } else {
      a.start - b.start
    }
  })
  tokens
}

///|
fn expected_citation_text(e : ExpectedCitation) -> String {
  match e.href {
    Some(href) => e.label + " (" + href + ")"
    None => e.label
  }
}

///|
fn expected_first_by_id(
  expected : ExpectedSet,
  id : String,
) -> ExpectedCitation? {
  for e in expected.items {
    if e.evidence_id == id {
      return Some(e)
    }
  }
  None
}

///|
fn expected_first_by_label(
  expected : ExpectedSet,
  label : String,
) -> ExpectedCitation? {
  for e in expected.items {
    if e.known && e.label == label {
      return Some(e)
    }
  }
  None
}

///|
fn expected_first_by_href(
  expected : ExpectedSet,
  target : String,
) -> ExpectedCitation? {
  for e in expected.items {
    if e.known {
      match e.href {
        Some(href) => if href == target { return Some(e) }
        None => ()
      }
    }
  }
  None
}

///|
fn expected_first_by_any_path(
  expected : ExpectedSet,
  path : String,
) -> ExpectedCitation? {
  if path.length() == 0 {
    return None
  }
  for e in expected.items {
    if e.known && e.path.length() > 0 {
      if path == e.path || path.has_suffix("/" + e.path) {
        return Some(e)
      }
    }
  }
  None
}

///|
fn expected_link_match(
  expected : ExpectedSet,
  label : String,
  target : String,
) -> ExpectedCitation? {
  for e in expected.items {
    if e.known && e.resolvable && e.label == label {
      match e.href {
        Some(href) => if href == target { return Some(e) }
        None => ()
      }
    }
  }
  None
}

///|
fn expected_bare_match(
  expected : ExpectedSet,
  label : String,
) -> ExpectedCitation? {
  for e in expected.items {
    if e.known && e.resolvable && e.label == label {
      return Some(e)
    }
  }
  None
}

///|
fn mark_expected_covered_bare(expected : ExpectedSet, label : String) -> Unit {
  for e in expected.items {
    if e.known && e.resolvable && e.label == label {
      e.covered = true
    }
  }
}

///|
fn mark_expected_covered_link(
  expected : ExpectedSet,
  label : String,
  href : String,
) -> Unit {
  for e in expected.items {
    if e.known && e.resolvable && e.label == label {
      match e.href {
        Some(value) => if value == href { e.covered = true }
        None => ()
      }
    }
  }
}

///|
fn pool_has_path(evidence_pool : Array[@model.Evidence], path : String) -> Bool {
  if path.length() == 0 {
    return false
  }
  for ev in evidence_pool {
    let pool_path = ev.path().to_string()
    if path == pool_path || path.has_suffix("/" + pool_path) {
      return true
    }
  }
  false
}

///|
fn bare_citation_mismatch_detail(
  expected : ExpectedSet,
  evidence_pool : Array[@model.Evidence],
  token : AuditToken,
) -> String {
  match expected_first_by_any_path(expected, token.label_path) {
    Some(e) =>
      if e.resolvable {
        "bare citation line range does not match the evidence; expected " +
        expected_citation_text(e)
      } else {
        "resolver cannot produce a valid citation for " + e.label
      }
    None =>
      match expected_first_by_label(expected, token.label) {
        Some(e) =>
          "resolver cannot produce a valid citation for " +
          expected_citation_text(e)
        None =>
          if pool_has_path(evidence_pool, token.label_path) {
            "bare citation source is in the evidence pool but not cited by the page IR; expected a path:Lstart-Lend label for an IR-cited evidence"
          } else {
            "bare citation does not match any evidence cited by the page IR; expected path:Lstart-Lend"
          }
      }
  }
}

///|
fn link_citation_mismatch_detail(
  expected : ExpectedSet,
  evidence_pool : Array[@model.Evidence],
  token : AuditToken,
) -> String {
  match expected_first_by_label(expected, token.label) {
    Some(e) =>
      match e.href {
        Some(href) =>
          if token.target == href {
            "citation does not match the referenced evidence; expected " +
            expected_citation_text(e)
          } else {
            "citation href/anchor does not match the evidence; expected href " +
            href +
            " for label " +
            e.label
          }
        None =>
          "resolver cannot produce an href for evidence " +
          e.label +
          "; expected " +
          expected_citation_text(e)
      }
    None =>
      match expected_first_by_href(expected, token.target) {
        Some(e) =>
          "citation label does not match the evidence for href " +
          token.target +
          "; expected label " +
          e.label
        None =>
          match expected_first_by_any_path(expected, token.label_path) {
            Some(e) =>
              if e.resolvable {
                "citation line range or anchor does not match the evidence; expected " +
                expected_citation_text(e)
              } else {
                "resolver cannot produce a valid citation for " + e.label
              }
            None =>
              match expected_first_by_any_path(expected, token.target_path) {
                Some(e) =>
                  if e.resolvable {
                    "citation line range or anchor does not match the evidence; expected " +
                    expected_citation_text(e)
                  } else {
                    "resolver cannot produce a valid citation for " + e.label
                  }
                None =>
                  if pool_has_path(evidence_pool, token.label_path) ||
                    pool_has_path(evidence_pool, token.target_path) {
                    "citation source is in the evidence pool but not cited by the page IR"
                  } else {
                    "citation does not match any evidence cited by the page IR; expected a resolver-generated path:Lstart-Lend link"
                  }
              }
          }
      }
  }
}

///|
fn link_is_citation_shaped(expected : ExpectedSet, token : AuditToken) -> Bool {
  if contains_unescaped_marker(token.label, ":L") ||
    contains_unescaped_marker(token.target, "#L") {
    return true
  }
  match expected_first_by_any_path(expected, token.label_path) {
    Some(_) => true
    None =>
      match expected_first_by_any_path(expected, token.target_path) {
        Some(_) => true
        None => false
      }
  }
}

///|
fn classify_audit_tokens(
  tokens : Array[AuditToken],
  expected : ExpectedSet,
  evidence_pool : Array[@model.Evidence],
  resolver : LinkResolver,
  errors : Array[ValidationIssue],
) -> Unit {
  let mode = resolver.mode()
  let mode_text = mode.to_string()
  let mut idx = 0
  while idx < tokens.length() {
    let token = tokens[idx]
    let location = "markdown:citation[" + token.label + "]"
    match token.kind {
      AuditRawPathToken => {
        let detail = match expected_first_by_any_path(expected, token.label) {
          Some(e) =>
            if mode == NoLinks {
              "bare citation is missing its :Lstart-Lend line range; expected " +
              e.label
            } else {
              "citation is missing its path:Lstart-Lend label and #Lstart-Lend anchor; expected " +
              expected_citation_text(e)
            }
          None =>
            "bare citation is missing its :Lstart-Lend line range; expected path:Lstart-Lend"
        }
        errors.push(
          ValidationIssue::make(CitationLineMissing, location, detail),
        )
      }
      AuditBareToken =>
        if mode == NoLinks {
          match expected_bare_match(expected, token.label) {
            Some(e) => mark_expected_covered_bare(expected, e.label)
            None =>
              errors.push(
                ValidationIssue::make(
                  CitationMismatch,
                  location,
                  bare_citation_mismatch_detail(expected, evidence_pool, token),
                ),
              )
          }
        } else {
          let expected_text = match
            expected_first_by_any_path(expected, token.label_path) {
            Some(e) =>
              match e.href {
                Some(href) => "expected [" + e.label + "](" + href + ")"
                None => "expected " + e.label
              }
            None =>
              match expected_first_by_label(expected, token.label) {
                Some(e) => "expected link for " + e.label
                None =>
                  "expected a resolver-generated [path:Lstart-Lend](href) link"
              }
          }
          let detail = "bare citation label lacks its #Lstart-Lend anchor under " +
            mode_text +
            " source links; " +
            expected_text
          errors.push(
            ValidationIssue::make(CitationLineMissing, location, detail),
          )
        }
      AuditLinkToken =>
        if !link_is_citation_shaped(expected, token) {
          ()
        } else if token.unterminated {
          errors.push(
            ValidationIssue::make(
              CitationMismatch,
              location,
              "citation link target is unterminated",
            ),
          )
        } else if mode == NoLinks {
          if !token.label_has_range {
            let detail = match
              expected_first_by_any_path(expected, token.label_path) {
              Some(e) =>
                "citation link label is missing its :Lstart-Lend line range; expected bare label " +
                e.label
              None =>
                "citation link label is missing its :Lstart-Lend line range; expected bare path:Lstart-Lend text"
            }
            errors.push(
              ValidationIssue::make(CitationLineMissing, location, detail),
            )
          } else {
            errors.push(
              ValidationIssue::make(
                CitationMismatch,
                location,
                "source links are disabled (none); citations must be plain path:Lstart-Lend text, not a Markdown link",
              ),
            )
          }
        } else if !token.label_has_range || !token.target_has_anchor {
          let expected_text = match
            expected_first_by_any_path(expected, token.label_path) {
            Some(e) => "expected " + expected_citation_text(e)
            None =>
              match expected_first_by_label(expected, token.label) {
                Some(e) => "expected " + expected_citation_text(e)
                None =>
                  "expected a resolver-generated [path:Lstart-Lend](href#Lstart-Lend) link"
              }
          }
          errors.push(
            ValidationIssue::make(
              CitationLineMissing,
              location,
              "citation label must end with :Lstart-Lend and href must end with #Lstart-Lend; " +
              expected_text,
            ),
          )
        } else {
          match expected_link_match(expected, token.label, token.target) {
            Some(e) => {
              let href = match e.href {
                Some(h) => h
                None => ""
              }
              mark_expected_covered_link(expected, e.label, href)
            }
            None =>
              errors.push(
                ValidationIssue::make(
                  CitationMismatch,
                  location,
                  link_citation_mismatch_detail(expected, evidence_pool, token),
                ),
              )
          }
        }
    }
    idx = idx + 1
  }
}

///|
fn token_relates_to_path(token : AuditToken, path : String) -> Bool {
  if path.length() == 0 {
    return false
  }
  if token.label_path == path ||
    token.target_path == path ||
    token.label == path {
    return true
  }
  token.target_path.length() > path.length() + 1 &&
  token.target_path.has_suffix("/" + path)
}

///|
fn text_contains_path_outside_tokens(
  text : String,
  path : String,
  tokens : Array[AuditToken],
  pos_tokens : Array[Int32],
  pos_line : Int32,
  text_start : Int32,
) -> Bool {
  let plen = path.length()
  let n = text.length()
  if plen == 0 || plen > n {
    return false
  }
  let mut pos = 0
  while pos + plen <= n {
    if audit_has_at(text, pos, path) {
      let before_ok = pos == 0 || !path_cont_code(text.at(pos - 1).to_int())
      let end = pos + plen
      let after_ok = end == n || !path_cont_code(text.at(end).to_int())
      if before_ok && after_ok {
        let abs_start = text_start + pos
        let abs_end = text_start + end
        let mut covered = false
        for idx in pos_tokens {
          let token = tokens[idx]
          if token.line == pos_line &&
            abs_start < token.end &&
            abs_end > token.start {
            covered = true
          }
        }
        if !covered {
          return true
        }
      }
    }
    pos = pos + 1
  }
  false
}

///|
fn token_matches_evidence_exact(
  token : AuditToken,
  e : ExpectedCitation,
) -> Bool {
  if !e.known || !e.resolvable {
    return false
  }
  match token.kind {
    AuditLinkToken =>
      if token.unterminated ||
        !token.label_has_range ||
        !token.target_has_anchor {
        false
      } else {
        match e.href {
          Some(href) => token.label == e.label && token.target == href
          None => false
        }
      }
    AuditBareToken =>
      match e.href {
        None => token.label == e.label
        Some(_) => false
      }
    AuditRawPathToken => false
  }
}

///|
fn audit_block_visibility(
  page : PageIr,
  positions : Array[BlockPosition],
  tokens : Array[AuditToken],
  expected : ExpectedSet,
  errors : Array[ValidationIssue],
  missing_ids : Array[String],
  present_ids : Array[String],
) -> Unit {
  let blocks = page.blocks()
  let mut i = 0
  while i < blocks.length() {
    let raw_ids = blocks[i].evidence_ids()
    let ids : Array[String] = []
    let first_index : Array[Int32] = []
    let mut rj = 0
    while rj < raw_ids.length() {
      let id = raw_ids[rj]
      if !audit_array_contains(ids, id) {
        ids.push(id)
        first_index.push(rj)
      }
      rj = rj + 1
    }
    let pos = positions[i]
    let pos_tokens : Array[Int32] = []
    if pos.located {
      let mut ti = 0
      while ti < tokens.length() {
        let token = tokens[ti]
        if token.line == pos.line && token.start >= pos.text_start {
          pos_tokens.push(ti)
        }
        ti = ti + 1
      }
    }
    let claimed : Array[Bool] = []
    let present : Array[Bool] = []
    let mut ci = 0
    while ci < pos_tokens.length() {
      claimed.push(false)
      ci = ci + 1
    }
    let mut pi = 0
    while pi < ids.length() {
      present.push(false)
      pi = pi + 1
    }
    let mut a = 0
    while a < ids.length() {
      match expected_first_by_id(expected, ids[a]) {
        Some(e) =>
          if e.known {
            let mut k = 0
            let mut found = false
            while k < pos_tokens.length() && !found {
              if !claimed[k] {
                let token = tokens[pos_tokens[k]]
                if token_matches_evidence_exact(token, e) {
                  claimed[k] = true
                  found = true
                }
              }
              k = k + 1
            }
            if found {
              present[a] = true
            }
          }
        None => ()
      }
      a = a + 1
    }
    let mut a2 = 0
    while a2 < ids.length() {
      if !present[a2] {
        match expected_first_by_id(expected, ids[a2]) {
          Some(e) =>
            if e.known {
              let mut k = 0
              let mut found = false
              while k < pos_tokens.length() && !found {
                if !claimed[k] {
                  let token = tokens[pos_tokens[k]]
                  if token_relates_to_path(token, e.path) {
                    claimed[k] = true
                    found = true
                  }
                }
                k = k + 1
              }
              if found {
                present[a2] = true
              }
            }
          None => ()
        }
      }
      a2 = a2 + 1
    }
    let mut a3 = 0
    while a3 < ids.length() {
      let id = ids[a3]
      let location = "blocks[" +
        i.to_string() +
        "].evidence_ids[" +
        first_index[a3].to_string() +
        "]"
      match expected_first_by_id(expected, id) {
        None => ()
        Some(e) =>
          if present[a3] {
            if !audit_array_contains(present_ids, id) {
              present_ids.push(id)
            }
          } else if !e.known {
            errors.push(
              ValidationIssue::make(
                CitationMissing,
                location,
                "evidence id is not in the supplied evidence pool; citation cannot be verified",
              ),
            )
            if !audit_array_contains(missing_ids, id) {
              missing_ids.push(id)
            }
          } else if pos.located &&
            text_contains_path_outside_tokens(
              pos.text,
              e.path,
              tokens,
              pos_tokens,
              pos.line,
              pos.text_start,
            ) {
            if !audit_array_contains(present_ids, id) {
              present_ids.push(id)
            }
          } else {
            errors.push(
              ValidationIssue::make(
                CitationMissing,
                location,
                "evidence-bearing block has no visible citation for " +
                e.label +
                "; expected " +
                expected_citation_text(e),
              ),
            )
            if !audit_array_contains(missing_ids, id) {
              missing_ids.push(id)
            }
          }
      }
      a3 = a3 + 1
    }
    i = i + 1
  }
}

///|
fn audit_global_coverage(
  expected : ExpectedSet,
  tokens : Array[AuditToken],
  missing_ids : Array[String],
  present_ids : Array[String],
  errors : Array[ValidationIssue],
) -> Unit {
  let mut i = 0
  while i < expected.items.length() {
    let e = expected.items[i]
    if !e.covered &&
      !audit_array_contains(missing_ids, e.evidence_id) &&
      !audit_array_contains(present_ids, e.evidence_id) {
      let location = "blocks[" +
        e.first_block.to_string() +
        "].evidence_ids[" +
        e.first_id_index.to_string() +
        "]"
      if !e.known {
        errors.push(
          ValidationIssue::make(
            CitationMissing,
            location,
            "evidence id is not in the supplied evidence pool; citation cannot be verified",
          ),
        )
      } else {
        let mut related = false
        let mut ti = 0
        while ti < tokens.length() && !related {
          if token_relates_to_path(tokens[ti], e.path) {
            related = true
          }
          ti = ti + 1
        }
        if !related {
          errors.push(
            ValidationIssue::make(
              CitationMissing,
              location,
              "cited evidence " +
              e.label +
              " is absent from the rendered Markdown",
            ),
          )
        }
      }
    }
    i = i + 1
  }
}

///|
fn is_id_cont_code(code : Int32) -> Bool {
  if code >= 48 && code <= 57 {
    return true
  }
  if code >= 65 && code <= 90 {
    return true
  }
  if code >= 97 && code <= 122 {
    return true
  }
  code == 95 ||
  code == 45 ||
  code == 46 ||
  code == 47 ||
  code == 35 ||
  code == 58 ||
  code == 126 ||
  code == 43 ||
  code == 64 ||
  code == 37
}

///|
fn is_soft_id_sep(code : Int32) -> Bool {
  code == 46 || code == 45 || code == 58 || code == 35
}

///|
fn id_boundary_before(line : String, start : Int32) -> Bool {
  if start <= 0 {
    return true
  }
  let prev = line.at(start - 1).to_int()
  if prev >= 128 || prev == 32 || prev == 9 || prev == 13 || prev == 10 {
    return true
  }
  if !is_id_cont_code(prev) {
    return true
  }
  if is_soft_id_sep(prev) {
    if start - 2 < 0 {
      return true
    }
    return !is_id_cont_code(line.at(start - 2).to_int())
  }
  false
}

///|
fn id_boundary_after(line : String, end : Int32) -> Bool {
  let n = line.length()
  if end >= n {
    return true
  }
  let next = line.at(end).to_int()
  if next >= 128 || next == 32 || next == 9 || next == 13 || next == 10 {
    return true
  }
  if !is_id_cont_code(next) {
    return true
  }
  if is_soft_id_sep(next) {
    if end + 1 >= n {
      return true
    }
    return !is_id_cont_code(line.at(end + 1).to_int())
  }
  false
}

///|
fn known_leak_ids(
  expected : ExpectedSet,
  evidence_pool : Array[@model.Evidence],
) -> Array[String] {
  let ids : Array[String] = []
  for id in expected.ids {
    if id.length() > 0 && !audit_array_contains(ids, id) {
      ids.push(id)
    }
  }
  for ev in evidence_pool {
    let id = ev.evidence_id()
    if id.length() > 0 && !audit_array_contains(ids, id) {
      ids.push(id)
    }
  }
  ids.sort_by(fn(a, b) {
    if a.length() != b.length() {
      b.length() - a.length()
    } else {
      a.lexical_compare(b)
    }
  })
  ids
}

///|
fn scan_citation_leaks(
  view : MarkdownView,
  tokens : Array[AuditToken],
  known_ids : Array[String],
  errors : Array[ValidationIssue],
) -> Unit {
  let mut li = view.frontmatter_end
  while li < view.lines.length() {
    if !view.fenced[li] {
      let line = view.lines[li]
      let n = line.length()
      let targets : Array[(Int32, Int32)] = []
      for token in tokens {
        if token.line == li {
          match token.kind {
            AuditLinkToken =>
              if token.target_start >= 0 &&
                token.target_end > token.target_start {
                targets.push((token.target_start, token.target_end))
              }
            _ => ()
          }
        }
      }
      let mut pos = 0
      while pos < n {
        let mut skip_to = -1
        for pair in targets {
          if pos >= pair.0 && pos < pair.1 && pair.1 > skip_to {
            skip_to = pair.1
          }
        }
        if skip_to > pos {
          pos = skip_to
          continue
        }
        let mut matched_id = false
        let mut ki = 0
        while ki < known_ids.length() && !matched_id {
          let id = known_ids[ki]
          let len = id.length()
          if pos + len <= n &&
            audit_has_at(line, pos, id) &&
            id_boundary_before(line, pos) &&
            id_boundary_after(line, pos + len) {
            errors.push(
              ValidationIssue::make(
                CitationIdLeaked,
                "markdown:leak[" + id + "]",
                "bare evidence id appears in rendered text outside frontmatter, code fences and link targets",
              ),
            )
            pos = pos + len
            matched_id = true
          }
          ki = ki + 1
        }
        if matched_id {
          continue
        }
        if pos + 2 < n &&
          line.at(pos).to_int() == 35 &&
          line.at(pos + 1).to_int() == 76 &&
          is_digit_code(line.at(pos + 2).to_int()) {
          let mut end = pos + 2
          while end < n && is_digit_code(line.at(end).to_int()) {
            end = end + 1
          }
          if end + 2 <= n &&
            line.at(end).to_int() == 45 &&
            line.at(end + 1).to_int() == 76 {
            let mut d = end + 2
            while d < n && is_digit_code(line.at(d).to_int()) {
              d = d + 1
            }
            if d > end + 2 {
              end = d
            }
          }
          let snippet = line[pos:end].to_owned()
          errors.push(
            ValidationIssue::make(
              CitationIdLeaked,
              "markdown:leak[" + snippet + "]",
              "bare #Lx-Ly source anchor appears in rendered text outside frontmatter, code fences and link targets",
            ),
          )
          pos = end
          continue
        }
        pos = pos + 1
      }
    }
    li = li + 1
  }
}

///|
pub fn validate_rendered_citations(
  page : PageIr,
  markdown : String,
  evidence_pool : Array[@model.Evidence],
  resolver : LinkResolver,
) -> ValidationReport {
  let view = build_markdown_view(markdown)
  let expected = build_expected_set(page, evidence_pool, resolver)
  let positions = locate_blocks(page, view)
  let tokens = collect_audit_tokens(page, view, expected, positions)
  let errors : Array[ValidationIssue] = []
  classify_audit_tokens(tokens, expected, evidence_pool, resolver, errors)
  let missing_ids : Array[String] = []
  let present_ids : Array[String] = []
  audit_block_visibility(
    page, positions, tokens, expected, errors, missing_ids, present_ids,
  )
  audit_global_coverage(expected, tokens, missing_ids, present_ids, errors)
  let known_ids = known_leak_ids(expected, evidence_pool)
  scan_citation_leaks(view, tokens, known_ids, errors)
  ValidationReport::{ errors, warnings: [], source_exemption: None, }
}
