// Deterministic page block compiler (ADR-033 Phase 2).
//
// Turns one PageFacts card into a strict PageIr page for the converged DocKinds
// (`module/architecture/overview/flow/config/ops/index`). It emits structural
// blocks and lookup blocks (file/symbol/signature/dependency/config/test/
// coverage tables, grounded diagrams, source citations and sanitized evidence
// excerpts) only. It never emits narrative claims, never uses renderer
// placeholder paragraphs, and never invents paths, symbols, line numbers or
// evidence ids. All content is bound to existing evidence ids from the fact
// card.

///|
/// Maximum characters of sanitized evidence excerpts in one deterministic page.
const DET_PAGE_EXCERPT_CHARS : Int32 = 12_000

///|
/// Default maximum rows for one lookup table.
const DET_MAX_TABLE_ROWS : Int32 = 80

///|
/// Whether the output language uses Chinese templates (empty or `zh*`).
fn det_is_zh(language : String) -> Bool {
  let lower = language.trim().to_owned().to_lower()
  lower.length() == 0 || lower.has_prefix("zh")
}

///|
/// Truncate a string to at most `max_chars` Unicode scalar values.
fn det_truncate_chars(text : String, max_chars : Int32) -> String {
  if max_chars <= 0 {
    return ""
  }
  let buf = StringBuilder()
  let mut count = 0
  for c in text {
    if count >= max_chars {
      break
    }
    buf.write_char(c)
    count = count + 1
  }
  buf.to_string()
}

///|
/// Flatten one string for a single-line block field / table cell.
fn det_cell(text : String, max_chars : Int32) -> String {
  let chars = text.to_array()
  let buf = StringBuilder()
  let mut has_output = false
  let mut pending_space = false
  let mut count = 0
  let mut i = 0
  while i < chars.length() {
    let c = chars[i]
    let code = c.to_int()
    let is_control = code < 32 ||
      (code >= 127 && code <= 159) ||
      code == 0x2028 ||
      code == 0x2029
    if is_control || c == ' ' || c == '\t' {
      if has_output {
        pending_space = true
      }
      i = i + 1
      continue
    }
    if count >= max_chars {
      break
    }
    if pending_space {
      buf.write_char(' ')
      pending_space = false
      count = count + 1
    }
    has_output = true
    // Prevent a source-anchor shape (`#L<digit>`) from leaking into rendered
    // prose/table cells; code excerpts stay in fenced code blocks instead.
    if code == 35 &&
      i + 2 < chars.length() &&
      chars[i + 1].to_int() == 76 &&
      chars[i + 2].to_int() >= 48 &&
      chars[i + 2].to_int() <= 57 {
      buf.write_char((0xFF03).unsafe_to_char())
    } else {
      buf.write_char(c)
    }
    count = count + 1
    i = i + 1
  }
  buf.to_string().trim().to_owned()
}

///|
/// Append a validated block result; a validation failure is recorded as a
/// fixed warning tag and the block is omitted (never an illegal structure).
fn det_push(
  out : Array[@document.Block],
  warnings : Array[String],
  tag : String,
  result : Result[@document.Block, String],
) -> Unit {
  match result {
    Ok(block) => out.push(block)
    Err(_) => {
      let warning = "deterministic-block-skipped:" + tag
      let mut exists = false
      for existing in warnings {
        if existing == warning {
          exists = true
          break
        }
      }
      if !exists {
        warnings.push(warning)
      }
    }
  }
}

///|
/// Map one document error to a fixed compiler error tag.
fn det_doc_err(tag : String, err : @document.DocumentError) -> String {
  "deterministic:" + tag + ":" + err.diagnostic_code()
}

///|
/// Add a heading block.
fn det_heading(
  out : Array[@document.Block],
  warnings : Array[String],
  level : Int32,
  text : String,
) -> Unit {
  let t = det_cell(text, 200)
  let r = match @document.HeadingBlock::make(level, t) {
    Ok(h) => Ok(@document.Block::Heading(h))
    Err(e) => Err(det_doc_err("heading", e))
  }
  det_push(out, warnings, "heading", r)
}

///|
/// Add a plain structural paragraph block.
fn det_paragraph(
  out : Array[@document.Block],
  warnings : Array[String],
  text : String,
) -> Unit {
  let t = det_cell(text, 600)
  if t.length() == 0 {
    return
  }
  let r = match @document.ParagraphBlock::make(t) {
    Ok(p) => Ok(@document.Block::Paragraph(p))
    Err(e) => Err(det_doc_err("paragraph", e))
  }
  det_push(out, warnings, "paragraph", r)
}

///|
/// Add a table block (omitted when it has no headers or no rows).
fn det_table(
  out : Array[@document.Block],
  warnings : Array[String],
  tag : String,
  headers : Array[String],
  rows : Array[Array[String]],
  ids : Array[String],
) -> Unit {
  if headers.length() == 0 || rows.length() == 0 {
    return
  }
  let r = match @document.TableBlock::make(headers, rows, ids) {
    Ok(t) => Ok(@document.Block::Table(t))
    Err(e) => Err(det_doc_err(tag, e))
  }
  det_push(out, warnings, tag, r)
}

///|
/// Add a code block with literal sanitized text.
fn det_code(
  out : Array[@document.Block],
  warnings : Array[String],
  tag : String,
  language : String,
  text : String,
  ids : Array[String],
) -> Unit {
  if text.length() == 0 {
    return
  }
  let r = match @document.CodeBlock::make(language, text, ids) {
    Ok(c) => Ok(@document.Block::Code(c))
    Err(e) => Err(det_doc_err(tag, e))
  }
  det_push(out, warnings, tag, r)
}

///|
/// Add a list block.
fn det_list(
  out : Array[@document.Block],
  warnings : Array[String],
  tag : String,
  ordered : Bool,
  items : Array[String],
  ids : Array[String],
) -> Unit {
  if items.length() == 0 {
    return
  }
  let r = match @document.ListBlock::make(ordered, items, ids) {
    Ok(l) => Ok(@document.Block::List(l))
    Err(e) => Err(det_doc_err(tag, e))
  }
  det_push(out, warnings, tag, r)
}

