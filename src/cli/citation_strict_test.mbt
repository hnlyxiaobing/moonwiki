// CLI integration tests for ADR-010 §B/§F/§G (WP3): --output-format markdown
// refusal, rendered-citation audit in validate/--strict, --source-links none
// audit inference, and the retired workspace-state protocol gate.
//
// Offline only: FakeGitAccess, in-memory FakeFileSystem, and a deterministic
// PageJson model that grounds every page in the request's fenced evidence.
// Self-contained (`cs_` helpers) so the suite does not depend on other CLI
// test fixtures.

// ---------------------------------------------------------------------------
// Fixtures
// ---------------------------------------------------------------------------

///|
fn cs_bytes(text : String) -> Array[Byte] {
  @encoding/utf8.encode(text).to_array()
}

///|
fn cs_file(path : String, content : String) -> @spi.FakeFile {
  @spi.FakeFile::{ path, content: cs_bytes(content), }
}

///|
fn[T] cs_must_spi(result : Result[T, @spi.SpiError], ctx : String) -> T {
  match result {
    Ok(value) => value
    Err(e) => abort(ctx + " => " + e.message())
  }
}

///|
fn cs_caps() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 100000,
    max_output_tokens: 10000,
    context_window: 100000,
    supports_tools: false,
    supports_structured_output: false,
  }
}

///|
fn cs_emb_caps() -> @spi.EmbeddingCapabilities {
  @spi.EmbeddingCapabilities::{
    max_batch_size: 64,
    max_dimensions: 1024,
    supports_normalization: true,
  }
}

///|
/// Two packages, each with six single-line eligible sources (package.json plus
/// five .mbt files), so a module page can cite five distinct sources and the
/// other package's files stay in the global evidence pool without being cited.
fn cs_git() -> @spi.FakeGitAccess {
  let files : Array[@spi.FakeFile] = [
    cs_file("README.md", "# Demo\n\nOffline citation fixture.\n"),
    cs_file("packages/a/package.json", "{\"name\":\"a\"}\n"),
    cs_file("packages/a/a1.mbt", "pub fn a1() -> Int { 1 }\n"),
    cs_file("packages/a/a2.mbt", "pub fn a2() -> Int { 2 }\n"),
    cs_file("packages/a/a3.mbt", "pub fn a3() -> Int { 3 }\n"),
    cs_file("packages/a/a4.mbt", "pub fn a4() -> Int { 4 }\n"),
    cs_file("packages/a/a5.mbt", "pub fn a5() -> Int { 5 }\n"),
    cs_file("packages/b/package.json", "{\"name\":\"b\"}\n"),
    cs_file("packages/b/b1.mbt", "pub fn b1() -> Int { 11 }\n"),
    cs_file("packages/b/b2.mbt", "pub fn b2() -> Int { 12 }\n"),
    cs_file("packages/b/b3.mbt", "pub fn b3() -> Int { 13 }\n"),
    cs_file("packages/b/b4.mbt", "pub fn b4() -> Int { 14 }\n"),
    cs_file("packages/b/b5.mbt", "pub fn b5() -> Int { 15 }\n"),
  ]
  cs_must_spi(@spi.FakeGitAccess::make(files, None, None), "cs git")
}

///|
fn cs_section_padding() -> String {
  let mut out = ""
  let mut i = 0
  while i < 2600 {
    out = out + "x"
    i = i + 1
  }
  out
}

///|
fn cs_page_id(user : String) -> String {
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
fn cs_evidence_bindings(user : String) -> Array[(String, String)] {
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
/// Every required section of every DocKind. The planner may classify the first
/// package page as Architecture and the second as Module, so the offline model
/// supplies every required heading: the system template keeps the page's own
/// skeleton in fixed order and moves the remaining sections into the appendix.
fn cs_all_required_sections() -> Array[String] {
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
/// Deterministic contract-compliant PageJson. Claims (texts `fact one`..
/// `fact five`) and a fenced code block with a literal triple-backtick line
/// sit in the page preamble, where the template preserves them and they still
/// count for distinct sources; every required section then carries a long
/// tagged paragraph (`Body <tag> ...`) so a regeneration is observable.
fn cs_page_json(user : String, tag : String) -> String {
  let bindings = cs_evidence_bindings(user)
  let pad = cs_section_padding()
  let claim_texts : Array[String] = [
    "fact one", "fact two", "fact three", "fact four", "fact five",
  ]
  let sections = cs_all_required_sections()
  let mut blocks = "{\"type\":\"heading\",\"level\":1,\"text\":\"Module\"}"
  let mut cited = 0
  for pair in bindings {
    if cited >= 5 {
      break
    }
    blocks = blocks +
      ",{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"" +
      claim_texts[cited] +
      "\",\"evidence_ids\":[\"" +
      pair.0 +
      "\"]}"
    cited = cited + 1
  }
  // A fenced code block whose literal text contains a triple-backtick line:
  // the renderer lengthens the fence to four backticks, and the audit /
  // resolver inference must not treat the literal line as a fence toggle.
  blocks = blocks +
    ",{\"type\":\"code\",\"language\":\"moonbit\",\"text\":\"pub fn a() -> Int { 1 }\\n```\\nquoted\",\"evidence_ids\":[]}"
  let mut si = 0
  while si < sections.length() {
    blocks = blocks +
      ",{\"type\":\"heading\",\"level\":2,\"text\":\"" +
      sections[si] +
      "\"},{\"type\":\"paragraph\",\"text\":\"Body " +
      tag +
      " " +
      pad +
      "\"}"
    si = si + 1
  }
  "{\"schema_version\":1,\"page_id\":\"" +
  cs_page_id(user) +
  "\",\"confidence\":\"high\",\"blocks\":[" +
  blocks +
  "]}"
}

///|
struct CsJsonModel {
  caps : @spi.ModelCapabilities
  tag : String
  calls : Array[Int32]
}

///|
fn cs_model(tag : String) -> CsJsonModel {
  CsJsonModel::{ caps: cs_caps(), tag, calls: [0], }
}

///|
impl @spi.ModelProvider for CsJsonModel with fn capabilities(self : CsJsonModel) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for CsJsonModel with fn[T : @spi.CancellationToken] complete(
  self : CsJsonModel,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  self.calls[0] = self.calls[0] + 1
  let user = if request.messages().length() >= 2 {
    request.messages()[1].content()
  } else {
    ""
  }
  let body = cs_page_json(user, self.tag)
  let usage = match @spi.Usage::make(100, 50, 150) {
    Ok(u) => u
    Err(e) => return Err(e)
  }
  Ok(@spi.ModelResponse::make(body, @spi.FinishReason::Stop, usage, false))
}

///|
fn cs_open(
  git : @spi.FakeGitAccess,
  model : CsJsonModel,
) -> @session.Session[
  @spi.FakeGitAccess,
  CsJsonModel,
  @spi.RecordingEmbeddingProvider,
] {
  @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git,
    model,
    @spi.RecordingEmbeddingProvider::make(cs_emb_caps(), []),
  )
}

// ---------------------------------------------------------------------------
// Argument / string helpers
// ---------------------------------------------------------------------------

///|
fn cs_generate_flags(args : Array[String]) -> @cli.GenerateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Generate(f)) => f
    Ok(_) => abort("expected Generate command")
    Err(e) => abort("parse generate: " + e)
  }
}

///|
fn cs_update_flags(args : Array[String]) -> @cli.UpdateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Update(f)) => f
    Ok(_) => abort("expected Update command")
    Err(e) => abort("parse update: " + e)
  }
}

///|
fn cs_validate_flags(args : Array[String]) -> @cli.ValidateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Validate(f)) => f
    Ok(_) => abort("expected Validate command")
    Err(e) => abort("parse validate: " + e)
  }
}

///|
fn cs_dump(lines : Array[String]) -> String {
  let mut out = ""
  for line in lines {
    out = out + line + " | "
  }
  out
}

///|
fn cs_lines_contain(lines : Array[String], needle : String) -> Bool {
  for line in lines {
    if line.contains(needle) {
      return true
    }
  }
  false
}

