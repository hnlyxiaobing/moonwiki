// L3 validation gate CLI tests: --strict parse/exit behavior and a positive
// strict run over a freshly generated PageJson wiki. Offline only.

///|
fn vl3_bytes(text : String) -> Array[Byte] {
  @encoding/utf8.encode(text).to_array()
}

///|
fn vl3_git() -> @spi.FakeGitAccess {
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "README.md",
      content: vl3_bytes("# Demo\n\nOffline strict validation fixture.\n"),
    },
    @spi.FakeFile::{
      path: "a.mbt",
      content: vl3_bytes("///|\npub fn a() -> Int { 1 }\n"),
    },
    @spi.FakeFile::{
      path: "b.mbt",
      content: vl3_bytes("///|\npub fn b() -> Int { 2 }\n"),
    },
    @spi.FakeFile::{
      path: "c.mbt",
      content: vl3_bytes("///|\npub fn c() -> Int { 3 }\n"),
    },
    @spi.FakeFile::{
      path: "d.mbt",
      content: vl3_bytes("///|\npub fn d() -> Int { 4 }\n"),
    },
    @spi.FakeFile::{
      path: "e.mbt",
      content: vl3_bytes("///|\npub fn e() -> Int { 5 }\n"),
    },
    @spi.FakeFile::{
      path: "f.mbt",
      content: vl3_bytes("///|\npub fn f() -> Int { 6 }\n"),
    },
  ]
  ac_must_spi(@spi.FakeGitAccess::make(files, None, None), "vl3 git")
}

///|
fn vl3_caps() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 100000,
    max_output_tokens: 10000,
    context_window: 100000,
    supports_tools: true,
    supports_structured_output: false,
  }
}