///|
/// Add a Mermaid diagram block.
fn det_mermaid(
  out : Array[@document.Block],
  warnings : Array[String],
  tag : String,
  source : String,
  ids : Array[String],
) -> Unit {
  if source.length() == 0 || ids.length() == 0 {
    return
  }
  let r = match @document.MermaidBlock::make(source, ids) {
    Ok(m) => Ok(@document.Block::Mermaid(m))
    Err(e) => Err(det_doc_err(tag, e))
  }
  det_push(out, warnings, tag, r)
}

///|
/// Add a citation block.
fn det_citation(
  out : Array[@document.Block],
  warnings : Array[String],
  ids : Array[String],
) -> Unit {
  if ids.length() == 0 {
    return
  }
  let r = match @document.CitationBlock::make(ids) {
    Ok(c) => Ok(@document.Block::Citation(c))
    Err(e) => Err(det_doc_err("citation", e))
  }
  det_push(out, warnings, "citation", r)
}

///|
/// Push unique non-empty ids.
fn det_push_id(out : Array[String], id : String) -> Unit {
  if id.length() == 0 {
    return
  }
  let mut i = 0
  while i < out.length() {
    if out[i] == id {
      return
    }
    i = i + 1
  }
  out.push(id)
}

///|
/// Push all unique ids from `src` into `out`.
fn det_collect_ids(out : Array[String], src : Array[String]) -> Unit {
  let mut i = 0
  while i < src.length() {
    det_push_id(out, src[i])
    i = i + 1
  }
}

///|
/// Compiler working state.
priv struct DetCtx {
  facts : PageFacts
  zh : Bool
  warnings : Array[String]
  used_excerpts : Array[Bool]
  mut excerpt_chars_left : Int32
}

///|
/// Construct compiler state for one fact card.
fn DetCtx::make(facts : PageFacts, language : String) -> DetCtx {
  let used : Array[Bool] = []
  let mut i = 0
  while i < facts.excerpts.length() {
    used.push(false)
    i = i + 1
  }
  DetCtx::{
    facts,
    zh: det_is_zh(language),
    warnings: [],
    used_excerpts: used,
    excerpt_chars_left: DET_PAGE_EXCERPT_CHARS,
  }
}

///|
/// Localized text helper bound to the compiler language.
fn DetCtx::t(self : DetCtx, zh : String, en : String) -> String {
  if self.zh {
    zh
  } else {
    en
  }
}

///|
/// All unique evidence ids from the fact card's evidence coordinates.
fn det_all_evidence_ids(facts : PageFacts) -> Array[String] {
  let out : Array[String] = []
  let mut i = 0
  while i < facts.evidence_coords.length() {
    det_push_id(out, facts.evidence_coords[i].evidence_id)
    i = i + 1
  }
  out
}

///|
/// Whether `value` is one of `allowed`.
fn det_contains_str(allowed : Array[String], value : String) -> Bool {
  let mut i = 0
  while i < allowed.length() {
    if allowed[i] == value {
      return true
    }
    i = i + 1
  }
  false
}

///|
/// Append a localized "not detected" factual paragraph.
fn det_not_detected(
  ctx : DetCtx,
  out : Array[@document.Block],
  zh : String,
  en : String,
) -> Unit {
  det_paragraph(out, ctx.warnings, ctx.t(zh, en))
}

///|
/// Append a "truncated rows" count paragraph when a table was capped.
fn det_note_capped(
  ctx : DetCtx,
  out : Array[@document.Block],
  shown : Int32,
  total : Int32,
) -> Unit {
  if total > shown {
    det_paragraph(
      out,
      ctx.warnings,
      ctx.t(
        "仅列出前 " +
        shown.to_string() +
        " 项（共 " +
        total.to_string() +
        " 项）。",
        "Showing the first " +
        shown.to_string() +
        " of " +
        total.to_string() +
        " entries.",
      ),
    )
  }
}

///|
/// Append the file lookup table.
fn det_file_table(ctx : DetCtx, out : Array[@document.Block]) -> Unit {
  let files = ctx.facts.files
  if files.length() == 0 {
    det_not_detected(
      ctx, out, "未在页面证据中检测到文件级事实。", "No file-level facts detected in the page evidence.",
    )
    return
  }
  let headers = if ctx.zh {
    ["路径", "语言", "角色", "起始行", "结束行"]
  } else {
    ["Path", "Language", "Role", "Start Line", "End Line"]
  }
  let rows : Array[Array[String]] = []
  let ids : Array[String] = []
  let mut i = 0
  let limit = if files.length() < DET_MAX_TABLE_ROWS {
    files.length()
  } else {
    DET_MAX_TABLE_ROWS
  }
  while i < limit {
    let f = files[i]
    det_collect_ids(ids, f.evidence_ids)
    rows.push([
      det_cell(f.path, 200),
      det_cell(f.language, 40),
      det_cell(f.role, 40),
      if f.start_line > 0 {
        f.start_line.to_string()
      } else {
        ""
      },
      if f.end_line > 0 {
        f.end_line.to_string()
      } else {
        ""
      },
    ])
    i = i + 1
  }
  det_table(out, ctx.warnings, "file-table", headers, rows, ids)
  det_note_capped(ctx, out, limit, files.length())
}

///|
/// Append the symbol lookup table.
fn det_symbol_table(ctx : DetCtx, out : Array[@document.Block]) -> Unit {
  let symbols = ctx.facts.symbols
  if symbols.length() == 0 {
    if ctx.facts.unsupported_languages.length() > 0 {
      det_not_detected(
        ctx,
        out,
        "未在页面证据中解析到符号：以下语言缺少受支持的符号解析器（仅提供通用事实）：" +
        ctx.facts.unsupported_languages.join(", ") +
        "。",
        "No symbols parsed from the page evidence: unsupported symbol parser language(s) (generic facts only): " +
        ctx.facts.unsupported_languages.join(", ") +
        ".",
      )
    } else {
      det_not_detected(
        ctx, out, "未在页面证据中检测到符号声明。", "No symbol declarations detected in the page evidence.",
      )
    }
    return
  }
  let headers = if ctx.zh {
    ["名称", "类型", "容器", "起始行", "结束行"]
  } else {
    ["Name", "Kind", "Container", "Start Line", "End Line"]
  }
  let rows : Array[Array[String]] = []
  let ids : Array[String] = []
  let mut i = 0
  let limit = if symbols.length() < DET_MAX_TABLE_ROWS {
    symbols.length()
  } else {
    DET_MAX_TABLE_ROWS
  }
  while i < limit {
    let s = symbols[i]
    det_collect_ids(ids, s.evidence_ids)
    let container = match s.container {
      Some(c) => det_cell(c, 100)
      None => ""
    }
    rows.push([
      det_cell(s.name, 120),
      det_cell(s.kind, 40),
      container,
      s.start_line.to_string(),
      s.end_line.to_string(),
    ])
    i = i + 1
  }
  det_table(out, ctx.warnings, "symbol-table", headers, rows, ids)
  det_note_capped(ctx, out, limit, symbols.length())
}

