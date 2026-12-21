// CLI integration tests for the ADR-017 source-citation-ratio gate.
//
// Fixture: one package `pkg` with 12 source files (`pkg/src/*.mbt`) and 7
// documentation files (`pkg/docs/*.md`).
//
// ADR-014 C2: the Module page now gets the system-injected file diagram whose
// real evidence anchors are the first-line chunks of the page scope (the 7
// docs + 5 sources in path order, 12 files), so those citations count in the
// ADR-017 metrics too. The model cites the 12 source + 7 docs ids (19) and the
// system diagram adds 12 (5 source + 7 non-source): aggregate 17 source out of
// 31 valid citations (5483 bps), still below the 60% default and above 0.5.

///|
fn cgc_file(path : String, content : String) -> @spi.FakeFile {
  @spi.FakeFile::{ path, content: @encoding/utf8.encode(content).to_array(), }
}

///|
fn cgc_fixture_files() -> Array[@spi.FakeFile] {
  let files : Array[@spi.FakeFile] = [
    // ADR-019 C0 fixture migration: empty-language FakeGit entries are no
    // longer dropped, so an empty manifest keeps the manifest unchunked
    // (`empty-text` skip) and preserves the exact 17/31 = 5483 bps boundary
    // fixture (7 docs + 5 source system-diagram anchors).
    cgc_file("pkg/moon.mod", ""),
  ]
  let mut i = 1
  while i <= 12 {
    let n = i.to_string()
    files.push(
      cgc_file(
        "pkg/src/cgc_src_" + n + ".mbt",
        "pub fn cgc_src_" + n + "() -> Int { " + n + " }\n",
      ),
    )
    i = i + 1
  }
  i = 1
  while i <= 7 {
    let n = i.to_string()
    files.push(
      cgc_file(
        "pkg/docs/doc_" + n + ".md",
        "# Doc " + n + "\n\nOffline documentation section " + n + ".\n",
      ),
    )
    i = i + 1
  }
  files
}

///|
fn cgc_git() -> @spi.FakeGitAccess {
  match @spi.FakeGitAccess::make(cgc_fixture_files(), None, None) {
    Ok(g) => g
    Err(e) => abort("cgc fixture git: " + e.message())
  }
}

///|
fn cgc_caps() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 100000,
    max_output_tokens: 10000,
    context_window: 100000,
    supports_tools: false,
    supports_structured_output: false,
  }
}

///|
fn cgc_emb_caps() -> @spi.EmbeddingCapabilities {
  @spi.EmbeddingCapabilities::{
    max_batch_size: 64,
    max_dimensions: 1024,
    supports_normalization: true,
  }
}

///|
fn cgc_claim_ids(user : String) -> Array[String] {
  let out : Array[String] = []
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
    if id.length() == 0 {
      continue
    }
    if !(path.has_prefix("pkg/src/") || path.has_prefix("pkg/docs/")) {
      continue
    }
    let mut seen = false
    for existing in out {
      if existing == id {
        seen = true
        break
      }
    }
    if !seen {
      out.push(id)
    }
  }
  out
}

///|
fn cgc_pad() -> String {
  let buf = StringBuilder()
  let mut i = 0
  while i < 3000 {
    buf.write_char('x')
    i = i + 1
  }
  buf.to_string()
}