///|
fn vl3_evidence_bindings(user : String) -> Array[(String, String)] {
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
fn vl3_page_id(user : String) -> String {
  let prefix = "Generate the wiki page for package: "
  for raw in user.split("\n") {
    let line = raw.to_owned()
    if line.has_prefix(prefix) {
      let root = line[prefix.length():line.length()].to_owned()
      if root.length() == 0 {
        return "overview"
      }
      return root
    }
  }
  "overview"
}

///|
fn vl3_contract_padding() -> String {
  let mut out = ""
  let mut i = 0
  while i < 9000 {
    out = out + "x"
    i = i + 1
  }
  out
}

///|
/// Per-section filler so every required heading carries enough body text for
/// the largest kind minimum after templating.
fn vl3_section_padding() -> String {
  let mut out = ""
  let mut i = 0
  while i < 2200 {
    out = out + "x"
    i = i + 1
  }
  out
}

///|
/// Every required section of every DocKind, so a generated fixture page is
/// complete (no renderer placeholder paragraphs) whichever kind its output
/// path maps to.
fn vl3_all_required_sections() -> Array[String] {
  [
    "项目概览", "核心组件", "快速开始", "架构概览", "组件边界",
    "依赖方向", "关键流程", "定位与职责", "组成模块", "依赖关系",
    "文件与符号", "依赖与被依赖", "常见改动点", "排障", "流程概述",
    "参与组件", "执行步骤", "接口概览", "公开类型", "公开函数",
    "配置项", "默认值", "安全约束", "构建", "运行", "测试分层",
    "运行方式", "质量门禁", "术语表", "常见问题", "覆盖率概览",
    "未覆盖文件", "目录",
  ]
}

///|
fn vl3_json_page(user : String) -> String {
  let bindings = vl3_evidence_bindings(user)
  let mut blocks = "{\"type\":\"heading\",\"level\":1,\"text\":\"Overview\"}"
  for section in vl3_all_required_sections() {
    blocks = blocks +
      ",{\"type\":\"heading\",\"level\":2,\"text\":\"" +
      section +
      "\"}" +
      ",{\"type\":\"paragraph\",\"text\":\"" +
      vl3_section_padding() +
      "\"}"
  }
  let mut cited = 0
  for pair in bindings {
    if cited >= 5 {
      break
    }
    blocks = blocks +
      ",{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"Cited source " +
      cited.to_string() +
      ".\",\"evidence_ids\":[\"" +
      pair.0 +
      "\"]}"
    cited = cited + 1
  }
  "{\"schema_version\":1,\"page_id\":\"" +
  vl3_page_id(user) +
  "\",\"confidence\":\"high\",\"blocks\":[" +
  blocks +
  "]}"
}

///|
/// A page that cites five sources and is long enough but fills none of the
/// required sections, so the renderer injects placeholder paragraphs.
fn vl3_placeholder_page(user : String) -> String {
  let bindings = vl3_evidence_bindings(user)
  let mut blocks = "{\"type\":\"heading\",\"level\":1,\"text\":\"Overview\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"项目概览\"}," +
    "{\"type\":\"paragraph\",\"text\":\"Strict validation fixture body. " +
    vl3_contract_padding() +
    "\"}"
  let mut cited = 0
  for pair in bindings {
    if cited >= 5 {
      break
    }
    blocks = blocks +
      ",{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"Cited source " +
      cited.to_string() +
      ".\",\"evidence_ids\":[\"" +
      pair.0 +
      "\"]}"
    cited = cited + 1
  }
  "{\"schema_version\":1,\"page_id\":\"" +
  vl3_page_id(user) +
  "\",\"confidence\":\"high\",\"blocks\":[" +
  blocks +
  "]}"
}

///|
struct Vl3JsonModel {
  caps : @spi.ModelCapabilities
}

///|
impl @spi.ModelProvider for Vl3JsonModel with fn capabilities(
  self : Vl3JsonModel,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for Vl3JsonModel with fn[T : @spi.CancellationToken] complete(
  self : Vl3JsonModel,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  let _ = self.caps
  let user = if request.messages().length() >= 2 {
    request.messages()[1].content()
  } else {
    ""
  }
  let usage = match @spi.Usage::make(100, 50, 150) {
    Ok(u) => u
    Err(e) => return Err(e)
  }
  Ok(
    @spi.ModelResponse::make(
      vl3_json_page(user),
      @spi.FinishReason::Stop,
      usage,
      false,
    ),
  )
}

///|
/// Offline provider whose pages are valid PageIr but leave every required
/// section unfilled, so the renderer emits placeholder paragraphs.
struct Vl3PlaceholderModel {
  caps : @spi.ModelCapabilities
}

///|
impl @spi.ModelProvider for Vl3PlaceholderModel with fn capabilities(
  self : Vl3PlaceholderModel,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for Vl3PlaceholderModel with fn[
  T : @spi.CancellationToken,
] complete(self : Vl3PlaceholderModel, request : @spi.ModelRequest, cancel : T) -> Result[
  @spi.ModelResponse,
  @spi.SpiError,
] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  let _ = self.caps
  let user = if request.messages().length() >= 2 {
    request.messages()[1].content()
  } else {
    ""
  }
  let usage = match @spi.Usage::make(100, 50, 150) {
    Ok(u) => u
    Err(e) => return Err(e)
  }
  Ok(
    @spi.ModelResponse::make(
      vl3_placeholder_page(user),
      @spi.FinishReason::Stop,
      usage,
      false,
    ),
  )
}

///|
fn vl3_session() -> @session.Session[
  @spi.FakeGitAccess,
  Vl3JsonModel,
  @spi.RecordingEmbeddingProvider,
] {
  let embedding = @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), [])
  @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    vl3_git(),
    Vl3JsonModel::{ caps: vl3_caps(), },
    embedding,
  )
}

///|
const VL3_CANONICAL_FRONTMATTER : String = "---\n" +
  "title: \"Page\"\n" +
  "slug: \"overview\"\n" +
  "order: 1\n" +
  "generated_at: \"2026-01-01T00:00:00Z\"\n" +
  "commit: \"local\"\n" +
  "model: \"model-x\"\n" +
  "language: \"en\"\n" +
  "confidence: \"high\"\n" +
  "sources: []\n" +
  "---\n"