///|
/// Append the signature lookup table.
fn det_signature_table(ctx : DetCtx, out : Array[@document.Block]) -> Unit {
  let headers = if ctx.zh {
    ["名称", "签名", "起始行"]
  } else {
    ["Name", "Signature", "Start Line"]
  }
  let rows : Array[Array[String]] = []
  let ids : Array[String] = []
  let mut count = 0
  let mut shown = 0
  let mut i = 0
  while i < ctx.facts.symbols.length() {
    let s = ctx.facts.symbols[i]
    if s.signature.length() > 0 {
      count = count + 1
      if shown < DET_MAX_TABLE_ROWS {
        det_collect_ids(ids, s.evidence_ids)
        rows.push([
          det_cell(s.name, 120),
          det_cell(s.signature, 200),
          s.start_line.to_string(),
        ])
        shown = shown + 1
      }
    }
    i = i + 1
  }
  if rows.length() == 0 {
    det_not_detected(
      ctx, out, "未在页面证据中检测到可提取的声明签名。", "No declaration signatures detected in the page evidence.",
    )
    return
  }
  det_table(out, ctx.warnings, "signature-table", headers, rows, ids)
  det_note_capped(ctx, out, shown, count)
}

///|
/// Append import/require reference edge table.
fn det_import_dependency_table(
  ctx : DetCtx,
  out : Array[@document.Block],
) -> Unit {
  let headers = if ctx.zh {
    ["来源文件", "说明符", "解析目标", "类型", "行号"]
  } else {
    ["From File", "Specifier", "Resolved Target", "Kind", "Line"]
  }
  let rows : Array[Array[String]] = []
  let ids : Array[String] = []
  let mut total = 0
  let mut i = 0
  while i < ctx.facts.dependencies.length() {
    let d = ctx.facts.dependencies[i]
    if d.kind != "package-edge" {
      total = total + 1
      if rows.length() < DET_MAX_TABLE_ROWS {
        det_collect_ids(ids, d.evidence_ids)
        rows.push([
          det_cell(d.from_path, 200),
          det_cell(d.specifier, 160),
          if d.to_path.length() > 0 {
            det_cell(d.to_path, 200)
          } else {
            ctx.t("未解析", "unresolved")
          },
          det_cell(d.kind, 30),
          if d.line > 0 {
            d.line.to_string()
          } else {
            ""
          },
        ])
      }
    }
    i = i + 1
  }
  if rows.length() == 0 {
    det_not_detected(
      ctx, out, "未在页面证据中检测到导入引用。", "No import references detected in the page evidence.",
    )
    return
  }
  det_table(out, ctx.warnings, "dependency-table", headers, rows, ids)
  det_note_capped(ctx, out, rows.length(), total)
}

///|
/// Append package dependency edge table.
fn det_package_dependency_table(
  ctx : DetCtx,
  out : Array[@document.Block],
) -> Unit {
  let headers = if ctx.zh {
    ["来源包", "目标包"]
  } else {
    ["From Package", "To Package"]
  }
  let rows : Array[Array[String]] = []
  let ids : Array[String] = []
  let mut total = 0
  let mut i = 0
  while i < ctx.facts.dependencies.length() {
    let d = ctx.facts.dependencies[i]
    if d.kind == "package-edge" {
      total = total + 1
      if rows.length() < DET_MAX_TABLE_ROWS {
        det_collect_ids(ids, d.evidence_ids)
        rows.push([
          det_cell(
            if d.from_package.length() > 0 {
              d.from_package
            } else {
              "."
            },
            200,
          ),
          det_cell(
            if d.to_package.length() > 0 {
              d.to_package
            } else {
              "."
            },
            200,
          ),
        ])
      }
    }
    i = i + 1
  }
  if rows.length() > 0 {
    det_table(out, ctx.warnings, "package-dependency-table", headers, rows, ids)
    det_note_capped(ctx, out, rows.length(), total)
  }
}

///|
/// Append a config key/value table filtered by mode (`all`, `default`,
/// `security`).
fn det_config_table(
  ctx : DetCtx,
  out : Array[@document.Block],
  mode : String,
) -> Unit {
  let headers = if mode == "default" {
    if ctx.zh {
      ["文件", "键", "默认值", "行号"]
    } else {
      ["File", "Key", "Default", "Line"]
    }
  } else if ctx.zh {
    ["文件", "键", "值", "行号"]
  } else {
    ["File", "Key", "Value", "Line"]
  }
  let rows : Array[Array[String]] = []
  let ids : Array[String] = []
  let mut total = 0
  let mut i = 0
  while i < ctx.facts.config_keys.length() {
    let c = ctx.facts.config_keys[i]
    let mut keep = true
    if mode == "default" {
      keep = c.is_default
    } else if mode == "security" {
      let lower = (c.key + " " + c.value).to_lower()
      keep = lower.contains("secret") ||
        lower.contains("token") ||
        lower.contains("password") ||
        lower.contains("redact") ||
        lower.contains("sensitive") ||
        lower.contains("trust") ||
        lower.contains("exclude") ||
        lower.contains("permission") ||
        lower.contains("security") ||
        lower.contains("credential") ||
        lower.contains("safe") ||
        lower.contains("auth") ||
        lower.contains("tls") ||
        lower.contains("proxy")
    }
    if keep {
      total = total + 1
      if rows.length() < DET_MAX_TABLE_ROWS {
        det_collect_ids(ids, c.evidence_ids)
        rows.push([
          det_cell(c.path, 200),
          det_cell(c.key, 100),
          det_cell(c.value, 160),
          if c.line > 0 {
            c.line.to_string()
          } else {
            ""
          },
        ])
      }
    }
    i = i + 1
  }
  if rows.length() == 0 {
    if mode == "default" {
      det_not_detected(
        ctx, out, "未在页面证据中检测到显式默认值。", "No explicit defaults detected in the page evidence.",
      )
    } else if mode == "security" {
      det_not_detected(
        ctx, out, "未在页面证据中检测到安全约束相关配置项。",
        "No security-constraint configuration detected in the page evidence.",
      )
    } else {
      det_not_detected(
        ctx, out, "未在页面证据中检测到配置键。", "No configuration keys detected in the page evidence.",
      )
    }
    return
  }
  det_table(out, ctx.warnings, "config-table-" + mode, headers, rows, ids)
  det_note_capped(ctx, out, rows.length(), total)
}