///|
fn cgc_all_sections() -> Array[String] {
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
fn cgc_page_json(user : String) -> String {
  let ids = cgc_claim_ids(user)
  let pad = cgc_pad()
  let buf = StringBuilder()
  buf.write_string(
    "{\"schema_version\":1,\"page_id\":\"pkg\",\"confidence\":\"high\",\"blocks\":[",
  )
  buf.write_string("{\"type\":\"heading\",\"level\":1,\"text\":\"Module\"},")
  buf.write_string("{\"type\":\"toc\"}")
  let mut i = 0
  while i < ids.length() {
    buf.write_string(
      ",{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"Fact " +
      i.to_string() +
      ".\",\"evidence_ids\":[\"" +
      ids[i] +
      "\"]}",
    )
    i = i + 1
  }
  let sections = cgc_all_sections()
  let mut si = 0
  while si < sections.length() {
    buf.write_string(
      ",{\"type\":\"heading\",\"level\":2,\"text\":\"" +
      sections[si] +
      "\"},{\"type\":\"paragraph\",\"text\":\"" +
      pad +
      "\"}",
    )
    si = si + 1
  }
  buf.write_string("]}")
  buf.to_string()
}

///|
struct CgcJsonModel {
  caps : @spi.ModelCapabilities
  calls : Array[Int32]
}

///|
fn CgcJsonModel::make() -> CgcJsonModel {
  CgcJsonModel::{ caps: cgc_caps(), calls: [0], }
}

///|
impl @spi.ModelProvider for CgcJsonModel with fn capabilities(
  self : CgcJsonModel,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for CgcJsonModel with fn[T : @spi.CancellationToken] complete(
  self : CgcJsonModel,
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
  let usage = match @spi.Usage::make(100, 50, 150) {
    Ok(u) => u
    Err(e) => return Err(e)
  }
  Ok(
    @spi.ModelResponse::make(
      cgc_page_json(user),
      @spi.FinishReason::Stop,
      usage,
      false,
    ),
  )
}

///|
fn cgc_open(
  git : @spi.FakeGitAccess,
  model : CgcJsonModel,
) -> @session.Session[
  @spi.FakeGitAccess,
  CgcJsonModel,
  @spi.RecordingEmbeddingProvider,
] {
  @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git,
    model,
    @spi.RecordingEmbeddingProvider::make(cgc_emb_caps(), []),
  )
}

///|
fn cgc_generate_flags(args : Array[String]) -> @cli.GenerateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Generate(f)) => f
    Ok(_) => abort("expected Generate command")
    Err(e) => abort("parse generate: " + e)
  }
}

///|
fn cgc_validate_flags(args : Array[String]) -> @cli.ValidateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Validate(f)) => f
    Ok(_) => abort("expected Validate command")
    Err(e) => abort("parse validate: " + e)
  }
}

///|
fn cgc_has(lines : Array[String], needle : String) -> Bool {
  for line in lines {
    if line.contains(needle) {
      return true
    }
  }
  false
}

///|
fn cgc_dump(lines : Array[String]) -> String {
  let mut out = ""
  for line in lines {
    out = out + line + " | "
  }
  out
}

///|
fn cgc_has_file(files : Array[(String, String)], suffix : String) -> Bool {
  for (path, _content) in files {
    if path.has_suffix(suffix) {
      return true
    }
  }
  false
}

///|
fn cgc_run_validate(
  fs : @cli.FakeFileSystem,
  git : @spi.FakeGitAccess,
  model : CgcJsonModel,
  args : Array[String],
) -> (Int32, Array[String], Array[String]) {
  let (io, out, err) = @cli.capturing_stdio()
  let session = cgc_open(git, model)
  let outcome = @cli.run_validate_fake(
    cgc_validate_flags(args),
    fs,
    session,
    io,
  )
  session.close()
  (@cli.exit_code_of(outcome), out, err)
}

///|
fn cgc_find(files : Array[(String, String)], path : String) -> String? {
  for (candidate, content) in files {
    if candidate == path {
      return Some(content)
    }
  }
  None
}