///|
test "validate parses --strict and keeps it off by default" {
  let strict = ac_validate_flags(["mw", "validate", ".", "--strict"])
  assert_true(strict.strict, msg="--strict parsed")
  let normal = ac_validate_flags(["mw", "validate", "."])
  assert_true(!normal.strict, msg="strict defaults to false")
}

///|
test "validate --strict fails on missing frontmatter and unverified pages" {
  let session = ac_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push(("wiki/good.md", "# Good\n\nAll good here.\n"))
  let (io, _out, _err) = @cli.capturing_stdio()
  let normal = @cli.run_validate_fake(
    ac_validate_flags(["mw", "validate", ".", "--out", "wiki"]),
    fs,
    session,
    io,
  )
  assert_true(
    @cli.exit_code_of(normal) == 0,
    msg="normal validate still accepts no frontmatter / unverified",
  )
  let (io2, out2, err2) = @cli.capturing_stdio()
  let strict = @cli.run_validate_fake(
    ac_validate_flags(["mw", "validate", ".", "--out", "wiki", "--strict"]),
    fs,
    session,
    io2,
  )
  assert_true(
    @cli.exit_code_of(strict) == 6,
    msg="strict failure maps to exit 6, got " +
      @cli.exit_code_of(strict).to_string() +
      " err=" +
      ac_dump(err2),
  )
  assert_true(
    ac_lines_contain(err2, "frontmatter block is missing"),
    msg="missing frontmatter is reported: " + ac_dump(err2),
  )
  assert_true(
    ac_lines_contain(err2, "validation is unverified"),
    msg="unverified page fails strict mode: " + ac_dump(err2),
  )
  assert_true(ac_lines_contain(out2, "error_pages: 1"), msg=ac_dump(out2))
  assert_true(ac_lines_contain(out2, "is_ok: false"), msg=ac_dump(out2))
  session.close()
}

///|
test "validate --strict accepts canonical frontmatter shape but fails unverified" {
  let session = ac_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push(
    ("wiki/page.md", VL3_CANONICAL_FRONTMATTER + "\n# Page\n\nBody text.\n"),
  )
  let (io, _out, _err) = @cli.capturing_stdio()
  let normal = @cli.run_validate_fake(
    ac_validate_flags(["mw", "validate", ".", "--out", "wiki"]),
    fs,
    session,
    io,
  )
  assert_true(@cli.exit_code_of(normal) == 0, msg="normal mode passes")
  let (io2, out2, err2) = @cli.capturing_stdio()
  let strict = @cli.run_validate_fake(
    ac_validate_flags(["mw", "validate", ".", "--out", "wiki", "--strict"]),
    fs,
    session,
    io2,
  )
  assert_true(
    @cli.exit_code_of(strict) == 6,
    msg="strict unverified fails exit 6, err=" + ac_dump(err2),
  )
  assert_true(
    ac_lines_contain(err2, "strict: validation is unverified"),
    msg="unverified is explicit: " + ac_dump(err2),
  )
  assert_true(
    !ac_lines_contain(err2, "frontmatter: page.md"),
    msg="canonical frontmatter passed shape validation: " + ac_dump(err2),
  )
  assert_true(ac_lines_contain(out2, "error_pages: 1"), msg=ac_dump(out2))
  session.close()
}