///|
/// Append the test inventory list.
fn det_test_list(ctx : DetCtx, out : Array[@document.Block]) -> Unit {
  let tests = ctx.facts.tests
  if tests.length() == 0 {
    det_not_detected(
      ctx, out, "未在页面证据中检测到测试清单。", "No test inventory detected in the page evidence.",
    )
    return
  }
  let items : Array[String] = []
  let ids : Array[String] = []
  let mut total = 0
  let mut i = 0
  while i < tests.length() {
    let t = tests[i]
    total = total + 1
    if items.length() < DET_MAX_TABLE_ROWS {
      det_collect_ids(ids, t.evidence_ids)
      let path = det_cell(t.path, 200)
      let name = det_cell(t.name, 160)
      let item = if name.length() > 0 {
        path +
        " · " +
        name +
        (if t.line > 0 { " · L" + t.line.to_string() } else { "" })
      } else if t.line > 0 {
        path + " · L" + t.line.to_string()
      } else {
        path
      }
      if item.length() > 0 {
        items.push(item)
      }
    }
    i = i + 1
  }
  if items.length() == 0 {
    det_not_detected(
      ctx, out, "未在页面证据中检测到测试清单。", "No test inventory detected in the page evidence.",
    )
    return
  }
  det_list(out, ctx.warnings, "test-list", false, items, ids)
  det_note_capped(ctx, out, items.length(), total)
}

///|
/// Append the coverage facts table.
fn det_coverage_table(ctx : DetCtx, out : Array[@document.Block]) -> Unit {
  let coverage = ctx.facts.coverage
  if coverage.length() == 0 {
    det_not_detected(
      ctx, out, "未在页面证据中检测到覆盖率数据。", "No coverage data detected in the page evidence.",
    )
    return
  }
  let headers = if ctx.zh { ["范围", "摘要"] } else { ["Scope", "Summary"] }
  let rows : Array[Array[String]] = []
  let ids : Array[String] = []
  let mut i = 0
  let limit = if coverage.length() < DET_MAX_TABLE_ROWS {
    coverage.length()
  } else {
    DET_MAX_TABLE_ROWS
  }
  while i < limit {
    let c = coverage[i]
    det_collect_ids(ids, c.evidence_ids)
    rows.push([det_cell(c.label, 200), det_cell(c.text, 200)])
    i = i + 1
  }
  det_table(out, ctx.warnings, "coverage-table", headers, rows, ids)
  det_note_capped(ctx, out, limit, coverage.length())
}

///|
/// Append entry point facts table.
fn det_entry_table(ctx : DetCtx, out : Array[@document.Block]) -> Unit {
  let entries = ctx.facts.entries
  if entries.length() == 0 {
    det_not_detected(
      ctx, out, "未在页面证据中检测到入口点。", "No entry points detected in the page evidence.",
    )
    return
  }
  let headers = if ctx.zh {
    ["入口类型", "路径", "包根"]
  } else {
    ["Entry Kind", "Path", "Package Root"]
  }
  let rows : Array[Array[String]] = []
  let ids : Array[String] = []
  let mut i = 0
  let limit = if entries.length() < DET_MAX_TABLE_ROWS {
    entries.length()
  } else {
    DET_MAX_TABLE_ROWS
  }
  while i < limit {
    let e = entries[i]
    det_collect_ids(ids, e.evidence_ids)
    rows.push([
      det_cell(e.kind, 40),
      det_cell(e.path, 200),
      det_cell(
        if e.package_root.length() > 0 {
          e.package_root
        } else {
          "."
        },
        200,
      ),
    ])
    i = i + 1
  }
  det_table(out, ctx.warnings, "entry-table", headers, rows, ids)
  det_note_capped(ctx, out, limit, entries.length())
}

///|
/// Append the evidence coordinate table (traceability of every cited source).
fn det_evidence_table(ctx : DetCtx, out : Array[@document.Block]) -> Unit {
  let coords = ctx.facts.evidence_coords
  if coords.length() == 0 {
    det_not_detected(
      ctx, out, "未在页面证据中检测到可用证据。", "No usable evidence detected for this page.",
    )
    return
  }
  let headers = if ctx.zh {
    ["路径", "起始行", "结束行"]
  } else {
    ["Path", "Start Line", "End Line"]
  }
  let rows : Array[Array[String]] = []
  let ids : Array[String] = []
  let mut i = 0
  let limit = if coords.length() < DET_MAX_TABLE_ROWS {
    coords.length()
  } else {
    DET_MAX_TABLE_ROWS
  }
  while i < limit {
    let c = coords[i]
    det_push_id(ids, c.evidence_id)
    rows.push([
      det_cell(c.path, 200),
      if c.start_line > 0 {
        c.start_line.to_string()
      } else {
        ""
      },
      if c.end_line > 0 {
        c.end_line.to_string()
      } else {
        ""
      },
    ])
    i = i + 1
  }
  det_table(out, ctx.warnings, "evidence-table", headers, rows, ids)
  det_note_capped(ctx, out, limit, coords.length())
}

///|
/// Remove leading Markdown list / blockquote / prompt markers from one line.
fn det_strip_command_prefix(raw : String) -> String {
  let mut line = raw.trim().to_owned()
  let mut changed = true
  while changed && line.length() > 0 {
    changed = false
    if line.has_prefix("- ") || line.has_prefix("* ") {
      line = line[2:line.length()].trim().to_owned()
      changed = true
    } else if line.has_prefix("$ ") {
      line = line[2:line.length()].trim().to_owned()
      changed = true
    } else if line.has_prefix("> ") {
      line = line[2:line.length()].trim().to_owned()
      changed = true
    } else if line.has_prefix("`") && line.has_suffix("`") && line.length() >= 2 {
      line = line[1:line.length() - 1].trim().to_owned()
      changed = true
    }
  }
  line
}