///|
test "cgc: ADR-017 CLI gate blocks by default, exit 6, no artifacts; 0 disables; invalid exit 2" {
  // Invalid value is an entry error (exit 2): no model call, no artifacts.
  let (fs_bad, files_bad, _d1) = @cli.fake_file_system()
  let model_bad = CgcJsonModel::make()
  let (io_bad, _out_bad, err_bad) = @cli.capturing_stdio()
  let session_bad = cgc_open(cgc_git(), model_bad)
  let outcome_bad = @cli.run_generate_persist_fake(
    cgc_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--min-source-citation-ratio", "1.5",
    ]),
    session_bad,
    fs_bad,
    io_bad,
  )
  assert_true(
    @cli.exit_code_of(outcome_bad) == 2,
    msg="invalid ratio exits 2, got " +
      @cli.exit_code_of(outcome_bad).to_string() +
      " err=" +
      cgc_dump(err_bad),
  )
  assert_true(model_bad.calls[0] == 0, msg="invalid ratio makes no model call")
  assert_true(files_bad.length() == 0, msg="invalid ratio writes nothing")
  session_bad.close()

  // ADR-022 default: the 0.6 source-ratio threshold is advisory; trusted
  // pages publish with a quality warning instead of losing all artifacts.
  let (fs_def, files_def, _d2) = @cli.fake_file_system()
  let model_def = CgcJsonModel::make()
  let (io_def, _out_def, err_def) = @cli.capturing_stdio()
  let session_def = cgc_open(cgc_git(), model_def)
  let outcome_def = @cli.run_generate_persist_fake(
    cgc_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible",
    ]),
    session_def,
    fs_def,
    io_def,
  )
  assert_true(
    @cli.exit_code_of(outcome_def) == 0,
    msg="default advisory gate exits 0, got " +
      @cli.exit_code_of(outcome_def).to_string() +
      " err=" +
      cgc_dump(err_def),
  )
  assert_true(
    cgc_has(err_def, "quality warning: citation_source_ratio_low at aggregate:"),
    msg="advisory gate diagnostic: " + cgc_dump(err_def),
  )
  assert_true(
    cgc_has(err_def, "threshold_bps=6000") &&
    cgc_has(err_def, "numerator=17") &&
    cgc_has(err_def, "denominator=31"),
    msg="diagnostic carries aggregate numbers: " + cgc_dump(err_def),
  )
  assert_true(
    !cgc_has(err_def, "pkg/src/") && !cgc_has(err_def, "pkg/docs/"),
    msg="diagnostic leaks no paths: " + cgc_dump(err_def),
  )
  assert_true(
    cgc_has_file(files_def, "wiki/report.json"),
    msg="advisory gate publishes artifacts",
  )
  session_def.close()

  // ADR-022 strict-quality restores the blocking gate: exit 6, no artifacts.
  let (fs_strict, files_strict, _ds) = @cli.fake_file_system()
  let model_strict = CgcJsonModel::make()
  let (io_strict, _out_strict, err_strict) = @cli.capturing_stdio()
  let session_strict = cgc_open(cgc_git(), model_strict)
  let outcome_strict = @cli.run_generate_persist_fake(
    cgc_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--strict-quality",
    ]),
    session_strict,
    fs_strict,
    io_strict,
  )
  assert_true(
    @cli.exit_code_of(outcome_strict) == 6,
    msg="--strict-quality blocks with exit 6, got " +
      @cli.exit_code_of(outcome_strict).to_string() +
      " err=" +
      cgc_dump(err_strict),
  )
  assert_true(
    cgc_has(err_strict, "citation_source_ratio_low at aggregate:"),
    msg="strict aggregate gate diagnostic: " + cgc_dump(err_strict),
  )
  assert_true(
    !cgc_has(err_strict, "pkg/src/") && !cgc_has(err_strict, "pkg/docs/"),
    msg="strict diagnostic leaks no paths: " + cgc_dump(err_strict),
  )
  assert_true(
    files_strict.length() == 0,
    msg="strict blocked run publishes no artifacts",
  )
  session_strict.close()

  // CLI 0 explicitly disables the gate; 0.5 (trusted CLI) also passes.
  let (fs_zero, files_zero, _d3) = @cli.fake_file_system()
  let model_zero = CgcJsonModel::make()
  let (io_zero, _out_zero, err_zero) = @cli.capturing_stdio()
  let session_zero = cgc_open(cgc_git(), model_zero)
  let outcome_zero = @cli.run_generate_persist_fake(
    cgc_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--min-source-citation-ratio", "0",
    ]),
    session_zero,
    fs_zero,
    io_zero,
  )
  assert_true(
    @cli.exit_code_of(outcome_zero) == 0,
    msg="--min-source-citation-ratio 0 disables the gate, got " +
      @cli.exit_code_of(outcome_zero).to_string() +
      " err=" +
      cgc_dump(err_zero),
  )
  assert_true(
    cgc_has_file(files_zero, "wiki/report.json"),
    msg="disabled gate publishes report.json",
  )
  let report = match cgc_find(files_zero, "wiki/report.json") {
    Some(content) => content
    None => abort("report.json missing")
  }
  assert_true(
    report.contains(
      "\"gate\":{\"threshold_bps\":0,\"eligible_pages\":1,\"exempt_pages\":0,\"numerator\":17,\"denominator\":31,\"ratio_bps\":5483,\"waived\":false,\"passed\":true,\"code\":\"\"}",
    ),
    msg=report,
  )
  session_zero.close()

  let (fs_half, files_half, _d4) = @cli.fake_file_system()
  let model_half = CgcJsonModel::make()
  let (io_half, _out_half, err_half) = @cli.capturing_stdio()
  let session_half = cgc_open(cgc_git(), model_half)
  let outcome_half = @cli.run_generate_persist_fake(
    cgc_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--min-source-citation-ratio", "0.5",
    ]),
    session_half,
    fs_half,
    io_half,
  )
  assert_true(
    @cli.exit_code_of(outcome_half) == 0,
    msg="CLI 0.5 passes the 5483 bps fixture, got " +
      @cli.exit_code_of(outcome_half).to_string() +
      " err=" +
      cgc_dump(err_half),
  )
  assert_true(
    cgc_has_file(files_half, "wiki/report.json"),
    msg="0.5 run publishes a report",
  )
  session_half.close()
}