///|
test "validate --strict passes a generated PageJson wiki" {
  let session = vl3_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let gen_flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
  ])
  let gen = @cli.run_generate_persist_fake(gen_flags, session, fs, io)
  assert_true(
    @cli.exit_code_of(gen) == 0,
    msg="generate exit 0, got " +
      @cli.exit_code_of(gen).to_string() +
      " err=" +
      ac_dump(err),
  )
  assert_true(
    ac_find(files, "wiki/SUMMARY.md") is Some(_),
    msg="navigation artifact present (skipped by strict page checks)",
  )
  let (io2, out2, err2) = @cli.capturing_stdio()
  let strict = @cli.run_validate_fake(
    ac_validate_flags(["mw", "validate", ".", "--out", "wiki", "--strict"]),
    fs,
    session,
    io2,
  )
  assert_true(
    @cli.exit_code_of(strict) == 0,
    msg="strict generated wiki passes, got exit " +
      @cli.exit_code_of(strict).to_string() +
      " out=" +
      ac_dump(out2) +
      " err=" +
      ac_dump(err2),
  )
  assert_true(!ac_lines_contain(err2, "error:"), msg=ac_dump(err2))
  assert_true(ac_lines_contain(out2, "is_ok: true"), msg=ac_dump(out2))
  assert_true(ac_lines_contain(out2, "error_pages: 0"), msg=ac_dump(out2))
  session.close()
}

///|
test "validate --strict reports page contract failures with exit 6" {
  let session = vl3_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push(
    (
      "wiki/modules/p/p.md",
      VL3_CANONICAL_FRONTMATTER + "\n# P\n\nshort body.\n",
    ),
  )
  files.push(
    (
      ".moonwiki/ir/modules/p/p.json", "{\"schema_version\":1,\"page_id\":\"overview\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"heading\",\"level\":1,\"text\":\"P\"},{\"type\":\"paragraph\",\"text\":\"short\"}]}",
    ),
  )
  let (io, out, err) = @cli.capturing_stdio()
  let strict = @cli.run_validate_fake(
    ac_validate_flags(["mw", "validate", ".", "--out", "wiki", "--strict"]),
    fs,
    session,
    io,
  )
  assert_true(
    @cli.exit_code_of(strict) == 6,
    msg="contract failure maps to exit 6, got " +
      @cli.exit_code_of(strict).to_string() +
      " err=" +
      ac_dump(err),
  )
  assert_true(
    ac_lines_contain(err, "error: contract:"),
    msg="contract failure is reported explicitly: " + ac_dump(err),
  )
  assert_true(
    ac_lines_contain(err, "missing required section"),
    msg="missing module sections are named: " + ac_dump(err),
  )
  assert_true(ac_lines_contain(out, "is_ok: false"), msg=ac_dump(out))
  assert_true(ac_lines_contain(out, "error_pages: 1"), msg=ac_dump(out))
  session.close()
}

///|
/// Replace the body of one H2 section with a renderer placeholder paragraph so
/// `validate --strict` sees a shell page (ADR-012 §D).
fn vl3_shellify(markdown : String, section : String) -> String {
  let marker = "\n## " + section + "\n"
  match markdown.find(marker) {
    None => markdown
    Some(pos) => {
      let body_start = pos + marker.length()
      let rest = markdown[body_start:]
      let replacement = "\n待补充：" + section + "。\n"
      match rest.find("\n## ") {
        None => markdown[:body_start].to_owned() + replacement
        Some(next) =>
          markdown[:body_start].to_owned() +
          replacement +
          rest[next:].to_owned()
      }
    }
  }
}

///|
/// Replace one section's paragraph text inside a PageIr JSON sidecar with a
/// renderer placeholder, keeping headings, claims and citations intact.
fn vl3_shellify_ir(ir_json : String, section : String) -> String {
  let heading = "\"level\":2,\"text\":\"" + section + "\""
  match ir_json.find(heading) {
    None => ir_json
    Some(pos) => {
      let after = pos + heading.length()
      let rest = ir_json[after:]
      let paragraph_marker = "\"type\":\"paragraph\",\"text\":\""
      match rest.find(paragraph_marker) {
        None => ir_json
        Some(p) => {
          let start = after + p + paragraph_marker.length()
          let tail = ir_json[start:]
          match tail.find("\"") {
            None => ir_json
            Some(end) =>
              ir_json[:start].to_owned() +
              "待补充：" +
              section +
              "。" +
              ir_json[start + end:].to_owned()
          }
        }
      }
    }
  }
}