///|
/// Whether one evidence line starts with a command for the given scope
/// (`build`, `run`, `quick`).
fn det_line_is_command(line : String, scope : String) -> Bool {
  let lower = line.to_lower()
  let build_tokens = [
    "moon build", "npm run build", "npm build", "yarn build", "pnpm build", "cargo build",
    "go build", "cmake", "make ", "gradle", "mvn ", "dotnet build", "bun run build",
    "tsc",
  ]
  let run_tokens = [
    "moon run", "npm run", "npm start", "yarn start", "pnpm start", "cargo run",
    "go run", "python ", "pytest", "node ", "deno ", "bun ", "dotnet run", "make run",
  ]
  let test_tokens = [
    "moon test", "npm test", "cargo test", "go test", "pytest", "dotnet test",
  ]
  let tokens : Array[String] = []
  if scope == "build" {
    for t in build_tokens {
      tokens.push(t)
    }
  } else if scope == "run" {
    for t in run_tokens {
      tokens.push(t)
    }
  } else {
    for t in build_tokens {
      tokens.push(t)
    }
    for t in run_tokens {
      tokens.push(t)
    }
    for t in test_tokens {
      tokens.push(t)
    }
  }
  let mut i = 0
  while i < tokens.length() {
    if lower.has_prefix(tokens[i]) {
      return true
    }
    i = i + 1
  }
  false
}

///|
/// Append commands extracted from sanitized doc/manifest evidence lines.
fn det_command_list(
  ctx : DetCtx,
  out : Array[@document.Block],
  scope : String,
) -> Unit {
  let items : Array[String] = []
  let ids : Array[String] = []
  let mut i = 0
  while i < ctx.facts.excerpts.length() && items.length() < 8 {
    let ex = ctx.facts.excerpts[i]
    if ex.category == "doc" || ex.category == "manifest" {
      let lines = ex.text.split("\n").collect()
      let mut li = 0
      while li < lines.length() && items.length() < 8 {
        let raw = lines[li].to_owned()
        let line = det_strip_command_prefix(raw)
        if line.length() > 0 &&
          !line.has_prefix("#") &&
          !line.has_prefix("```") &&
          det_line_is_command(line, scope) {
          let item = det_cell(line, 160)
          if item.length() > 0 && !det_contains_str(items, item) {
            items.push(item)
            det_push_id(ids, ex.evidence_id)
          }
        }
        li = li + 1
      }
    }
    i = i + 1
  }
  if items.length() == 0 {
    let zh = if scope == "build" {
      "未在页面证据中检测到构建命令。"
    } else if scope == "run" {
      "未在页面证据中检测到运行命令。"
    } else {
      "未在页面证据中检测到构建或运行命令。"
    }
    let en = if scope == "build" {
      "No build commands detected in the page evidence."
    } else if scope == "run" {
      "No run commands detected in the page evidence."
    } else {
      "No build or run commands detected in the page evidence."
    }
    det_not_detected(ctx, out, zh, en)
    return
  }
  det_list(out, ctx.warnings, "command-list-" + scope, false, items, ids)
}

///|
/// Append security-related excerpt lines when no security config keys exist.
fn det_security_excerpt_list(
  ctx : DetCtx,
  out : Array[@document.Block],
) -> Unit {
  let items : Array[String] = []
  let ids : Array[String] = []
  let mut i = 0
  while i < ctx.facts.excerpts.length() && items.length() < 8 {
    let ex = ctx.facts.excerpts[i]
    let lines = ex.text.split("\n").collect()
    let mut li = 0
    while li < lines.length() && items.length() < 8 {
      let line = det_cell(lines[li].to_owned(), 160)
      let lower = line.to_lower()
      if line.length() > 0 &&
        !line.has_prefix("#") &&
        (
          lower.contains("secret") ||
          lower.contains("token") ||
          lower.contains("password") ||
          lower.contains("redact") ||
          lower.contains("sensitive") ||
          lower.contains("credential") ||
          lower.contains("security") ||
          lower.contains("trust")
        ) &&
        !det_contains_str(items, line) {
        items.push(line)
        det_push_id(ids, ex.evidence_id)
      }
      li = li + 1
    }
    i = i + 1
  }
  if items.length() > 0 {
    det_list(out, ctx.warnings, "security-list", false, items, ids)
  } else {
    det_not_detected(
      ctx, out, "未在页面证据中检测到安全约束相关内容。", "No security-constraint content detected in the page evidence.",
    )
  }
}

///|
/// Append sanitized evidence excerpts preferring `categories`; falls back to any
/// unused excerpt until `target_chars` or `max_items` is reached. Returns the
/// characters added.
fn det_add_excerpts(
  ctx : DetCtx,
  out : Array[@document.Block],
  categories : Array[String],
  max_items : Int32,
  target_chars : Int32,
) -> Int32 {
  let mut added = 0
  let mut chars = 0
  let mut pass = 0
  while pass < 2 &&
        added < max_items &&
        chars < target_chars &&
        ctx.excerpt_chars_left > 0 {
    let mut i = 0
    while i < ctx.facts.excerpts.length() &&
          added < max_items &&
          chars < target_chars &&
          ctx.excerpt_chars_left > 0 {
      if !ctx.used_excerpts[i] {
        let ex = ctx.facts.excerpts[i]
        let allowed = pass == 1 || det_contains_str(categories, ex.category)
        if allowed {
          let available = ctx.excerpt_chars_left
          if available >= 80 {
            let text = if ex.text.length() > available {
              det_truncate_chars(ex.text, available)
            } else {
              ex.text
            }
            let len = det_cell(text, FACT_EXCERPT_MAX_CHARS).length()
            if text.trim().length() > 0 && len > 0 {
              det_code(out, ctx.warnings, "excerpt", "text", text, [
                ex.evidence_id,
              ])
              ctx.used_excerpts[i] = true
              ctx.excerpt_chars_left = ctx.excerpt_chars_left - len
              added = added + 1
              chars = chars + len
            }
          }
        }
      }
      i = i + 1
    }
    pass = pass + 1
  }
  chars
}