///|
fn cs_find(files : Array[(String, String)], path : String) -> String? {
  for (candidate, content) in files {
    if candidate == path {
      return Some(content)
    }
  }
  None
}

///|
fn cs_set_file(
  files : Array[(String, String)],
  path : String,
  content : String,
) -> Unit {
  let mut i = 0
  while i < files.length() {
    if files[i].0 == path {
      files[i] = (path, content)
    }
    i = i + 1
  }
}

///|
fn cs_find_sub(text : String, needle : String) -> Int32 {
  let n = text.length()
  let m = needle.length()
  if m == 0 || n < m {
    return -1
  }
  let mut i = 0
  while i + m <= n {
    let mut j = 0
    let mut ok = true
    while j < m {
      if text.at(i + j) != needle.at(j) {
        ok = false
        break
      }
      j = j + 1
    }
    if ok {
      return i
    }
    i = i + 1
  }
  -1
}

///|
/// Distinct citation-shaped links `[label:Lx-Ly](href)` in page order.
fn cs_collect_citations(page : String) -> Array[String] {
  let out : Array[String] = []
  let n = page.length()
  let mut i = 0
  while i < n {
    if page.at(i) == '[' {
      let mut sep = -1
      let mut j = i + 1
      while j + 1 < n {
        if page.at(j) == ']' && page.at(j + 1) == '(' {
          sep = j
          break
        }
        j = j + 1
      }
      if sep >= 0 {
        let label = page[i + 1:sep].to_owned()
        let mut close = -1
        let mut k = sep + 2
        while k < n {
          if page.at(k) == ')' {
            close = k
            break
          }
          k = k + 1
        }
        if close >= 0 && label.contains(":L") {
          let token = page[i:close + 1].to_owned()
          let mut seen = false
          for existing in out {
            if existing == token {
              seen = true
            }
          }
          if !seen {
            out.push(token)
          }
          i = close + 1
          continue
        }
      }
    }
    i = i + 1
  }
  out
}

///|
/// Split `[label](href)` into `(label, href)`.
fn cs_token_parts(token : String) -> (String, String) {
  let mut sep = -1
  let mut j = 1
  while j + 1 < token.length() {
    if token.at(j) == ']' && token.at(j + 1) == '(' {
      sep = j
      break
    }
    j = j + 1
  }
  let label = token[1:sep].to_owned()
  let href = token[sep + 2:token.length() - 1].to_owned()
  (label, href)
}

///|
fn cs_label_path(label : String) -> String {
  let idx = cs_find_sub(label, ":L")
  if idx < 0 {
    ""
  } else {
    label[0:idx].to_owned()
  }
}

///|
/// Production-style evidence id for a citation label `path:Lx-Ly`.
fn cs_evidence_id(label : String) -> String {
  let idx = cs_find_sub(label, ":L")
  if idx < 0 {
    ""
  } else {
    label[0:idx].to_owned() + "#" + label[idx + 1:label.length()].to_owned()
  }
}

///|
fn[G : @spi.GitAccess, M, E] cs_run_validate(
  fs : @cli.FakeFileSystem,
  session : @session.Session[G, M, E],
  args : Array[String],
) -> (Int32, Array[String], Array[String]) {
  let (io, out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_validate_fake(cs_validate_flags(args), fs, session, io)
  (@cli.exit_code_of(outcome), out, err)
}

///|
/// Diagnostic page name used by `validate`: paths are out-dir relative.
fn cs_validate_page_name(page_path : String) -> String {
  if page_path.has_prefix("wiki/") {
    page_path[5:page_path.length()].to_owned()
  } else {
    page_path
  }
}

///|
/// Replace the page with an audit-only tamper and assert that strict validate
/// and plain validate both reject it with exit 6 and the expected citation
/// code, while links/references/contract keep passing (audit-specific).
fn[G : @spi.GitAccess, M, E] cs_expect_citation_failure(
  files : Array[(String, String)],
  fs : @cli.FakeFileSystem,
  session : @session.Session[G, M, E],
  page_path : String,
  tampered : String,
  code : String,
  label : String,
) -> Unit raise {
  cs_set_file(files, page_path, tampered)
  let (strict_code, strict_out, strict_err) = cs_run_validate(fs, session, [
    "mw", "validate", ".", "--out", "wiki", "--strict",
  ])
  assert_true(
    strict_code == 6,
    msg=label +
      " strict exit 6, got " +
      strict_code.to_string() +
      " err=" +
      cs_dump(strict_err),
  )
  assert_true(
    cs_lines_contain(
      strict_err,
      "error: citation: " + cs_validate_page_name(page_path) + ":",
    ),
    msg=label + " strict citation diagnostic: " + cs_dump(strict_err),
  )
  assert_true(
    cs_lines_contain(strict_err, code),
    msg=label + " strict code " + code + ": " + cs_dump(strict_err),
  )
  assert_true(
    !cs_lines_contain(strict_err, "error: links:"),
    msg=label + " links must pass: " + cs_dump(strict_err),
  )
  assert_true(
    !cs_lines_contain(strict_err, "error: references:"),
    msg=label + " references must pass: " + cs_dump(strict_err),
  )
  assert_true(
    !cs_lines_contain(strict_err, "error: contract:"),
    msg=label + " contract must pass: " + cs_dump(strict_err),
  )
  assert_true(
    cs_lines_contain(strict_out, "is_ok: false") &&
    cs_lines_contain(strict_out, "error_pages: 1"),
    msg=label + " strict summary: " + cs_dump(strict_out),
  )
  let (normal_code, normal_out, normal_err) = cs_run_validate(fs, session, [
    "mw", "validate", ".", "--out", "wiki",
  ])
  assert_true(
    normal_code == 6,
    msg=label +
      " normal exit 6, got " +
      normal_code.to_string() +
      " err=" +
      cs_dump(normal_err),
  )
  assert_true(
    cs_lines_contain(
      normal_err,
      "error: citation: " + cs_validate_page_name(page_path) + ":",
    ),
    msg=label + " normal citation diagnostic: " + cs_dump(normal_err),
  )
  assert_true(
    cs_lines_contain(normal_err, code),
    msg=label + " normal code " + code + ": " + cs_dump(normal_err),
  )
  assert_true(
    cs_lines_contain(normal_out, "is_ok: false") &&
    cs_lines_contain(normal_out, "error_pages: 1"),
    msg=label + " normal summary: " + cs_dump(normal_out),
  )
}

///|
/// Generate the clean PageJson wiki into `fs` through `session`.
fn[G : @spi.GitAccess, M : @spi.ModelProvider, E] cs_generate_clean(
  fs : @cli.FakeFileSystem,
  session : @session.Session[G, M, E],
  args : Array[String],
) -> (Int32, Array[String], Array[String]) {
  let (io, out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_generate_persist_fake(
    cs_generate_flags(args),
    session,
    fs,
    io,
  )
  (@cli.exit_code_of(outcome), out, err)
}

// ---------------------------------------------------------------------------
// ADR-010 §B: --output-format markdown is refused before model/artifacts
// ---------------------------------------------------------------------------

///|
test "cs: --output-format markdown exits 2 for generate and update with no model call or artifact" {
  // generate
  let (fs, files, _dirs) = @cli.fake_file_system()
  let model = cs_model("gen")
  let session = cs_open(cs_git(), model)
  let (io, _out, err) = @cli.capturing_stdio()
  let gen = @cli.run_generate_persist_fake(
    cs_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--output-format", "markdown",
    ]),
    session,
    fs,
    io,
  )
  assert_true(
    @cli.exit_code_of(gen) == 2,
    msg="markdown generate exits 2, got " +
      @cli.exit_code_of(gen).to_string() +
      " err=" +
      cs_dump(err),
  )
  assert_true(
    model.calls[0] == 0,
    msg="no model call before the format refusal: " + model.calls[0].to_string(),
  )
  assert_true(
    files.length() == 0,
    msg="no artifact written before the format refusal: " +
      cs_dump(files.map(fn(p) { p.0 })),
  )
  assert_true(
    cs_lines_contain(err, "Markdown 仅作为 PageJson 的渲染产物存在"),
    msg="refusal says Markdown is only a PageJson rendering product: " +
      cs_dump(err),
  )
  assert_true(
    cs_lines_contain(err, "--output-format json"),
    msg="refusal points at the default json flag: " + cs_dump(err),
  )
  assert_true(!cs_lines_contain(err, "error: internal:"), msg=cs_dump(err))
  session.close()
  // update
  let (ufs, ufiles, _udirs) = @cli.fake_file_system()
  let umodel = cs_model("upd")
  let usession = cs_open(cs_git(), umodel)
  let (uio, _uout, uerr) = @cli.capturing_stdio()
  let upd = @cli.run_update_persist_fake(
    cs_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--output-format", "markdown",
    ]),
    usession,
    ufs,
    uio,
  )
  assert_true(
    @cli.exit_code_of(upd) == 2,
    msg="markdown update exits 2, got " +
      @cli.exit_code_of(upd).to_string() +
      " err=" +
      cs_dump(uerr),
  )
  assert_true(umodel.calls[0] == 0, msg="update makes no model call")
  assert_true(ufiles.length() == 0, msg="update writes no artifact")
  assert_true(
    cs_lines_contain(uerr, "Markdown 仅作为 PageJson 的渲染产物存在"),
    msg="update refusal text: " + cs_dump(uerr),
  )
  assert_true(
    cs_lines_contain(uerr, "--output-format json"),
    msg="update refusal points at json: " + cs_dump(uerr),
  )
  usession.close()
}