///|
test "validate --strict fails a shell page with exit 6" {
  // ADR-012 §D: generate no longer publishes the shell page; strict validation
  // still refuses a shell page that exists on disk (for example after a manual
  // edit), while normal validation stays advisory.
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    vl3_git(),
    Vl3JsonModel::{ caps: vl3_caps(), },
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, gen_err) = @cli.capturing_stdio()
  let gen_flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
  ])
  let gen = @cli.run_generate_persist_fake(gen_flags, session, fs, io)
  assert_true(
    @cli.exit_code_of(gen) == 0,
    msg="complete generate exits 0, got " +
      @cli.exit_code_of(gen).to_string() +
      " err=" +
      ac_dump(gen_err),
  )
  let artifact = "wiki/overview/overview.md"
  let mut index = -1
  let mut i = 0
  while i < files.length() {
    if files[i].0 == artifact {
      index = i
    }
    i = i + 1
  }
  assert_true(index >= 0, msg="generated overview artifact exists")
  files[index] = (artifact, vl3_shellify(files[index].1, "快速开始"))
  assert_true(
    files[index].1.contains("待补充：快速开始"),
    msg="fixture rewrote the section body",
  )
  // Strict contract validation is IR-backed: make the sidecar itself a shell
  // page (placeholder in one required section) while keeping its citations, so
  // references stay consistent and only the contract family blocks.
  let mut j = 0
  while j < files.length() {
    if files[j].0.has_prefix(".moonwiki/ir/") {
      files[j] = (files[j].0, vl3_shellify_ir(files[j].1, "快速开始"))
    }
    j = j + 1
  }
  // Normal validation accepts the shell page (advisory)...
  let (io1, out1, err1) = @cli.capturing_stdio()
  let normal = @cli.run_validate_fake(
    ac_validate_flags(["mw", "validate", ".", "--out", "wiki"]),
    fs,
    session,
    io1,
  )
  assert_true(
    @cli.exit_code_of(normal) == 0,
    msg="normal validate keeps shells advisory, got exit " +
      @cli.exit_code_of(normal).to_string() +
      " out=" +
      ac_dump(out1) +
      " err=" +
      ac_dump(err1),
  )
  // ...while strict mode fails with the contract finding.
  let (io2, out2, err2) = @cli.capturing_stdio()
  let strict = @cli.run_validate_fake(
    ac_validate_flags(["mw", "validate", ".", "--out", "wiki", "--strict"]),
    fs,
    session,
    io2,
  )
  assert_true(
    @cli.exit_code_of(strict) == 6,
    msg="shell page fails strict with exit 6, got " +
      @cli.exit_code_of(strict).to_string() +
      " out=" +
      ac_dump(out2) +
      " err=" +
      ac_dump(err2),
  )
  assert_true(
    ac_lines_contain(err2, "error: contract:"),
    msg="contract finding is reported: " + ac_dump(err2),
  )
  assert_true(
    ac_lines_contain(err2, "placeholder section"),
    msg="legacy placeholder-section warning is still reported by strict: " +
      ac_dump(err2),
  )
  assert_true(ac_lines_contain(out2, "is_ok: false"), msg=ac_dump(out2))
  assert_true(ac_lines_contain(out2, "error_pages: 1"), msg=ac_dump(out2))
  session.close()
  // Default generate withholds the shell page instead of publishing it.
  let shell_session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    vl3_git(),
    Vl3PlaceholderModel::{ caps: vl3_caps(), },
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
  let (shell_fs, shell_files, _shell_dirs) = @cli.fake_file_system()
  let (shell_io, _shell_out, shell_err) = @cli.capturing_stdio()
  let shell = @cli.run_generate_persist_fake(
    ac_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible",
    ]),
    shell_session,
    shell_fs,
    shell_io,
  )
  assert_true(
    @cli.exit_code_of(shell) == 7,
    msg="shell generate is withheld (exit 7), got " +
      @cli.exit_code_of(shell).to_string(),
  )
  let mut wrote_shell = false
  for file in shell_files {
    if file.0 == artifact {
      wrote_shell = true
    }
  }
  assert_true(!wrote_shell, msg="a shell page is never published")
  assert_true(
    ac_lines_contain(shell_err, "contract:contract_section_too_short"),
    msg="withhold diagnostic carries the new code: " + ac_dump(shell_err),
  )
  shell_session.close()
}