///|
test "cgc: ADR-017 repo config may only strengthen the gate; CLI wins" {
  // Repo config 0.8 takes effect when the CLI flag is absent.
  let (fs_cfg, files_cfg, _d1) = @cli.fake_file_system()
  files_cfg.push(
    (".moonwiki.toml", "[quality]\nmin_source_citation_ratio = 0.8\n"),
  )
  let model_cfg = CgcJsonModel::make()
  let (io_cfg, _out_cfg, err_cfg) = @cli.capturing_stdio()
  let flags_cfg = @cli.resolve_generate_trusted_flags_fake(
    cgc_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--strict-quality",
    ]),
    fs_cfg,
    io_cfg,
  )
  let session_cfg = cgc_open(cgc_git(), model_cfg)
  let outcome_cfg = @cli.run_generate_persist_fake(
    flags_cfg, session_cfg, fs_cfg, io_cfg,
  )
  assert_true(
    @cli.exit_code_of(outcome_cfg) == 6,
    msg="config 0.8 blocks the 5483 bps fixture, got " +
      @cli.exit_code_of(outcome_cfg).to_string() +
      " err=" +
      cgc_dump(err_cfg),
  )
  assert_true(
    cgc_has(err_cfg, "threshold_bps=8000"),
    msg="repo config 0.8 reached the gate: " + cgc_dump(err_cfg),
  )
  session_cfg.close()

  // CLI 0 wins over the repository 0.8 config and disables the gate.
  let (fs_win, files_win, _d2) = @cli.fake_file_system()
  files_win.push(
    (".moonwiki.toml", "[quality]\nmin_source_citation_ratio = 0.8\n"),
  )
  let model_win = CgcJsonModel::make()
  let (io_win, _out_win, err_win) = @cli.capturing_stdio()
  let flags_win = @cli.resolve_generate_trusted_flags_fake(
    cgc_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--min-source-citation-ratio", "0",
    ]),
    fs_win,
    io_win,
  )
  let session_win = cgc_open(cgc_git(), model_win)
  let outcome_win = @cli.run_generate_persist_fake(
    flags_win, session_win, fs_win, io_win,
  )
  assert_true(
    @cli.exit_code_of(outcome_win) == 0,
    msg="CLI 0 wins over repo config 0.8, got " +
      @cli.exit_code_of(outcome_win).to_string() +
      " err=" +
      cgc_dump(err_win),
  )
  assert_true(cgc_has_file(files_win, "wiki/report.json"), msg="report written")
  session_win.close()

  // Repo config 0.5 is ignored with a warning and cannot weaken the 0.6
  // default: the run still blocks at threshold_bps=6000.
  let (fs_weak, files_weak, _d3) = @cli.fake_file_system()
  files_weak.push(
    (".moonwiki.toml", "[quality]\nmin_source_citation_ratio = 0.5\n"),
  )
  let model_weak = CgcJsonModel::make()
  let (io_weak, _out_weak, err_weak) = @cli.capturing_stdio()
  let flags_weak = @cli.resolve_generate_trusted_flags_fake(
    cgc_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--strict-quality",
    ]),
    fs_weak,
    io_weak,
  )
  let session_weak = cgc_open(cgc_git(), model_weak)
  let outcome_weak = @cli.run_generate_persist_fake(
    flags_weak, session_weak, fs_weak, io_weak,
  )
  assert_true(
    @cli.exit_code_of(outcome_weak) == 6,
    msg="weak repo config cannot disable the gate, got " +
      @cli.exit_code_of(outcome_weak).to_string() +
      " err=" +
      cgc_dump(err_weak),
  )
  assert_true(
    cgc_has(err_weak, "min_source_citation_ratio") &&
    cgc_has(err_weak, "ignored"),
    msg="below-0.60 repository config warning: " + cgc_dump(err_weak),
  )
  assert_true(
    cgc_has(err_weak, "threshold_bps=6000"),
    msg="default 0.6 still applies: " + cgc_dump(err_weak),
  )
  session_weak.close()
}