///|
test "cs: real generate/update entrypoints refuse markdown before credential or repo errors" {
  // Remote source + an unset token env var: without the entrypoint preflight,
  // trusted git access assembly would fail on the missing credential env var
  // before build options ever reached with_output_format. A dry run keeps any
  // regression from writing artifacts, running publish recovery or calling a
  // real model.
  let missing_env = "MOONWIKI_WP3_PRECHECK_TOKEN_DOES_NOT_EXIST"
  let remote = "https://example.invalid/moonwiki/wp3.git"
  // generate: real defaulted entrypoint.
  let gen_flags = match
    @cli.parse_args([
      "mw", "generate", remote, "--dry-run", "--model", "model-x", "--provider",
      "openai-compatible", "--token-env", missing_env, "--output-format", "markdown",
    ]) {
    Ok(@cli.Command::Generate(f)) => f
    Ok(_) => abort("expected Generate command")
    Err(e) => abort("parse generate: " + e)
  }
  assert_true(
    gen_flags.output_format == "markdown",
    msg="generate flags carry markdown",
  )
  assert_true(gen_flags.dry_run, msg="generate test stays side-effect free")
  let (gen_io, gen_out, gen_err) = @cli.capturing_stdio()
  let gen_code = @cli.run_generate_defaulted(gen_flags, gen_io)
  assert_true(
    gen_code == 2,
    msg="real generate markdown exits 2, got " +
      gen_code.to_string() +
      " err=" +
      cs_dump(gen_err),
  )
  assert_true(
    gen_err.length() == 1 &&
    gen_err[0].has_prefix(
      "error: Markdown 仅作为 PageJson 的渲染产物存在",
    ),
    msg="only the markdown preflight diagnostic is emitted: " + cs_dump(gen_err),
  )
  assert_true(
    cs_lines_contain(gen_err, "--output-format json"),
    msg="generate preflight points at the default json flag: " +
      cs_dump(gen_err),
  )
  assert_true(
    !cs_lines_contain(gen_err, "environment variable " + missing_env),
    msg="markdown preflight precedes the credential error: " + cs_dump(gen_err),
  )
  assert_true(
    !cs_lines_contain(gen_err, "is not set"),
    msg="no credential diagnostic before the markdown refusal: " +
      cs_dump(gen_err),
  )
  assert_true(
    gen_out.length() == 0,
    msg="generate preflight writes nothing to stdout: " + cs_dump(gen_out),
  )
  // update: real defaulted entrypoint (recovery is skipped by dry-run and the
  // preflight returns before any workspace/publish handling).
  let upd_flags = match
    @cli.parse_args([
      "mw", "update", remote, "--dry-run", "--model", "model-x", "--provider", "openai-compatible",
      "--token-env", missing_env, "--output-format", "markdown",
    ]) {
    Ok(@cli.Command::Update(f)) => f
    Ok(_) => abort("expected Update command")
    Err(e) => abort("parse update: " + e)
  }
  assert_true(
    upd_flags.output_format == "markdown",
    msg="update flags carry markdown",
  )
  assert_true(upd_flags.dry_run, msg="update test stays side-effect free")
  let (upd_io, upd_out, upd_err) = @cli.capturing_stdio()
  let upd_code = @cli.run_update_defaulted(upd_flags, upd_io)
  assert_true(
    upd_code == 2,
    msg="real update markdown exits 2, got " +
      upd_code.to_string() +
      " err=" +
      cs_dump(upd_err),
  )
  assert_true(
    upd_err.length() == 1 &&
    upd_err[0].has_prefix(
      "error: Markdown 仅作为 PageJson 的渲染产物存在",
    ),
    msg="only the markdown preflight diagnostic is emitted: " + cs_dump(upd_err),
  )
  assert_true(
    cs_lines_contain(upd_err, "--output-format json"),
    msg="update preflight points at the default json flag: " + cs_dump(upd_err),
  )
  assert_true(
    !cs_lines_contain(upd_err, "environment variable " + missing_env),
    msg="markdown preflight precedes the credential error: " + cs_dump(upd_err),
  )
  assert_true(
    !cs_lines_contain(upd_err, "is not set"),
    msg="no credential diagnostic before the markdown refusal: " +
      cs_dump(upd_err),
  )
  assert_true(
    upd_out.length() == 0,
    msg="update preflight writes nothing to stdout: " + cs_dump(upd_out),
  )
}

///|
test "cs: --help documents json-only output, retired markdown and the citation audit" {
  let (io, _out, err) = @cli.capturing_stdio()
  @cli.print_usage(io)
  assert_true(
    cs_lines_contain(err, "--output-format <json>"),
    msg="usage offers only json: " + cs_dump(err),
  )
  assert_true(
    cs_lines_contain(
      err, "Markdown exists only as the rendering product of PageJson",
    ),
    msg="usage states Markdown is a rendering product only: " + cs_dump(err),
  )
  assert_true(
    cs_lines_contain(err, "citation audit"),
    msg="usage names the validate citation audit: " + cs_dump(err),
  )
  assert_true(
    !cs_lines_contain(err, "markdown disables reference verification"),
    msg="old unsafe-markdown wording is gone: " + cs_dump(err),
  )
}

// ---------------------------------------------------------------------------
// ADR-010 §F: clean generate + validate; audit-only tamper rejection
// ---------------------------------------------------------------------------

///|
test "cs: default generate renders verified citations, empty not_run and passes strict validate" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let model = cs_model("gen")
  let session = cs_open(cs_git(), model)
  let (gen_code, _gen_out, gen_err) = cs_generate_clean(fs, session, [
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
  ])
  assert_true(
    gen_code == 0,
    msg="generate exits 0, got " +
      gen_code.to_string() +
      " err=" +
      cs_dump(gen_err),
  )
  assert_true(
    model.calls[0] == 2,
    msg="two planned pages are generated, got " + model.calls[0].to_string(),
  )
  let page_path = "wiki/architecture/packages/a/a.md"
  let page = match cs_find(files, page_path) {
    Some(content) => content
    None =>
      abort("page a missing; written=" + cs_dump(files.map(fn(p) { p.0 })))
  }
  assert_true(
    page.contains(":L1-L1]("),
    msg="claim/header citations carry path:Lx-Ly labels: " + page,
  )
  assert_true(
    page.contains("#L1-L1)"),
    msg="citation hrefs carry the #Lx-Ly anchor: " + page,
  )
  assert_true(
    page.contains("](../../../../packages/a/"),
    msg="nested page citations use the depth-aware relative prefix: " + page,
  )
  let report = match cs_find(files, "wiki/report.json") {
    Some(content) => content
    None => abort("report.json is missing")
  }
  assert_true(
    report.contains("\"not_run\":[]"),
    msg="no validation family is not_run: " + report,
  )
  // strict validate passes
  let (strict_code, strict_out, strict_err) = cs_run_validate(fs, session, [
    "mw", "validate", ".", "--out", "wiki", "--strict",
  ])
  assert_true(
    strict_code == 0,
    msg="strict validate exits 0, got " +
      strict_code.to_string() +
      " err=" +
      cs_dump(strict_err),
  )
  assert_true(
    cs_lines_contain(strict_out, "is_ok: true"),
    msg=cs_dump(strict_out),
  )
  assert_true(
    cs_lines_contain(strict_out, "error_pages: 0"),
    msg=cs_dump(strict_out),
  )
  assert_true(!cs_lines_contain(strict_err, "error:"), msg=cs_dump(strict_err))
  // plain validate passes
  let (normal_code, normal_out, normal_err) = cs_run_validate(fs, session, [
    "mw", "validate", ".", "--out", "wiki",
  ])
  assert_true(
    normal_code == 0,
    msg="plain validate exits 0, got " +
      normal_code.to_string() +
      " err=" +
      cs_dump(normal_err),
  )
  assert_true(
    cs_lines_contain(normal_out, "is_ok: true"),
    msg=cs_dump(normal_out),
  )
  assert_true(
    cs_lines_contain(normal_out, "error_pages: 0"),
    msg=cs_dump(normal_out),
  )
  session.close()
}