///|
test "validate --strict reports contract_missing_system_diagram with exit 6" {
  // ADR-008 C2 / ADR-014: an Architecture page whose anchored section
  // `架构概览` has no evidence-bearing Mermaid diagram fails strict validation
  // with exit 6 and the contract diagnostic family.
  let session = vl3_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  let body = "# Architecture\n\n**目录**\n\n- Architecture\n  - 架构概览\n  - 组件边界\n  - 依赖方向\n  - 关键流程\n\nBody.\n"
  files.push(
    (
      "wiki/architecture/demo/architecture.md",
      VL3_CANONICAL_FRONTMATTER + "\n" + body,
    ),
  )
  let mut pad = ""
  let mut i = 0
  while i < 2400 {
    pad = pad + "文"
    i = i + 1
  }
  let blocks = "{\"type\":\"heading\",\"level\":1,\"text\":\"Architecture\"}," +
    "{\"type\":\"toc\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"架构概览\"}," +
    "{\"type\":\"paragraph\",\"text\":\"" +
    pad +
    "\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"组件边界\"}," +
    "{\"type\":\"paragraph\",\"text\":\"" +
    pad +
    "\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"依赖方向\"}," +
    "{\"type\":\"paragraph\",\"text\":\"" +
    pad +
    "\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"关键流程\"}," +
    "{\"type\":\"paragraph\",\"text\":\"" +
    pad +
    "\"}"
  files.push(
    (
      ".moonwiki/ir/architecture/demo/architecture.json",
      "{\"schema_version\":1,\"page_id\":\"architecture/demo\",\"confidence\":\"high\",\"blocks\":[" +
      blocks +
      "]}",
    ),
  )
  let (io, out, err) = @cli.capturing_stdio()
  let strict = @cli.run_validate_fake(
    ac_validate_flags(["mw", "validate", ".", "--out", "wiki", "--strict"]),
    fs,
    session,
    io,
  )
  assert_true(
    @cli.exit_code_of(strict) == 6,
    msg="missing anchored system diagram fails strict with exit 6, got " +
      @cli.exit_code_of(strict).to_string() +
      " err=" +
      ac_dump(err),
  )
  assert_true(
    ac_lines_contain(err, "error: contract:"),
    msg="contract failure is reported under the contract category: " +
      ac_dump(err),
  )
  assert_true(
    ac_lines_contain(err, "anchored section 架构概览"),
    msg="missing anchored system diagram is named: " + ac_dump(err),
  )
  assert_true(ac_lines_contain(out, "is_ok: false"), msg=ac_dump(out))
  assert_true(ac_lines_contain(out, "error_pages: 1"), msg=ac_dump(out))
  session.close()
}