///|
/// Build a grounded file-level diagram from the fact card's file facts.
fn det_file_diagram(facts : PageFacts) -> (String, Array[String])? {
  let paths : Array[String] = []
  let ids : Array[String] = []
  let mut i = 0
  while i < facts.files.length() && paths.length() < 12 {
    let f = facts.files[i]
    paths.push(f.path)
    let mut j = 0
    while j < f.evidence_ids.length() && ids.length() < 16 {
      det_push_id(ids, f.evidence_ids[j])
      j = j + 1
    }
    i = i + 1
  }
  if paths.length() == 0 || ids.length() == 0 {
    return None
  }
  let source = @graph.package_file_diagram(facts.package_root, paths, 12)
  match @document.parse_mermaid(source) {
    Ok(_) => Some((source, ids))
    Err(_) => None
  }
}

///|
/// Build the grounded Mermaid diagram for the page kind from fact data only.
/// Returns `(source, evidence_ids)` or `None` when no grounded diagram exists.
fn det_diagram_for(facts : PageFacts) -> (String, Array[String])? {
  match facts.doc_kind {
    @document.DocKind::Architecture => {
      let nodes : Array[String] = []
      let edges : Array[(String, String)] = []
      let ids : Array[String] = []
      let mut i = 0
      while i < facts.dependencies.length() && edges.length() < 20 {
        let d = facts.dependencies[i]
        if d.kind == "package-edge" {
          let from = if d.from_package.length() > 0 {
            d.from_package
          } else {
            "."
          }
          let to = if d.to_package.length() > 0 { d.to_package } else { "." }
          let mut seen = false
          let mut e = 0
          while e < edges.length() {
            if edges[e].0 == from && edges[e].1 == to {
              seen = true
              break
            }
            e = e + 1
          }
          if !seen {
            let mut n0 = 0
            while n0 < nodes.length() {
              if nodes[n0] == from {
                break
              }
              n0 = n0 + 1
            }
            if n0 >= nodes.length() {
              nodes.push(from)
            }
            let mut n1 = 0
            while n1 < nodes.length() {
              if nodes[n1] == to {
                break
              }
              n1 = n1 + 1
            }
            if n1 >= nodes.length() {
              nodes.push(to)
            }
            edges.push((from, to))
            det_collect_ids(ids, d.evidence_ids)
          }
        }
        i = i + 1
      }
      if edges.length() > 0 && ids.length() > 0 {
        let source = @graph.package_edge_diagram(nodes, edges)
        match @document.parse_mermaid(source) {
          Ok(_) => {
            let trimmed : Array[String] = []
            let mut k = 0
            while k < ids.length() && trimmed.length() < 16 {
              trimmed.push(ids[k])
              k = k + 1
            }
            return Some((source, trimmed))
          }
          Err(_) => ()
        }
      }
      det_file_diagram(facts)
    }
    @document.DocKind::Module | @document.DocKind::Flow =>
      det_file_diagram(facts)
    _ => None
  }
}

///|
/// Preamble structural note (never counted in the contract body).
fn det_preamble(ctx : DetCtx) -> String {
  let facts = ctx.facts
  let mut text = ctx.t(
    "本页由确定性块编译器基于页面证据生成，不含模型叙述性断言；以下事实、表格、图表与摘录均绑定页面证据白名单中的 evidence_id。",
    "This page is generated by the deterministic block compiler from the page evidence; it contains no model-authored narrative claims. Every fact, table, diagram and excerpt below is bound to evidence_id values from the page evidence whitelist.",
  )
  text = text +
    ctx.t(
      " 证据项 " +
      facts.evidence_coords.length().to_string() +
      " 条，来源文件 " +
      facts.files.length().to_string() +
      " 个，符号 " +
      facts.symbols.length().to_string() +
      " 个，依赖 " +
      facts.dependencies.length().to_string() +
      " 条。",
      " Evidence items: " +
      facts.evidence_coords.length().to_string() +
      ", source files: " +
      facts.files.length().to_string() +
      ", symbols: " +
      facts.symbols.length().to_string() +
      ", dependencies: " +
      facts.dependencies.length().to_string() +
      ".",
    )
  if facts.unsupported_languages.length() > 0 {
    text = text +
      ctx.t(
        " 符号解析能力缺失：" +
        facts.unsupported_languages.join(", ") +
        "；这些语言仅提供通用事实，不产出符号。",
        " Symbol parser capability missing for: " +
        facts.unsupported_languages.join(", ") +
        "; only generic facts are produced for these languages, with no symbols.",
      )
  }
  if facts.dropped_sensitive_items > 0 {
    text = text +
      ctx.t(
        " 已丢弃 " +
        facts.dropped_sensitive_items.to_string() +
        " 条敏感证据项。",
        " Dropped " +
        facts.dropped_sensitive_items.to_string() +
        " sensitive evidence item(s).",
      )
  }
  text
}

///|
/// Append the package summary table (when a package fact exists).
fn det_package_table(ctx : DetCtx, out : Array[@document.Block]) -> Unit {
  match ctx.facts.package_fact {
    None => ()
    Some(pkg) => {
      if pkg.evidence_ids.length() == 0 {
        return
      }
      let headers = if ctx.zh { ["字段", "值"] } else { ["Field", "Value"] }
      let rows : Array[Array[String]] = []
      rows.push([
        ctx.t("包根", "Package Root"),
        det_cell(if pkg.root.length() > 0 { pkg.root } else { "." }, 200),
      ])
      rows.push([ctx.t("角色", "Role"), det_cell(pkg.role, 60)])
      rows.push([ctx.t("类型", "Kind"), det_cell(pkg.kind, 60)])
      match pkg.manifest_path {
        Some(p) =>
          rows.push([ctx.t("清单文件", "Manifest"), det_cell(p, 200)])
        None => ()
      }
      match pkg.manifest_kind {
        Some(k) =>
          rows.push([ctx.t("清单类型", "Manifest Type"), det_cell(k, 60)])
        None => ()
      }
      match pkg.entry_path {
        Some(p) => {
          let label = match pkg.entry_kind {
            Some(k) => det_cell(p + " (" + k + ")", 220)
            None => det_cell(p, 220)
          }
          rows.push([ctx.t("入口", "Entry"), label])
        }
        None => ()
      }
      rows.push([
        ctx.t("证据项", "Evidence Items"),
        pkg.evidence_ids.length().to_string(),
      ])
      det_table(
        out,
        ctx.warnings,
        "package-table",
        headers,
        rows,
        pkg.evidence_ids,
      )
    }
  }
}