///|
test "cs: strict and plain validate reject audit-only citation tampering with exit 6" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let model = cs_model("gen")
  let session = cs_open(cs_git(), model)
  let (gen_code, _gen_out, gen_err) = cs_generate_clean(fs, session, [
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
  ])
  assert_true(
    gen_code == 0,
    msg="generate exits 0, got " +
      gen_code.to_string() +
      " err=" +
      cs_dump(gen_err),
  )
  let page_path = "wiki/architecture/packages/a/a.md"
  let original = match cs_find(files, page_path) {
    Some(content) => content
    None => abort("page a missing")
  }
  let tokens = cs_collect_citations(original)
  assert_true(
    tokens.length() >= 5,
    msg="page carries header + block citations: " + original,
  )
  let token = tokens[0]
  let (label, href) = cs_token_parts(token)
  let path = cs_label_path(label)
  assert_true(
    path.length() > 0 && href.length() > 0,
    msg="citation token parsed: " + token,
  )
  // (a) only the label line range is tampered; href stays the allowlisted
  // anchor the resolver produced.
  cs_expect_citation_failure(
    files,
    fs,
    session,
    page_path,
    original.replace_all(old=token, new="[" + path + ":L9-L9](" + href + ")"),
    "citation_mismatch",
    "label-range",
  )
  // (b) label loses its line range while the href keeps the anchor.
  cs_expect_citation_failure(
    files,
    fs,
    session,
    page_path,
    original.replace_all(old=token, new="[" + path + "](" + href + ")"),
    "citation_line_missing",
    "label-no-range",
  )
  // (c) the claim's inline citation is removed while header/section and the
  // other claims keep theirs.
  let claim_removed = original.replace_all(
    old="fact one" + token,
    new="fact one",
  )
  assert_true(claim_removed != original, msg="claim inline citation located")
  cs_expect_citation_failure(
    files, fs, session, page_path, claim_removed, "citation_missing", "claim-missing",
  )
  // (c2) every citation is deleted (links stripped, no bare labels left), so
  // resolver inference falls back to relative and every block is missing.
  let mut stripped = original
  for cite in tokens {
    stripped = stripped.replace_all(old=cite, new="")
  }
  assert_true(stripped != original, msg="all citations stripped")
  cs_expect_citation_failure(
    files, fs, session, page_path, stripped, "citation_missing", "all-missing",
  )
  // (d) a bare evidence id leaks into prose.
  let id = cs_evidence_id(label)
  assert_true(id.contains("#"), msg="evidence id derived from label: " + id)
  cs_expect_citation_failure(
    files,
    fs,
    session,
    page_path,
    original + "\n\nleaked " + id + " here\n",
    "citation_id_leaked",
    "leak",
  )
  // (e) forged citation: a legal allowlisted link to a pool source in the
  // other package that the page IR never cites.
  let forged = original +
    "\n\n[packages/b/b1.mbt:L1-L1](../../../../packages/b/b1.mbt#L1-L1)\n"
  cs_expect_citation_failure(
    files, fs, session, page_path, forged, "citation_mismatch", "forged-pool",
  )
  // The --json summary keeps its existing shape and counts the audit failure.
  cs_set_file(
    files,
    page_path,
    original.replace_all(old=token, new="[" + path + ":L9-L9](" + href + ")"),
  )
  let (jio, jout, jerr) = @cli.capturing_stdio()
  let (joutcome, _jlines) = @cli.run_validate_json_capture(
    cs_validate_flags(["mw", "validate", ".", "--out", "wiki", "--json"]),
    fs,
    session,
    jio,
  )
  assert_true(
    @cli.exit_code_of(joutcome) == 6,
    msg="json validate exits 6 on audit failure, got " +
      @cli.exit_code_of(joutcome).to_string() +
      " err=" +
      cs_dump(jerr),
  )
  assert_true(
    cs_lines_contain(jout, "\"command\":\"validate\""),
    msg="validate json keeps its command field: " + cs_dump(jout),
  )
  assert_true(
    cs_lines_contain(jout, "\"exit_status\":6"),
    msg="validate json reports exit_status 6: " + cs_dump(jout),
  )
  assert_true(
    cs_lines_contain(jout, "\"is_ok\":false"),
    msg="validate json reports is_ok false: " + cs_dump(jout),
  )
  assert_true(
    cs_lines_contain(jout, "\"error_pages\":1"),
    msg="validate json counts the citation-failed page: " + cs_dump(jout),
  )
  // Restoring the clean page makes strict validate pass again.
  cs_set_file(files, page_path, original)
  let (code, out, err) = cs_run_validate(fs, session, [
    "mw", "validate", ".", "--out", "wiki", "--strict",
  ])
  assert_true(
    code == 0,
    msg="restored page passes strict validate, got " +
      code.to_string() +
      " err=" +
      cs_dump(err),
  )
  assert_true(cs_lines_contain(out, "is_ok: true"), msg=cs_dump(out))
  session.close()
}

///|
test "cs: --source-links none pages keep bare labels and pass strict validate" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let model = cs_model("none")
  let session = cs_open(cs_git(), model)
  let (gen_code, _gen_out, gen_err) = cs_generate_clean(fs, session, [
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
    "--source-links", "none",
  ])
  assert_true(
    gen_code == 0,
    msg="none-mode generate exits 0, got " +
      gen_code.to_string() +
      " err=" +
      cs_dump(gen_err),
  )
  let page = match cs_find(files, "wiki/architecture/packages/a/a.md") {
    Some(content) => content
    None => abort("page a missing")
  }
  assert_true(
    page.contains(":L1-L1"),
    msg="none-mode citation keeps path:Lx-Ly: " + page,
  )
  assert_true(
    !page.contains("]("),
    msg="none-mode page has no markdown citation links: " + page,
  )
  let (code, out, err) = cs_run_validate(fs, session, [
    "mw", "validate", ".", "--out", "wiki", "--strict",
  ])
  assert_true(
    code == 0,
    msg="strict validate accepts none-mode pages, got " +
      code.to_string() +
      " err=" +
      cs_dump(err),
  )
  assert_true(cs_lines_contain(out, "is_ok: true"), msg=cs_dump(out))
  assert_true(cs_lines_contain(out, "error_pages: 0"), msg=cs_dump(out))
  assert_true(!cs_lines_contain(err, "error:"), msg=cs_dump(err))
  session.close()
}

// ---------------------------------------------------------------------------
// ADR-010 §G: retired workspace-state protocol gate
// ---------------------------------------------------------------------------

///|
/// Rewrite the state's prompt_version token to the retired `page-json@1` token
/// and return the new state text.
fn cs_retire_state_token(state_text : String) -> String raise {
  let current = @session.workspace_state_prompt_version
  let old = "\"prompt_version\":\"" + current + "\""
  let retired = "\"prompt_version\":\"page-json@1\""
  let updated = state_text.replace_all(old~, new=retired)
  assert_true(
    updated != state_text,
    msg="state carries the current token " + current + ": " + state_text,
  )
  updated
}