///|
test "cgc: ADR-017 validate --strict re-runs the gate; default validate unchanged; CLI override" {
  // Generate a clean wiki with the gate disabled (this fixture's 5483 bps
  // would otherwise trip the default). This also seeds the IR sidecars.
  let (fs, files, _dirs) = @cli.fake_file_system()
  let model = CgcJsonModel::make()
  let (io, _out, err) = @cli.capturing_stdio()
  let session = cgc_open(cgc_git(), model)
  let gen = @cli.run_generate_persist_fake(
    cgc_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--min-source-citation-ratio", "0",
    ]),
    session,
    fs,
    io,
  )
  assert_true(
    @cli.exit_code_of(gen) == 0,
    msg="seed generate exits 0, got " +
      @cli.exit_code_of(gen).to_string() +
      " err=" +
      cgc_dump(err),
  )
  assert_true(
    cgc_has_file(files, "wiki/report.json"),
    msg="seed report written",
  )
  let mut has_ir = false
  for (path, _content) in files {
    if path.has_prefix(".moonwiki/ir/") && path.has_suffix(".json") {
      has_ir = true
    }
  }
  assert_true(has_ir, msg="IR sidecar written")
  session.close()

  // ADR-016/017: state now persists citation_policy (including the threshold
  // the seed run used, 0 = disabled), and validate strict prefers it. To keep
  // exercising the historical pre-policy fallback (default 6000), strip the
  // policy from the seeded state, mimicking an old workspace.
  let policy_json = ",\"citation_policy\":{\"mode\":\"relative\",\"output_dir_depth\":1,\"remote_base\":null,\"resolved_commit\":null,\"min_source_citation_ratio_bps\":0}"
  let mut si = 0
  while si < files.length() {
    if files[si].0 == ".moonwiki/state.json" {
      let stripped = files[si].1.replace_all(old=policy_json, new="")
      assert_true(
        stripped != files[si].1,
        msg="seed state carried citation_policy",
      )
      files[si] = (files[si].0, stripped)
    }
    si = si + 1
  }

  // Default (non-strict) validate behaviour is unchanged: exit 0 despite the
  // ratio being below the default threshold.
  let (normal_code, normal_out, normal_err) = cgc_run_validate(
    fs,
    cgc_git(),
    CgcJsonModel::make(),
    ["mw", "validate", ".", "--out", "wiki"],
  )
  assert_true(
    normal_code == 0,
    msg="default validate unchanged (exit 0), got " +
      normal_code.to_string() +
      " err=" +
      cgc_dump(normal_err),
  )
  assert_true(cgc_has(normal_out, "is_ok: true"), msg=cgc_dump(normal_out))

  // Strict validate runs the aggregate gate with the default 6000 threshold.
  let (strict_code, strict_out, strict_err) = cgc_run_validate(
    fs,
    cgc_git(),
    CgcJsonModel::make(),
    ["mw", "validate", ".", "--out", "wiki", "--strict"],
  )
  assert_true(
    strict_code == 6,
    msg="strict gate fails exit 6, got " +
      strict_code.to_string() +
      " err=" +
      cgc_dump(strict_err),
  )
  assert_true(
    cgc_has(
      strict_err, "error: citation: <all-pages>: citation_source_ratio_low at aggregate:",
    ),
    msg="strict aggregate citation diagnostic: " + cgc_dump(strict_err),
  )
  assert_true(
    cgc_has(strict_err, "threshold_bps=6000") &&
    cgc_has(strict_err, "numerator=17") &&
    cgc_has(strict_err, "denominator=31"),
    msg="strict diagnostic numbers: " + cgc_dump(strict_err),
  )
  assert_true(
    cgc_has(strict_out, "is_ok: false") && cgc_has(strict_out, "error_pages: 1"),
    msg="strict summary counts the aggregate gate as one error page: " +
      cgc_dump(strict_out),
  )

  // Strict --json summary is consistent.
  let (json_code, json_out, _json_err) = cgc_run_validate(
    fs,
    cgc_git(),
    CgcJsonModel::make(),
    ["mw", "validate", ".", "--out", "wiki", "--strict", "--json"],
  )
  assert_true(json_code == 6, msg="strict json exits 6")
  let json_line = if json_out.length() > 0 { json_out[0] } else { "" }
  assert_true(
    json_line.contains("\"is_ok\":false") &&
    json_line.contains("\"error_pages\":1"),
    msg=json_line,
  )

  // Explicit CLI overrides: 0 disables; 0.5 passes; 0.8 fails; 1.5 is exit 2.
  let (zero_code, _zero_out, zero_err) = cgc_run_validate(
    fs,
    cgc_git(),
    CgcJsonModel::make(),
    [
      "mw", "validate", ".", "--out", "wiki", "--strict", "--min-source-citation-ratio",
      "0",
    ],
  )
  assert_true(
    zero_code == 0,
    msg="strict with --min-source-citation-ratio 0 passes, got " +
      zero_code.to_string() +
      " err=" +
      cgc_dump(zero_err),
  )
  let (half_code, _half_out, half_err) = cgc_run_validate(
    fs,
    cgc_git(),
    CgcJsonModel::make(),
    [
      "mw", "validate", ".", "--out", "wiki", "--strict", "--min-source-citation-ratio",
      "0.5",
    ],
  )
  assert_true(
    half_code == 0,
    msg="strict with 0.5 passes, got " +
      half_code.to_string() +
      " err=" +
      cgc_dump(half_err),
  )
  let (high_code, _high_out, high_err) = cgc_run_validate(
    fs,
    cgc_git(),
    CgcJsonModel::make(),
    [
      "mw", "validate", ".", "--out", "wiki", "--strict", "--min-source-citation-ratio",
      "0.8",
    ],
  )
  assert_true(
    high_code == 6,
    msg="strict with 0.8 fails, got " +
      high_code.to_string() +
      " err=" +
      cgc_dump(high_err),
  )
  assert_true(
    cgc_has(high_err, "threshold_bps=8000"),
    msg="threshold reflects the CLI flag: " + cgc_dump(high_err),
  )
  let (bad_code, _bad_out, bad_err) = cgc_run_validate(
    fs,
    cgc_git(),
    CgcJsonModel::make(),
    [
      "mw", "validate", ".", "--out", "wiki", "--strict", "--min-source-citation-ratio",
      "1.5",
    ],
  )
  assert_true(
    bad_code == 2,
    msg="invalid validate ratio exits 2, got " +
      bad_code.to_string() +
      " err=" +
      cgc_dump(bad_err),
  )
}