///|
/// Build one deterministic section (by canonical section index) for `Module`.
fn det_module_section(
  ctx : DetCtx,
  out : Array[@document.Block],
  index : Int32,
) -> Unit {
  match index {
    0 => {
      match det_diagram_for(ctx.facts) {
        Some((source, ids)) =>
          det_mermaid(out, ctx.warnings, "module-diagram", source, ids)
        None => ()
      }
      det_package_table(ctx, out)
      let _ = det_add_excerpts(ctx, out, ["doc", "manifest"], 2, 1600)
    }
    1 => {
      det_file_table(ctx, out)
      det_symbol_table(ctx, out)
      det_signature_table(ctx, out)
      let _ = det_add_excerpts(ctx, out, ["code"], 2, 1800)
    }
    2 => {
      let ids : Array[String] = []
      let mut i = 0
      while i < ctx.facts.dependencies.length() {
        det_collect_ids(ids, ctx.facts.dependencies[i].evidence_ids)
        i = i + 1
      }
      if ids.length() > 0 {
        det_package_dependency_table(ctx, out)
        det_import_dependency_table(ctx, out)
      } else {
        det_not_detected(
          ctx, out, "未在页面证据中检测到依赖关系。", "No dependency relationships detected in the page evidence.",
        )
      }
      let _ = det_add_excerpts(ctx, out, ["manifest", "doc"], 1, 900)
    }
    3 => {
      det_entry_table(ctx, out)
      let _ = det_add_excerpts(ctx, out, ["code", "doc"], 2, 1600)
    }
    4 => {
      det_test_list(ctx, out)
      let _ = det_add_excerpts(ctx, out, ["code", "test"], 2, 1600)
    }
    _ => {
      det_config_table(ctx, out, "all")
      det_evidence_table(ctx, out)
      det_citation(out, ctx.warnings, det_all_evidence_ids(ctx.facts))
      let _ = det_add_excerpts(ctx, out, ["doc", "test", "config"], 2, 1600)
    }
  }
}

///|
/// Build one deterministic section for `Architecture`.
fn det_architecture_section(
  ctx : DetCtx,
  out : Array[@document.Block],
  index : Int32,
) -> Unit {
  match index {
    0 => {
      match det_diagram_for(ctx.facts) {
        Some((source, ids)) =>
          det_mermaid(out, ctx.warnings, "architecture-diagram", source, ids)
        None => ()
      }
      det_package_table(ctx, out)
      det_file_table(ctx, out)
      let _ = det_add_excerpts(ctx, out, ["doc", "manifest"], 3, 3000)
    }
    1 => {
      det_file_table(ctx, out)
      det_coverage_table(ctx, out)
      let _ = det_add_excerpts(ctx, out, ["manifest", "doc", "code"], 2, 2000)
    }
    2 => {
      let ids : Array[String] = []
      let mut i = 0
      while i < ctx.facts.dependencies.length() {
        det_collect_ids(ids, ctx.facts.dependencies[i].evidence_ids)
        i = i + 1
      }
      if ids.length() > 0 {
        det_package_dependency_table(ctx, out)
        det_import_dependency_table(ctx, out)
      } else {
        det_not_detected(
          ctx, out, "未在页面证据中检测到依赖关系。", "No dependency relationships detected in the page evidence.",
        )
      }
      let _ = det_add_excerpts(
        ctx,
        out,
        ["manifest", "config", "code"],
        2,
        2000,
      )
    }
    _ => {
      det_entry_table(ctx, out)
      det_test_list(ctx, out)
      det_evidence_table(ctx, out)
      det_citation(out, ctx.warnings, det_all_evidence_ids(ctx.facts))
      let _ = det_add_excerpts(ctx, out, ["code", "doc", "test"], 4, 3500)
    }
  }
}

///|
/// Build one deterministic section for `Overview`.
fn det_overview_section(
  ctx : DetCtx,
  out : Array[@document.Block],
  index : Int32,
) -> Unit {
  match index {
    0 => {
      det_package_table(ctx, out)
      det_file_table(ctx, out)
      let _ = det_add_excerpts(ctx, out, ["doc", "manifest"], 2, 2400)
    }
    1 => {
      det_symbol_table(ctx, out)
      det_package_dependency_table(ctx, out)
      let _ = det_add_excerpts(ctx, out, ["code", "manifest"], 2, 1600)
    }
    _ => {
      det_command_list(ctx, out, "quick")
      det_entry_table(ctx, out)
      det_test_list(ctx, out)
      det_evidence_table(ctx, out)
      det_citation(out, ctx.warnings, det_all_evidence_ids(ctx.facts))
      let _ = det_add_excerpts(ctx, out, ["doc", "config"], 3, 3000)
    }
  }
}

///|
/// Build one deterministic section for `Flow`.
fn det_flow_section(
  ctx : DetCtx,
  out : Array[@document.Block],
  index : Int32,
) -> Unit {
  match index {
    0 => {
      match det_diagram_for(ctx.facts) {
        Some((source, ids)) =>
          det_mermaid(out, ctx.warnings, "flow-diagram", source, ids)
        None => ()
      }
      det_entry_table(ctx, out)
      let _ = det_add_excerpts(ctx, out, ["doc", "manifest"], 2, 1800)
    }
    1 => {
      det_file_table(ctx, out)
      det_import_dependency_table(ctx, out)
      let _ = det_add_excerpts(ctx, out, ["code", "manifest"], 2, 1500)
    }
    _ => {
      let items : Array[String] = []
      let ids : Array[String] = []
      let mut i = 0
      while i < ctx.facts.entries.length() && items.length() < 30 {
        let e = ctx.facts.entries[i]
        det_collect_ids(ids, e.evidence_ids)
        items.push(
          ctx.t("入口：", "Entry: ") +
          det_cell(e.kind, 30) +
          " " +
          det_cell(e.path, 200),
        )
        i = i + 1
      }
      let mut fi = 0
      while fi < ctx.facts.files.length() && items.length() < 30 {
        let f = ctx.facts.files[fi]
        det_collect_ids(ids, f.evidence_ids)
        items.push(
          ctx.t("文件：", "File: ") +
          det_cell(f.path, 200) +
          " (" +
          det_cell(f.language, 40) +
          ", " +
          det_cell(f.role, 40) +
          ")",
        )
        fi = fi + 1
      }
      if items.length() > 0 {
        det_list(out, ctx.warnings, "flow-steps", true, items, ids)
      } else {
        det_not_detected(
          ctx, out, "未在页面证据中检测到可枚举的执行步骤。",
          "No enumerable execution steps detected in the page evidence.",
        )
      }
      det_evidence_table(ctx, out)
      det_citation(out, ctx.warnings, det_all_evidence_ids(ctx.facts))
      let _ = det_add_excerpts(ctx, out, ["code", "doc"], 2, 1500)
    }
  }
}