///|
test "cs: retired protocol state regenerates all pages on update and rewrites the new token" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let gen_model = cs_model("gen")
  let gen_session = cs_open(cs_git(), gen_model)
  let (gen_code, _gen_out, gen_err) = cs_generate_clean(fs, gen_session, [
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
  ])
  assert_true(gen_code == 0, msg="generate exits 0, err=" + cs_dump(gen_err))
  gen_session.close()
  let state0 = match cs_find(files, ".moonwiki/state.json") {
    Some(content) => content
    None => abort("state.json missing after generate")
  }
  let retired_state = cs_retire_state_token(state0)
  cs_set_file(files, ".moonwiki/state.json", retired_state)
  // Update over the retired-protocol state: every planned page must be
  // regenerated, no_change=false and nothing carried forward.
  let upd_model = cs_model("upd")
  let upd_session = cs_open(cs_git(), upd_model)
  let (io, out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_update_persist_fake(
    cs_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
    ]),
    upd_session,
    fs,
    io,
  )
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="retired-state update exits 0, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      cs_dump(err),
  )
  assert_true(
    upd_model.calls[0] == 2,
    msg="all planned pages are regenerated, got " +
      upd_model.calls[0].to_string(),
  )
  assert_true(
    cs_lines_contain(
      err,
      "warning: workspace state protocol page-json@1 is retired; regenerating all pages under " +
      @session.workspace_state_prompt_version,
    ),
    msg="retired protocol warning names both tokens: " + cs_dump(err),
  )
  assert_true(cs_lines_contain(out, "no_change: false"), msg=cs_dump(out))
  assert_true(cs_lines_contain(out, "regenerated: 2"), msg=cs_dump(out))
  assert_true(cs_lines_contain(out, "preserved: 0"), msg=cs_dump(out))
  let page = match cs_find(files, "wiki/architecture/packages/a/a.md") {
    Some(content) => content
    None => abort("page a missing after update")
  }
  assert_true(
    page.contains("Body upd ") && !page.contains("Body gen "),
    msg="page was refreshed by the update: " + page,
  )
  let state_after = match cs_find(files, ".moonwiki/state.json") {
    Some(content) => content
    None => abort("state.json missing after update")
  }
  assert_true(
    state_after.contains(
      "\"prompt_version\":\"" + @session.workspace_state_prompt_version + "\"",
    ),
    msg="state records the new protocol token: " + state_after,
  )
  assert_true(
    !state_after.contains("\"prompt_version\":\"page-json@1\""),
    msg="retired token is gone from the state: " + state_after,
  )
  upd_session.close()
}

///|
test "cs: retired protocol state with a manual edit requires --force, then regenerates" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let gen_model = cs_model("gen")
  let gen_session = cs_open(cs_git(), gen_model)
  let (gen_code, _gen_out, gen_err) = cs_generate_clean(fs, gen_session, [
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
  ])
  assert_true(gen_code == 0, msg="generate exits 0, err=" + cs_dump(gen_err))
  gen_session.close()
  let state0 = match cs_find(files, ".moonwiki/state.json") {
    Some(content) => content
    None => abort("state.json missing after generate")
  }
  cs_set_file(files, ".moonwiki/state.json", cs_retire_state_token(state0))
  let page_path = "wiki/architecture/packages/a/a.md"
  let manual = "# Hand edited\n\nMy own review notes.\n"
  cs_set_file(files, page_path, manual)
  // Without --force: exit 2, zero model calls, manual edit preserved.
  let blocked_model = cs_model("blocked")
  let blocked_session = cs_open(cs_git(), blocked_model)
  let (io1, _out1, err1) = @cli.capturing_stdio()
  let blocked = @cli.run_update_persist_fake(
    cs_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
    ]),
    blocked_session,
    fs,
    io1,
  )
  assert_true(
    @cli.exit_code_of(blocked) == 2,
    msg="retired state + manual edit without --force exits 2, got " +
      @cli.exit_code_of(blocked).to_string() +
      " err=" +
      cs_dump(err1),
  )
  assert_true(
    blocked_model.calls[0] == 0,
    msg="no model call before the retired-state gate: " +
      blocked_model.calls[0].to_string(),
  )
  assert_true(
    cs_lines_contain(err1, "--force"),
    msg="refusal requires --force: " + cs_dump(err1),
  )
  assert_true(
    cs_lines_contain(err1, "page-json@1") &&
    cs_lines_contain(err1, @session.workspace_state_prompt_version),
    msg="refusal names the old and new protocol tokens: " + cs_dump(err1),
  )
  assert_true(
    cs_lines_contain(err1, "retired"),
    msg="refusal states the old protocol is retired: " + cs_dump(err1),
  )
  let manual_kept = match cs_find(files, page_path) {
    Some(content) => content == manual
    None => false
  }
  assert_true(manual_kept, msg="manual edit is untouched on refusal")
  assert_true(
    match cs_find(files, ".moonwiki/state.json") {
      Some(content) => content.contains("\"prompt_version\":\"page-json@1\"")
      None => false
    },
    msg="state is not rewritten on refusal",
  )
  blocked_session.close()
  // With --force: exit 0, every page regenerated, manual edit overwritten,
  // state rewritten under the new token.
  let forced_model = cs_model("forced")
  let forced_session = cs_open(cs_git(), forced_model)
  let (io2, out2, err2) = @cli.capturing_stdio()
  let forced = @cli.run_update_persist_fake(
    cs_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--force",
    ]),
    forced_session,
    fs,
    io2,
  )
  assert_true(
    @cli.exit_code_of(forced) == 0,
    msg="forced update exits 0, got " +
      @cli.exit_code_of(forced).to_string() +
      " err=" +
      cs_dump(err2),
  )
  assert_true(
    forced_model.calls[0] == 2,
    msg="--force regenerates every page, got " +
      forced_model.calls[0].to_string(),
  )
  assert_true(
    cs_lines_contain(err2, "is retired; regenerating all pages under "),
    msg="forced run still warns about the retired protocol: " + cs_dump(err2),
  )
  assert_true(cs_lines_contain(out2, "regenerated: 2"), msg=cs_dump(out2))
  assert_true(cs_lines_contain(out2, "no_change: false"), msg=cs_dump(out2))
  let refreshed = match cs_find(files, page_path) {
    Some(content) => content
    None => abort("page a missing after forced update")
  }
  assert_true(
    refreshed != manual && refreshed.contains("Body forced "),
    msg="--force overwrote the manual edit with a regenerated page",
  )
  let state_after = match cs_find(files, ".moonwiki/state.json") {
    Some(content) => content
    None => abort("state.json missing after forced update")
  }
  assert_true(
    state_after.contains(
      "\"prompt_version\":\"" + @session.workspace_state_prompt_version + "\"",
    ),
    msg="forced update writes the new protocol token: " + state_after,
  )
  forced_session.close()
}