///|
test "validate --strict reports a page whose sections are out of order" {
  let session = vl3_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  let body = "# P\n\n**目录**\n\n- P\n  - 核心组件\n  - 项目概览\n  - 快速开始\n\nBody.\n"
  files.push(
    ("wiki/overview/overview.md", VL3_CANONICAL_FRONTMATTER + "\n" + body),
  )
  let mut pad = ""
  let mut i = 0
  while i < 4200 {
    pad = pad + "文"
    i = i + 1
  }
  let mut blocks = "{\"type\":\"heading\",\"level\":1,\"text\":\"P\"}," +
    "{\"type\":\"toc\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"核心组件\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"项目概览\"}," +
    "{\"type\":\"heading\",\"level\":2,\"text\":\"快速开始\"}," +
    "{\"type\":\"paragraph\",\"text\":\"" +
    pad +
    "\"}"
  let mut cited = 0
  while cited < 5 {
    blocks = blocks +
      ",{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"来源 " +
      cited.to_string() +
      "。\",\"evidence_ids\":[\"ev_" +
      (cited + 1).to_string() +
      "\"]}"
    cited = cited + 1
  }
  files.push(
    (
      ".moonwiki/ir/overview/overview.json",
      "{\"schema_version\":1,\"page_id\":\"overview\",\"confidence\":\"high\",\"blocks\":[" +
      blocks +
      "]}",
    ),
  )
  let (io, out, err) = @cli.capturing_stdio()
  let strict = @cli.run_validate_fake(
    ac_validate_flags(["mw", "validate", ".", "--out", "wiki", "--strict"]),
    fs,
    session,
    io,
  )
  assert_true(
    @cli.exit_code_of(strict) == 6,
    msg="out-of-order contract failure maps to exit 6, got " +
      @cli.exit_code_of(strict).to_string() +
      " err=" +
      ac_dump(err),
  )
  assert_true(
    ac_lines_contain(err, "error: contract:"),
    msg="contract failure is reported explicitly: " + ac_dump(err),
  )
  assert_true(
    ac_lines_contain(err, "required order"),
    msg="section order failure is named: " + ac_dump(err),
  )
  assert_true(ac_lines_contain(out, "is_ok: false"), msg=ac_dump(out))
  session.close()
}

///|
/// Six-source fixture whose single top-level scope is planned as an
/// Architecture page (ADR-027 compact contract tests).
fn vl3_arch_git() -> @spi.FakeGitAccess {
  let files : Array[@spi.FakeFile] = []
  let mut i = 0
  while i < 6 {
    let body = "///|\npub fn w" +
      i.to_string() +
      "() -> Int { " +
      i.to_string() +
      " }\n"
    files.push(@spi.FakeFile::{
      path: "widget/w" + i.to_string() + ".mbt",
      content: vl3_bytes(body),
    })
    i = i + 1
  }
  ac_must_spi(@spi.FakeGitAccess::make(files, None, None), "vl3 arch git")
}

///|
fn vl3_compact_arch_json_page(user : String) -> String {
  let bindings = vl3_evidence_bindings(user)
  let id0 = if bindings.length() > 0 { bindings[0].0 } else { "ev-missing" }
  let mut blocks = "{\"type\":\"heading\",\"level\":1,\"text\":\"架构\"},{\"type\":\"toc\"}"
  let sections = [
    "架构概览", "组件边界", "依赖方向", "关键流程",
  ]
  let mut si = 0
  while si < sections.length() {
    let section = sections[si]
    blocks = blocks +
      ",{\"type\":\"heading\",\"level\":2,\"text\":\"" +
      section +
      "\"}"
    if si == 0 {
      blocks = blocks +
        ",{\"type\":\"mermaid\",\"source\":\"flowchart TD\\n  A --> B\",\"evidence_ids\":[\"" +
        id0 +
        "\"]}"
    }
    let mut pad = ""
    let mut i = 0
    while i < 1500 {
      pad = pad + "文"
      i = i + 1
    }
    blocks = blocks + ",{\"type\":\"paragraph\",\"text\":\"" + pad + "\"}"
    si = si + 1
  }
  let mut cited = 0
  for pair in bindings {
    if cited >= 5 {
      break
    }
    blocks = blocks +
      ",{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"来源说明 " +
      cited.to_string() +
      "。\",\"evidence_ids\":[\"" +
      pair.0 +
      "\"]}"
    cited = cited + 1
  }
  "{\"schema_version\":1,\"page_id\":\"" +
  vl3_page_id(user) +
  "\",\"confidence\":\"high\",\"blocks\":[" +
  blocks +
  "]}"
}