///|
test "cgc: ADR-016 validate --strict uses state citation_policy threshold; CLI flag overrides" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let model = CgcJsonModel::make()
  let (io, _out, err) = @cli.capturing_stdio()
  let session = cgc_open(cgc_git(), model)
  let gen = @cli.run_generate_persist_fake(
    cgc_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--min-source-citation-ratio", "0.5",
    ]),
    session,
    fs,
    io,
  )
  session.close()
  assert_true(
    @cli.exit_code_of(gen) == 0,
    msg="generate with threshold 0.5 exits 0, got " +
      @cli.exit_code_of(gen).to_string() +
      " err=" +
      cgc_dump(err),
  )
  let state_text = match cgc_find(files, ".moonwiki/state.json") {
    Some(content) => content
    None => abort("state missing after generate")
  }
  assert_true(
    state_text.contains("\"min_source_citation_ratio_bps\":5000"),
    msg="state records the custom threshold: " + state_text,
  )
  // No CLI flag: strict validate uses the persisted 5000 threshold (the
  // fixture ratio 5483 passes, whereas the default 6000 would fail).
  let (state_code, _so, state_err) = cgc_run_validate(
    fs,
    cgc_git(),
    CgcJsonModel::make(),
    ["mw", "validate", ".", "--out", "wiki", "--strict"],
  )
  assert_true(
    state_code == 0,
    msg="strict validate uses state threshold 5000, got " +
      state_code.to_string() +
      " err=" +
      cgc_dump(state_err),
  )
  // Explicit CLI value wins over the persisted threshold.
  let (cli_code, _co, cli_err) = cgc_run_validate(
    fs,
    cgc_git(),
    CgcJsonModel::make(),
    [
      "mw", "validate", ".", "--out", "wiki", "--strict", "--min-source-citation-ratio",
      "0.6",
    ],
  )
  assert_true(
    cli_code == 6,
    msg="explicit CLI threshold 0.6 overrides state and fails, got " +
      cli_code.to_string() +
      " err=" +
      cgc_dump(cli_err),
  )
  assert_true(
    cgc_has(cli_err, "threshold_bps=6000"),
    msg="CLI threshold reflected: " + cgc_dump(cli_err),
  )
}