///|
test "cs: retired protocol state with a manual edit gates generate too" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let gen_model = cs_model("gen")
  let gen_session = cs_open(cs_git(), gen_model)
  let (gen_code, _gen_out, gen_err) = cs_generate_clean(fs, gen_session, [
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
  ])
  assert_true(gen_code == 0, msg="generate exits 0, err=" + cs_dump(gen_err))
  gen_session.close()
  let state0 = match cs_find(files, ".moonwiki/state.json") {
    Some(content) => content
    None => abort("state.json missing after generate")
  }
  cs_set_file(files, ".moonwiki/state.json", cs_retire_state_token(state0))
  let page_path = "wiki/architecture/packages/a/a.md"
  let manual = "# Hand edited\n\nMy own review notes.\n"
  cs_set_file(files, page_path, manual)
  // generate without --force is refused before any model call or write.
  let blocked_model = cs_model("blocked")
  let blocked_session = cs_open(cs_git(), blocked_model)
  let (io1, _out1, err1) = @cli.capturing_stdio()
  let gen_blocked = @cli.run_generate_persist_fake(
    cs_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible",
    ]),
    blocked_session,
    fs,
    io1,
  )
  assert_true(
    @cli.exit_code_of(gen_blocked) == 2,
    msg="generate over retired state + manual edit exits 2, got " +
      @cli.exit_code_of(gen_blocked).to_string() +
      " err=" +
      cs_dump(err1),
  )
  assert_true(blocked_model.calls[0] == 0, msg="generate makes no model call")
  assert_true(cs_lines_contain(err1, "--force"), msg=cs_dump(err1))
  assert_true(
    match cs_find(files, page_path) {
      Some(content) => content == manual
      None => false
    },
    msg="manual edit is untouched on refusal",
  )
  blocked_session.close()
  // generate --force regenerates everything under the new protocol.
  let forced_model = cs_model("forced")
  let forced_session = cs_open(cs_git(), forced_model)
  let (io2, _out2, err2) = @cli.capturing_stdio()
  let gen_forced = @cli.run_generate_persist_fake(
    cs_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--force",
    ]),
    forced_session,
    fs,
    io2,
  )
  assert_true(
    @cli.exit_code_of(gen_forced) == 0,
    msg="forced generate exits 0, got " +
      @cli.exit_code_of(gen_forced).to_string() +
      " err=" +
      cs_dump(err2),
  )
  assert_true(
    forced_model.calls[0] == 2,
    msg="forced generate regenerates every page, got " +
      forced_model.calls[0].to_string(),
  )
  assert_true(
    cs_lines_contain(err2, "is retired; regenerating all pages under "),
    msg="forced generate warns about the retired protocol: " + cs_dump(err2),
  )
  let refreshed = match cs_find(files, page_path) {
    Some(content) => content
    None => abort("page a missing after forced generate")
  }
  assert_true(
    refreshed != manual && refreshed.contains("Body forced "),
    msg="forced generate overwrote the manual edit",
  )
  let state_after = match cs_find(files, ".moonwiki/state.json") {
    Some(content) => content
    None => abort("state.json missing after forced generate")
  }
  assert_true(
    state_after.contains(
      "\"prompt_version\":\"" + @session.workspace_state_prompt_version + "\"",
    ),
    msg="forced generate writes the new protocol token: " + state_after,
  )
  forced_session.close()
}

// ---------------------------------------------------------------------------
// ADR-016: citation policy persistence, remote links, manual-edit lifecycle,
// legacy flat layout
// ---------------------------------------------------------------------------

///|
test "cp: --source-base validation rejects credentials, missing/invalid bases with exit 2 and zero model calls" {
  let cases : Array[(Array[String], String)] = [
    (
      [
        "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
        "openai-compatible", "--source-links", "remote",
      ],
      "--source-base",
    ),
    (
      [
        "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
        "openai-compatible", "--source-links", "remote", "--source-base", "https://user:pass@host/x",
      ],
      "userinfo",
    ),
    (
      [
        "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
        "openai-compatible", "--source-links", "remote", "--source-base", "ftp://host/x",
      ],
      "http(s)",
    ),
    (
      [
        "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
        "openai-compatible", "--source-links", "remote", "--source-base", "/local/path",
      ],
      "http(s)",
    ),
    (
      [
        "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
        "openai-compatible", "--source-base", "https://host/x",
      ],
      "--source-links remote",
    ),
    (
      [
        "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
        "openai-compatible", "--source-links", "relative", "--source-base", "https://host/x",
      ],
      "--source-links remote",
    ),
  ]
  for case in cases {
    let (fs, files, _dirs) = @cli.fake_file_system()
    let model = cs_model("x")
    let session = cs_open(cs_git(), model)
    let (io, _out, err) = @cli.capturing_stdio()
    let outcome = @cli.run_generate_persist_fake(
      cs_generate_flags(case.0),
      session,
      fs,
      io,
    )
    session.close()
    assert_true(
      @cli.exit_code_of(outcome) == 2,
      msg="invalid --source-base case exits 2, got " +
        @cli.exit_code_of(outcome).to_string() +
        " args=" +
        cs_dump(case.0) +
        " err=" +
        cs_dump(err),
    )
    assert_true(
      model.calls[0] == 0,
      msg="zero model calls for rejected source base: " +
        model.calls[0].to_string(),
    )
    assert_true(
      cs_lines_contain(err, case.1),
      msg="diagnostic names " + case.1 + ": " + cs_dump(err),
    )
    assert_true(
      !cs_lines_contain(err, "pass") && !cs_lines_contain(err, "user:pass"),
      msg="credential must never be echoed: " + cs_dump(err),
    )
    let mut wrote_artifact = false
    for (path, _content) in files {
      if path.has_prefix("wiki/") || path == ".moonwiki/state.json" {
        wrote_artifact = true
      }
    }
    assert_true(!wrote_artifact, msg="no artifact written on rejected base")
  }
}

///|
test "cp: remote links end-to-end persist base+commit, validate offline strict/default, and reject non-git no-commit" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let model = cs_model("remote")
  let session = cs_open(cs_git(), model)
  let (io, _out, err) = @cli.capturing_stdio()
  let gen = @cli.run_generate_persist_fake(
    cs_generate_flags([
      "mw", "generate", "https://example.com/org/repo", "--commit", "abc123", "--out",
      "wiki", "--model", "model-x", "--provider", "openai-compatible", "--source-links",
      "remote", "--source-base", "https://code.example.com/org/repo/",
    ]),
    session,
    fs,
    io,
  )
  assert_true(
    @cli.exit_code_of(gen) == 0,
    msg="remote generate exits 0, got " +
      @cli.exit_code_of(gen).to_string() +
      " err=" +
      cs_dump(err),
  )
  assert_true(model.calls[0] > 0, msg="remote generate called the model")
  let page = match cs_find(files, "wiki/architecture/packages/a/a.md") {
    Some(content) => content
    None => abort("remote page a missing")
  }
  assert_true(
    page.contains("](https://code.example.com/org/repo/abc123/") &&
    page.contains("#L"),
    msg="remote links use <base>/<commit>/<path>#Lx-Ly: " + page,
  )
  assert_true(
    !page.contains("](../") &&
    !page.contains("](https://code.example.com/org/repo//"),
    msg="no relative or double-slash links: " + page,
  )
  let state_text = match cs_find(files, ".moonwiki/state.json") {
    Some(content) => content
    None => abort("state missing after remote generate")
  }
  let expected_policy = "\"citation_policy\":{\"mode\":\"remote\",\"output_dir_depth\":1," +
    "\"remote_base\":\"https://code.example.com/org/repo\",\"resolved_commit\":\"abc123\"," +
    "\"min_source_citation_ratio_bps\":6000}"
  assert_true(
    state_text.contains(expected_policy),
    msg="state records normalized base + resolved commit: " + state_text,
  )
  assert_true(!state_text.contains("pass"), msg="no credential in state")
  // Offline validate (default and strict) re-runs the remote audit from the
  // persisted policy without touching the network.
  let (def_code, _def_out, def_err) = cs_run_validate(fs, session, [
    "mw", "validate", ".", "--out", "wiki",
  ])
  assert_true(
    def_code == 0,
    msg="default offline remote validate exits 0, got " +
      def_code.to_string() +
      " err=" +
      cs_dump(def_err),
  )
  let (strict_code, _strict_out, strict_err) = cs_run_validate(fs, session, [
    "mw", "validate", ".", "--out", "wiki", "--strict",
  ])
  assert_true(
    strict_code == 0,
    msg="strict offline remote validate exits 0, got " +
      strict_code.to_string() +
      " err=" +
      cs_dump(strict_err),
  )
  assert_true(
    !cs_lines_contain(strict_err, "citation policy missing"),
    msg="policy present: no fallback warning: " + cs_dump(strict_err),
  )
  session.close()
  // Mark the page as manually edited (so incremental invalidation triggers)
  // then update with the same remote policy and --force.
  cs_set_file(
    files,
    "wiki/architecture/packages/a/a.md",
    page + "\nmanual note\n",
  )
  let upd_model = cs_model("remoteupd")
  let upd_session = cs_open(cs_git(), upd_model)
  let (uio, _uout, uerr) = @cli.capturing_stdio()
  let upd = @cli.run_update_persist_fake(
    cs_update_flags([
      "mw", "update", "https://example.com/org/repo", "--commit", "abc123", "--model",
      "model-x", "--provider", "openai-compatible", "--source-links", "remote", "--source-base",
      "https://code.example.com/org/repo", "--force",
    ]),
    upd_session,
    fs,
    uio,
  )
  assert_true(
    @cli.exit_code_of(upd) == 0,
    msg="remote update exits 0, got " +
      @cli.exit_code_of(upd).to_string() +
      " err=" +
      cs_dump(uerr),
  )
  let page_after = match cs_find(files, "wiki/architecture/packages/a/a.md") {
    Some(content) => content
    None => abort("remote page a missing after update")
  }
  assert_true(
    page_after.contains("Body remoteupd ") &&
    page_after.contains("](https://code.example.com/org/repo/abc123/"),
    msg="update refreshed remote page: " + page_after,
  )
  let state_after_update = match cs_find(files, ".moonwiki/state.json") {
    Some(content) => content
    None => abort("state missing after remote update")
  }
  assert_true(
    state_after_update.contains(expected_policy),
    msg="update keeps the remote citation policy: " + state_after_update,
  )
  let (upd_strict_code, _o, upd_strict_err) = cs_run_validate(fs, upd_session, [
    "mw", "validate", ".", "--out", "wiki", "--strict",
  ])
  assert_true(
    upd_strict_code == 0,
    msg="strict validate after remote update exits 0, got " +
      upd_strict_code.to_string() +
      " err=" +
      cs_dump(upd_strict_err),
  )
  upd_session.close()

  // Non-git local snapshot (commit=None) with remote links fails before any
  // model call, without fabricating a commit or writing artifacts.
  let (fs2, files2, _dirs2) = @cli.fake_file_system()
  let ng_model = cs_model("ng")
  let ng_session = cs_open(cs_git(), ng_model)
  let (io2, _out2, err2) = @cli.capturing_stdio()
  let ng = @cli.run_generate_persist_fake(
    cs_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--source-links", "remote", "--source-base", "https://code.example.com/org/repo",
    ]),
    ng_session,
    fs2,
    io2,
  )
  assert_true(
    @cli.exit_code_of(ng) == 2,
    msg="non-git remote generate exits 2, got " +
      @cli.exit_code_of(ng).to_string() +
      " err=" +
      cs_dump(err2),
  )
  assert_true(
    ng_model.calls[0] == 0,
    msg="non-git remote generate makes zero model calls",
  )
  assert_true(
    cs_lines_contain(err2, "resolved commit"),
    msg="diagnostic names the missing resolved commit: " + cs_dump(err2),
  )
  assert_true(
    cs_find(files2, ".moonwiki/state.json") == None,
    msg="no state written when remote has no commit",
  )
  ng_session.close()
}