///|
struct Vl3CompactArchModel {
  caps : @spi.ModelCapabilities
}

///|
impl @spi.ModelProvider for Vl3CompactArchModel with fn capabilities(
  self : Vl3CompactArchModel,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for Vl3CompactArchModel with fn[
  T : @spi.CancellationToken,
] complete(self : Vl3CompactArchModel, request : @spi.ModelRequest, cancel : T) -> Result[
  @spi.ModelResponse,
  @spi.SpiError,
] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  let _ = self.caps
  let user = if request.messages().length() >= 2 {
    request.messages()[1].content()
  } else {
    ""
  }
  let usage = match @spi.Usage::make(100, 50, 150) {
    Ok(u) => u
    Err(e) => return Err(e)
  }
  let body = if user.contains("Page kind: Architecture") {
    vl3_compact_arch_json_page(user)
  } else {
    vl3_json_page(user)
  }
  Ok(@spi.ModelResponse::make(body, @spi.FinishReason::Stop, usage, false))
}

///|
test "ADR-027 validate --strict honors the persisted compact contract" {
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "zh"),
    vl3_arch_git(),
    Vl3CompactArchModel::{ caps: vl3_caps(), },
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, gen_err) = @cli.capturing_stdio()
  let gen_flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
    "--lang", "zh", "--max-output-tokens", "8192", "--strict-quality",
  ])
  let gen = @cli.run_generate_persist_fake(gen_flags, session, fs, io)
  assert_true(
    @cli.exit_code_of(gen) == 0,
    msg="compact zh architecture generation succeeds with --strict-quality, got " +
      @cli.exit_code_of(gen).to_string() +
      " err=" +
      ac_dump(gen_err),
  )
  let state_text = match ac_find(files, ".moonwiki/state.json") {
    Some(text) => text
    None => abort("expected .moonwiki/state.json after generate")
  }
  assert_true(
    state_text.contains("\"compact_min_chars\":5792"),
    msg="state persists the compact floor: " + state_text,
  )
  let (io2, out2, err2) = @cli.capturing_stdio()
  let strict = @cli.run_validate_fake(
    ac_validate_flags(["mw", "validate", ".", "--out", "wiki", "--strict"]),
    fs,
    session,
    io2,
  )
  assert_true(
    @cli.exit_code_of(strict) == 0,
    msg="strict validate honors compact contract, got " +
      @cli.exit_code_of(strict).to_string() +
      " out=" +
      ac_dump(out2) +
      " err=" +
      ac_dump(err2),
  )
  assert_true(
    !ac_lines_contain(err2, "error: contract:"),
    msg="no contract error on compact page: " + ac_dump(err2),
  )
  // Removing the persisted compact floor restores the full 8000-char contract:
  // the same 6016-char page must fail strict validation.
  let (fs2, files2, _dirs2) = @cli.fake_file_system()
  for pair in files {
    files2.push(
      (pair.0, pair.1.replace_all(old=",\"compact_min_chars\":5792", new="")),
    )
  }
  let (io3, _out3, err3) = @cli.capturing_stdio()
  let legacy_strict = @cli.run_validate_fake(
    ac_validate_flags(["mw", "validate", ".", "--out", "wiki", "--strict"]),
    fs2,
    session,
    io3,
  )
  assert_true(
    @cli.exit_code_of(legacy_strict) == 6,
    msg="without compact provenance the full 8000-char contract fails, got " +
      @cli.exit_code_of(legacy_strict).to_string() +
      " err=" +
      ac_dump(err3),
  )
  assert_true(
    ac_lines_contain(err3, "minimum for architecture is 8000"),
    msg="full contract failure is explicit: " + ac_dump(err3),
  )
  session.close()
}