///|
/// Build one deterministic section for `Config`.
fn det_config_section(
  ctx : DetCtx,
  out : Array[@document.Block],
  index : Int32,
) -> Unit {
  match index {
    0 => {
      det_config_table(ctx, out, "all")
      let _ = det_add_excerpts(ctx, out, ["config", "manifest"], 2, 2000)
    }
    1 => {
      det_config_table(ctx, out, "default")
      let _ = det_add_excerpts(ctx, out, ["config", "manifest"], 1, 1000)
    }
    _ => {
      let mut has_security = false
      let mut i = 0
      while i < ctx.facts.config_keys.length() {
        let c = ctx.facts.config_keys[i]
        let lower = (c.key + " " + c.value).to_lower()
        if lower.contains("secret") ||
          lower.contains("token") ||
          lower.contains("password") ||
          lower.contains("redact") ||
          lower.contains("sensitive") ||
          lower.contains("trust") ||
          lower.contains("exclude") ||
          lower.contains("permission") ||
          lower.contains("security") ||
          lower.contains("credential") ||
          lower.contains("safe") ||
          lower.contains("auth") ||
          lower.contains("tls") ||
          lower.contains("proxy") {
          has_security = true
          break
        }
        i = i + 1
      }
      if has_security {
        det_config_table(ctx, out, "security")
      }
      det_security_excerpt_list(ctx, out)
      det_evidence_table(ctx, out)
      det_citation(out, ctx.warnings, det_all_evidence_ids(ctx.facts))
      let _ = det_add_excerpts(ctx, out, ["doc", "config"], 2, 1800)
    }
  }
}

///|
/// Build one deterministic section for `Ops`.
fn det_ops_section(
  ctx : DetCtx,
  out : Array[@document.Block],
  index : Int32,
) -> Unit {
  match index {
    0 => {
      det_command_list(ctx, out, "build")
      det_entry_table(ctx, out)
      let _ = det_add_excerpts(ctx, out, ["manifest", "doc"], 2, 1800)
    }
    1 => {
      det_command_list(ctx, out, "run")
      let _ = det_add_excerpts(ctx, out, ["doc", "manifest"], 2, 1800)
    }
    _ => {
      det_test_list(ctx, out)
      det_config_table(ctx, out, "all")
      det_evidence_table(ctx, out)
      det_citation(out, ctx.warnings, det_all_evidence_ids(ctx.facts))
      let _ = det_add_excerpts(ctx, out, ["doc", "test", "config"], 2, 1800)
    }
  }
}

///|
/// Build one deterministic section for `Index`.
fn det_index_section(
  ctx : DetCtx,
  out : Array[@document.Block],
  index : Int32,
) -> Unit {
  match index {
    0 => {
      det_package_table(ctx, out)
      det_file_table(ctx, out)
      det_entry_table(ctx, out)
      det_evidence_table(ctx, out)
      det_citation(out, ctx.warnings, det_all_evidence_ids(ctx.facts))
      let _ = det_add_excerpts(ctx, out, ["manifest", "doc"], 1, 1000)
    }
    _ => ()
  }
}

///|
/// Deterministic localized title for the page.
fn det_title(ctx : DetCtx) -> String {
  let root = if ctx.facts.package_root.length() > 0 {
    ctx.facts.package_root
  } else {
    "."
  }
  let kind_label = match ctx.facts.doc_kind {
    @document.DocKind::Module => ctx.t("模块说明", "Module Guide")
    @document.DocKind::Architecture =>
      ctx.t("架构说明", "Architecture Guide")
    @document.DocKind::Overview => ctx.t("项目概览", "Project Overview")
    @document.DocKind::Flow => ctx.t("流程说明", "Flow Guide")
    @document.DocKind::Config =>
      ctx.t("配置参考", "Configuration Reference")
    @document.DocKind::Ops => ctx.t("运维指南", "Operations Guide")
    @document.DocKind::Index => ctx.t("目录索引", "Directory Index")
    _ => ctx.facts.doc_kind.to_string()
  }
  root + " " + kind_label
}

///|
/// Compile one deterministic page from its fact card for the converged
/// DocKinds. Returns an error only for unsupported DocKinds (the remaining
/// kinds intentionally stay on the existing `llm` path) or an invalid planned
/// page id.
pub fn compile_deterministic_page(
  input : DeterministicInput,
) -> Result[DeterministicPage, String] {
  let facts = input.facts
  if !deterministic_compiler_supports(facts.doc_kind) {
    return Err("unsupported-doc-kind:" + facts.doc_kind.to_string())
  }
  let ctx = DetCtx::make(facts, input.language)
  let out : Array[@document.Block] = []
  det_heading(out, ctx.warnings, 1, det_title(ctx))
  out.push(@document.Block::Toc)
  det_paragraph(out, ctx.warnings, det_preamble(ctx))
  let required = facts.doc_kind.required_sections_for_language(input.language)
  let canonical = facts.doc_kind.required_sections()
  let mut index = 0
  while index < canonical.length() {
    let title = if index < required.length() {
      required[index]
    } else {
      canonical[index]
    }
    det_heading(out, ctx.warnings, 2, title)
    match facts.doc_kind {
      @document.DocKind::Module => det_module_section(ctx, out, index)
      @document.DocKind::Architecture =>
        det_architecture_section(ctx, out, index)
      @document.DocKind::Overview => det_overview_section(ctx, out, index)
      @document.DocKind::Flow => det_flow_section(ctx, out, index)
      @document.DocKind::Config => det_config_section(ctx, out, index)
      @document.DocKind::Ops => det_ops_section(ctx, out, index)
      @document.DocKind::Index => det_index_section(ctx, out, index)
      _ => ()
    }
    index = index + 1
  }
  match
    @document.PageIr::from_blocks(
      facts.page_id,
      @document.Confidence::High,
      out,
    ) {
    Ok(ir) => Ok(DeterministicPage::{ ir, facts, warnings: ctx.warnings, })
    Err(e) => Err(det_doc_err("page", e))
  }
}