///|
test "cp: manual edit lifecycle preserves edit, validate hints exit 6, update --force recovers" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let model = cs_model("gen")
  let session = cs_open(cs_git(), model)
  let (gen_code, _gen_out, gen_err) = cs_generate_clean(fs, session, [
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
  ])
  assert_true(gen_code == 0, msg="generate exits 0, err=" + cs_dump(gen_err))
  let page_path = "wiki/architecture/packages/a/a.md"
  let original = match cs_find(files, page_path) {
    Some(content) => content
    None => abort("page a missing")
  }
  let tokens = cs_collect_citations(original)
  assert_true(tokens.length() > 0, msg="page has citations")
  let token = tokens[0]
  let (label, href) = cs_token_parts(token)
  let path = cs_label_path(label)
  let tampered = original.replace_all(
    old=token,
    new="[" + path + ":L9-L9](" + href + ")",
  )
  assert_true(tampered != original, msg="tamper applied")
  cs_set_file(files, page_path, tampered)
  // validate fails with exit 6 and prints the actionable --force hint.
  let (v_code, _v_out, v_err) = cs_run_validate(fs, session, [
    "mw", "validate", ".", "--out", "wiki",
  ])
  assert_true(
    v_code == 6,
    msg="validate after manual edit exits 6, got " +
      v_code.to_string() +
      " err=" +
      cs_dump(v_err),
  )
  assert_true(
    cs_lines_contain(v_err, "error: citation:"),
    msg="citation diagnostic kept: " + cs_dump(v_err),
  )
  assert_true(
    cs_lines_contain(
      v_err, "hint: run mw update --force to regenerate preserved manual pages",
    ),
    msg="actionable hint present: " + cs_dump(v_err),
  )
  session.close()
  // update without --force preserves the manual edit and marks pending.
  let keep_model = cs_model("keep")
  let keep_session = cs_open(cs_git(), keep_model)
  let (io1, _out1, err1) = @cli.capturing_stdio()
  let kept = @cli.run_update_persist_fake(
    cs_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
    ]),
    keep_session,
    fs,
    io1,
  )
  assert_true(
    @cli.exit_code_of(kept) == 0,
    msg="non-forced update exits 0, got " +
      @cli.exit_code_of(kept).to_string() +
      " err=" +
      cs_dump(err1),
  )
  assert_true(
    cs_lines_contain(err1, "manual edit preserved"),
    msg="preservation warning present: " + cs_dump(err1),
  )
  assert_true(
    match cs_find(files, page_path) {
      Some(content) => content == tampered
      None => false
    },
    msg="manual edit preserved on disk",
  )
  let state_kept = match cs_find(files, ".moonwiki/state.json") {
    Some(content) => content
    None => abort("state missing after preserved update")
  }
  assert_true(
    state_kept.contains("\"status\":\"pending\"") &&
    state_kept.contains("\"pending_regeneration\":true"),
    msg="manual page marked pending_regeneration: " + state_kept,
  )
  let (v2_code, _v2_out, _v2_err) = cs_run_validate(fs, keep_session, [
    "mw", "validate", ".", "--out", "wiki",
  ])
  assert_true(v2_code == 6, msg="validate still fails before --force")
  keep_session.close()
  // update --force regenerates the page and validate/strict pass.
  let forced_model = cs_model("forced2")
  let forced_session = cs_open(cs_git(), forced_model)
  let (io2, _out2, err2) = @cli.capturing_stdio()
  let forced = @cli.run_update_persist_fake(
    cs_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--force",
    ]),
    forced_session,
    fs,
    io2,
  )
  assert_true(
    @cli.exit_code_of(forced) == 0,
    msg="forced update exits 0, got " +
      @cli.exit_code_of(forced).to_string() +
      " err=" +
      cs_dump(err2),
  )
  assert_true(forced_model.calls[0] > 0, msg="forced update called the model")
  let refreshed = match cs_find(files, page_path) {
    Some(content) => content
    None => abort("page a missing after forced update")
  }
  assert_true(
    refreshed != tampered && refreshed.contains("Body forced2 "),
    msg="forced update regenerated the page",
  )
  let (v3_code, _v3_out, v3_err) = cs_run_validate(fs, forced_session, [
    "mw", "validate", ".", "--out", "wiki", "--strict",
  ])
  assert_true(
    v3_code == 0,
    msg="strict validate after --force exits 0, got " +
      v3_code.to_string() +
      " err=" +
      cs_dump(v3_err),
  )
  forced_session.close()
}

///|
test "cp: legacy flat wiki layout warns (never deletes) and records legacy_layout_detected" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let legacy = "---\ngenerated_at: 1970-01-01T00:00:00Z\nsources: []\n---\n\n# Old Overview\n\nlegacy body\n"
  files.push(("wiki/overview.md", legacy))
  let model = cs_model("gen")
  let session = cs_open(cs_git(), model)
  let (gen_code, _gen_out, gen_err) = cs_generate_clean(fs, session, [
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
  ])
  assert_true(gen_code == 0, msg="generate exits 0: " + cs_dump(gen_err))
  assert_true(
    cs_lines_contain(
      gen_err, "warning: legacy flat wiki layout detected at wiki (1 top-level content Markdown file(s))",
    ),
    msg="legacy generate warning: " + cs_dump(gen_err),
  )
  assert_true(
    match cs_find(files, "wiki/overview.md") {
      Some(content) => content == legacy
      None => false
    },
    msg="legacy file left untouched by generate",
  )
  let report = match cs_find(files, "wiki/report.json") {
    Some(content) => content
    None => abort("report.json missing")
  }
  assert_true(
    report.contains("\"legacy_layout_detected\":true"),
    msg="report records legacy_layout_detected true: " + report,
  )
  let coverage = match cs_find(files, "wiki/coverage.json") {
    Some(content) => content
    None => abort("coverage.json missing")
  }
  assert_true(
    coverage.contains("\"legacy_layout_detected\":true"),
    msg="coverage.json records legacy_layout_detected true",
  )
  // validate and update also warn and keep the file untouched.
  let (v_code, _v_out, v_err) = cs_run_validate(fs, session, [
    "mw", "validate", ".", "--out", "wiki",
  ])
  assert_true(v_code == 0 || v_code == 6, msg="validate ran")
  assert_true(
    cs_lines_contain(v_err, "legacy flat wiki layout detected at wiki"),
    msg="validate legacy warning: " + cs_dump(v_err),
  )
  assert_true(
    match cs_find(files, "wiki/overview.md") {
      Some(content) => content == legacy
      None => false
    },
    msg="legacy file left untouched by validate",
  )
  session.close()
  let upd_session = cs_open(cs_git(), cs_model("upd"))
  let (uo, _uout, uerr) = @cli.capturing_stdio()
  let upd = @cli.run_update_persist_fake(
    cs_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
    ]),
    upd_session,
    fs,
    uo,
  )
  assert_true(
    @cli.exit_code_of(upd) == 0,
    msg="update exits 0, got err=" + cs_dump(uerr),
  )
  assert_true(
    cs_lines_contain(uerr, "legacy flat wiki layout detected at wiki"),
    msg="update legacy warning: " + cs_dump(uerr),
  )
  assert_true(
    match cs_find(files, "wiki/overview.md") {
      Some(content) => content == legacy
      None => false
    },
    msg="legacy file left untouched by update",
  )
  upd_session.close()
}

///|
test "cp: new nested layout emits no legacy warning and reports legacy_layout_detected false" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let session = cs_open(cs_git(), cs_model("new"))
  let (code, _out, err) = cs_generate_clean(fs, session, [
    "mw", "generate", ".", "--out", "wiki/v2", "--model", "model-x", "--provider",
    "openai-compatible",
  ])
  assert_true(code == 0, msg="generate exits 0: " + cs_dump(err))
  assert_true(
    !cs_lines_contain(err, "legacy flat wiki layout"),
    msg="no legacy warning on clean nested layout: " + cs_dump(err),
  )
  let report = match cs_find(files, "wiki/v2/report.json") {
    Some(content) => content
    None => abort("report.json missing")
  }
  assert_true(
    report.contains("\"legacy_layout_detected\":false"),
    msg="report records legacy_layout_detected false",
  )
  let coverage = match cs_find(files, "wiki/v2/coverage.json") {
    Some(content) => content
    None => abort("coverage.json missing")
  }
  assert_true(
    coverage.contains("\"legacy_layout_detected\":false"),
    msg="coverage.json records legacy_layout_detected false",
  )
  let state = match cs_find(files, ".moonwiki/state.json") {
    Some(content) => content
    None => abort("state missing")
  }
  assert_true(
    state.contains("\"output_dir_depth\":2") &&
    state.contains("\"mode\":\"relative\""),
    msg="state records the actual output depth: " + state,
  )
  let (v_code, _v_out, v_err) = cs_run_validate(fs, session, [
    "mw", "validate", ".", "--out", "wiki/v2", "--strict",
  ])
  assert_true(
    v_code == 0,
    msg="strict validate uses the persisted output depth and exits 0, got " +
      v_code.to_string() +
      " err=" +
      cs_dump(v_err),
  )
  session.close()
}

///|
test "cp: old state without citation_policy fails closed on remote-shaped pages" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let session = cs_open(cs_git(), cs_model("gen"))
  let (gen_code, _o, gen_err) = cs_generate_clean(fs, session, [
    "mw", "generate", "https://example.com/org/repo", "--commit", "abc123", "--out",
    "wiki", "--model", "model-x", "--provider", "openai-compatible", "--source-links",
    "remote", "--source-base", "https://code.example.com/org/repo",
  ])
  assert_true(gen_code == 0, msg="remote generate exit 0: " + cs_dump(gen_err))
  let state0 = match cs_find(files, ".moonwiki/state.json") {
    Some(content) => content
    None => abort("state missing")
  }
  let policy_json = ",\"citation_policy\":{\"mode\":\"remote\",\"output_dir_depth\":1,\"remote_base\":\"https://code.example.com/org/repo\",\"resolved_commit\":\"abc123\",\"min_source_citation_ratio_bps\":6000}"
  let legacy_state = state0.replace_all(old=policy_json, new="")
  assert_true(
    legacy_state != state0,
    msg="state carried the remote policy to strip: " + state0,
  )
  cs_set_file(files, ".moonwiki/state.json", legacy_state)
  let (v_code, _v_out, v_err) = cs_run_validate(fs, session, [
    "mw", "validate", ".", "--out", "wiki",
  ])
  assert_true(
    v_code == 6,
    msg="old state remote-shaped pages fail closed exit 6, got " +
      v_code.to_string() +
      " err=" +
      cs_dump(v_err),
  )
  assert_true(
    cs_lines_contain(v_err, "error: citation:") &&
    cs_lines_contain(v_err, "citation_mismatch"),
    msg="fail closed as citation_mismatch: " + cs_dump(v_err),
  )
  assert_true(
    cs_lines_contain(
      v_err, "warning: citation policy missing in state; inferred resolver from page shape; regenerate or update state",
    ),
    msg="fallback warning still visible: " + cs_dump(v_err),
  )
  session.close()
}

///|
test "cp: old state missing citation_policy warns on stderr and JSON and falls back to inference" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let session = cs_open(cs_git(), cs_model("gen"))
  let (gen_code, _o, gen_err) = cs_generate_clean(fs, session, [
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
  ])
  assert_true(gen_code == 0, msg="generate exits 0: " + cs_dump(gen_err))
  let state0 = match cs_find(files, ".moonwiki/state.json") {
    Some(content) => content
    None => abort("state missing")
  }
  let policy_json = ",\"citation_policy\":{\"mode\":\"relative\",\"output_dir_depth\":1,\"remote_base\":null,\"resolved_commit\":null,\"min_source_citation_ratio_bps\":6000}"
  let legacy_state = state0.replace_all(old=policy_json, new="")
  assert_true(legacy_state != state0, msg="state carried a policy to strip")
  cs_set_file(files, ".moonwiki/state.json", legacy_state)
  let warning = "citation policy missing in state; inferred resolver from page shape; regenerate or update state"
  let (v_code, _v_out, v_err) = cs_run_validate(fs, session, [
    "mw", "validate", ".", "--out", "wiki",
  ])
  assert_true(
    v_code == 0,
    msg="old state fallback validate exits 0, got " +
      v_code.to_string() +
      " err=" +
      cs_dump(v_err),
  )
  assert_true(
    cs_lines_contain(v_err, "warning: " + warning),
    msg="stderr warning present: " + cs_dump(v_err),
  )
  let (jio, jout, jerr) = @cli.capturing_stdio()
  let (joutcome, _jlines) = @cli.run_validate_json_capture(
    cs_validate_flags(["mw", "validate", ".", "--out", "wiki", "--json"]),
    fs,
    session,
    jio,
  )
  assert_true(
    @cli.exit_code_of(joutcome) == 0,
    msg="json validate exits 0, err=" + cs_dump(jerr),
  )
  assert_true(
    cs_lines_contain(jout, "\"warnings\":[\"" + warning + "\"]"),
    msg="JSON additive warnings carries the stable text: " + cs_dump(jout),
  )
  assert_true(
    cs_lines_contain(jerr, "warning: " + warning),
    msg="json stderr warning present: " + cs_dump(jerr),
  )
  session.close()
}
