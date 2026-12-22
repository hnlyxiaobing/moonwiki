// Offline compatibility matrix for `--generator llm|hybrid|deterministic`
// (ADR-035). No network and no real model: the citation-acceptance fixture is
// served by scripted/recording providers over FakeGitAccess + FakeFileSystem.
//
// Matrix coverage:
//   * v0.1.9 llm state (no generator/slot_schema_version) and explicit
//     `--generator llm` produce byte-identical state/report/page;
//   * default llm generate/update/validate/validate --strict/--dry-run/--force
//     keep the state schema v1, protocol token and default bytes;
//   * llm -> hybrid -> deterministic -> llm and hybrid/deterministic no-change
//     `update --scope changed`;
//   * manual-edit protection and `--force` on generator mode switches and on
//     `generate --generator llm` from a hybrid state;
//   * retired protocol tokens (`page-json@1+citation-render@1`, `page-json@1`,
//     `markdown-fallback@1`) with/without manual edits for update and generate,
//     including the `--scope changed` refusal and the `--force` upgrade.

///|
fn gc_find_file(files : Array[(String, String)], path : String) -> String? {
  for (candidate, content) in files {
    if candidate == path {
      return Some(content)
    }
  }
  None
}

///|
fn gc_set_file(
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
fn gc_remove_all(text : String, needle : String) -> String {
  text.replace_all(old=needle, new="")
}

///|
fn gc_snapshot(files : Array[(String, String)]) -> String {
  let pairs : Array[(String, String)] = []
  for pair in files {
    pairs.push(pair)
  }
  pairs.sort_by(fn(a : (String, String), b : (String, String)) -> Int32 {
    a.0.compare(b.0)
  })
  let mut out = ""
  for (path, content) in pairs {
    out = out + path + "\u{1E}" + content + "\u{1F}"
  }
  out
}

///|
fn gc_state_text(files : Array[(String, String)]) -> String {
  match gc_find_file(files, ".moonwiki/state.json") {
    Some(text) => text
    None => abort("missing .moonwiki/state.json")
  }
}

///|
fn gc_report_text(files : Array[(String, String)]) -> String {
  match gc_find_file(files, "wiki/report.json") {
    Some(text) => text
    None => abort("missing wiki/report.json")
  }
}

///|
fn gc_page_text(files : Array[(String, String)]) -> String {
  match gc_find_file(files, "wiki/overview/overview.md") {
    Some(text) => text
    None =>
      abort(
        "missing wiki/overview/overview.md; files=" +
        files.map(fn(p) { p.0 }).join(","),
      )
  }
}

///|
fn gc_parse_state(files : Array[(String, String)]) -> @session.WorkspaceState {
  match @session.parse_workspace_state(gc_state_text(files)) {
    Ok(state) => state
    Err(e) => abort("state parse failed: " + e.message())
  }
}

///|
fn gc_update_flags(args : Array[String]) -> @cli.UpdateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Update(f)) => f
    Ok(_) => abort("expected Update command")
    Err(e) => abort("parse update: " + e)
  }
}

///|
fn gc_generate_flags(args : Array[String]) -> @cli.GenerateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Generate(f)) => f
    Ok(_) => abort("expected Generate command")
    Err(e) => abort("parse generate: " + e)
  }
}

///|
fn gc_validate_flags(args : Array[String]) -> @cli.ValidateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Validate(f)) => f
    Ok(_) => abort("expected Validate command")
    Err(e) => abort("parse validate: " + e)
  }
}

///|
fn gc_llm_session(
  body : String,
  responses : Int32,
) -> (
  @session.Session[
    @spi.FakeGitAccess,
    @spi.RecordingModelProvider,
    @spi.RecordingEmbeddingProvider,
  ],
  @spi.RecordingModelProvider,
) {
  let rfs = @cli.real_file_system()
  let script : Array[@spi.ModelResponse] = []
  let mut i = 0
  while i < responses {
    script.push(ac_resp(body, 100, 50))
    i = i + 1
  }
  let model = @spi.RecordingModelProvider::make(ac_caps(), script)
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "zh"),
    ca_cli_fixture_git(rfs),
    model,
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
  (session, model)
}

///|
fn gc_empty_llm_session() -> (
  @session.Session[
    @spi.FakeGitAccess,
    @spi.RecordingModelProvider,
    @spi.RecordingEmbeddingProvider,
  ],
  @spi.RecordingModelProvider,
) {
  gc_llm_session("", 0)
}

///|
fn gc_det_session() -> (
  @session.Session[
    @spi.FakeGitAccess,
    @spi.RecordingModelProvider,
    @spi.RecordingEmbeddingProvider,
  ],
  @spi.RecordingModelProvider,
) {
  let rfs = @cli.real_file_system()
  let model = @spi.RecordingModelProvider::make(ac_caps(), [])
  let session = @session.Session::open(
    @session.SessionConfig::make("deterministic", "deterministic", "zh"),
    ca_cli_fixture_git(rfs),
    model,
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
  (session, model)
}

///|
struct GcHybridModel {
  caps : @spi.ModelCapabilities
  requests : Array[@spi.ModelRequest]
}

///|
fn GcHybridModel::make() -> GcHybridModel {
  GcHybridModel::{ caps: ac_caps(), requests: [], }
}

///|
fn GcHybridModel::recorded_count(self : GcHybridModel) -> Int32 {
  self.requests.length()
}

///|
impl @spi.ModelProvider for GcHybridModel with fn capabilities(
  self : GcHybridModel,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
fn gc_first_evidence_id(user : String) -> String {
  for line in user.split("\n") {
    let text = line.to_owned()
    if text.has_prefix("<<<MOONWIKI_UNTRUSTED_EVIDENCE id=") {
      let prefix = "<<<MOONWIKI_UNTRUSTED_EVIDENCE id="
      let rest = text[prefix.length():text.length()].to_owned()
      let mut end = 0
      while end < rest.length() && rest.at(end).to_int() != 32 {
        end = end + 1
      }
      return rest[:end].to_owned()
    }
  }
  ""
}

///|
fn gc_requested_slots(user : String) -> Array[String] {
  let out : Array[String] = []
  for line in user.split("\n") {
    let text = line.to_owned()
    if text.has_prefix("- slot_id=") {
      let rest = text[10:text.length()].to_owned()
      let mut end = 0
      while end < rest.length() && rest.at(end).to_int() != 32 {
        end = end + 1
      }
      out.push(rest[:end].to_owned())
    }
  }
  out
}

///|
impl @spi.ModelProvider for GcHybridModel with fn[T : @spi.CancellationToken] complete(
  self : GcHybridModel,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  self.requests.push(request)
  let user = if request.messages().length() >= 2 {
    request.messages()[1].content()
  } else {
    ""
  }
  let eid = gc_first_evidence_id(user)
  let slots = gc_requested_slots(user)
  let mut body = "{"
  let mut i = 0
  while i < slots.length() {
    if i > 0 {
      body = body + ","
    }
    body = body +
      "\"" +
      slots[i] +
      "\":[{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"该页面的受限叙事槽位基于已展示证据生成。\",\"evidence_ids\":[\"" +
      eid +
      "\"]}]"
    i = i + 1
  }
  body = body + "}"
  let usage = ac_must_spi(@spi.Usage::make(100, 50, 150), "usage")
  Ok(@spi.ModelResponse::make(body, @spi.FinishReason::Stop, usage, false))
}

///|
fn gc_hybrid_session() -> (
  @session.Session[
    @spi.FakeGitAccess,
    GcHybridModel,
    @spi.RecordingEmbeddingProvider,
  ],
  GcHybridModel,
) {
  let rfs = @cli.real_file_system()
  let model = GcHybridModel::make()
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "zh"),
    ca_cli_fixture_git(rfs),
    model,
    @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), []),
  )
  (session, model)
}

///|
fn[G : @spi.GitAccess, M : @spi.ModelProvider, E] gc_run_generate(
  flags : @cli.GenerateFlags,
  session : @session.Session[G, M, E],
  fs : @cli.FakeFileSystem,
) -> (Int32, Array[String], Array[String]) {
  let (io, out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  (@cli.exit_code_of(outcome), out, err)
}

///|
fn[G : @spi.GitAccess, M : @spi.ModelProvider, E] gc_run_update(
  flags : @cli.UpdateFlags,
  session : @session.Session[G, M, E],
  fs : @cli.FakeFileSystem,
) -> (Int32, Array[String], Array[String]) {
  let (io, out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_update_persist_fake(flags, session, fs, io)
  (@cli.exit_code_of(outcome), out, err)
}

///|
fn[G : @spi.GitAccess, M, E] gc_run_validate(
  flags : @cli.ValidateFlags,
  session : @session.Session[G, M, E],
  fs : @cli.FakeFileSystem,
) -> (Int32, Array[String], Array[String]) {
  let (io, out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_validate_fake(flags, fs, session, io)
  (@cli.exit_code_of(outcome), out, err)
}

///|
fn gc_assert_ok(
  code : Int32,
  out : Array[String],
  err : Array[String],
  ctx : String,
) -> Unit {
  if code != 0 {
    abort(
      ctx +
      " expected exit 0, got " +
      code.to_string() +
      " out=" +
      ac_dump(out) +
      " err=" +
      ac_dump(err),
    )
  }
}

///|
fn gc_warning_has(lines : Array[String], needle : String) -> Bool {
  for line in lines {
    if line.contains(needle) {
      return true
    }
  }
  false
}

///|
fn gc_old_tokens() -> Array[String] {
  ["page-json@1+citation-render@1", "page-json@1", "markdown-fallback@1"]
}

///|
test "generator compat: default and explicit llm are byte-identical and legacy state paths work" {
  let rfs = @cli.real_file_system()
  let body = ca_cli_trim_end(
    ca_cli_read(rfs, CA_CLI_BASE + "replay/overview.json"),
  )
  let expected = ca_cli_read(rfs, CA_CLI_BASE + "expected/overview.md")
  let (fs1, files1, _dirs1) = @cli.fake_file_system()
  let (session1, model1) = gc_llm_session(body, 1)
  let (code1, out1, err1) = gc_run_generate(
    gc_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible",
    ]),
    session1,
    fs1,
  )
  gc_assert_ok(code1, out1, err1, "default generate")
  assert_true(model1.recorded_count() == 1, msg="default llm calls model once")
  assert_true(gc_page_text(files1) == expected, msg="expected llm page bytes")
  let state1 = gc_state_text(files1)
  let report1 = gc_report_text(files1)
  let page1 = gc_page_text(files1)
  assert_true(
    state1.contains("\"schema_version\":1"),
    msg="state schema stays v1",
  )
  assert_true(
    state1.contains(
      "\"prompt_version\":\"page-json@1+citation-render@1+structure@2\"",
    ),
    msg="current protocol token retained",
  )
  assert_true(
    !state1.contains("\"generator\":") &&
    !state1.contains("\"slot_schema_version\":"),
    msg="default llm state has no additive generator fields",
  )
  assert_true(
    !report1.contains("\"generation\":") &&
    !report1.contains("\"slot_fallback\":"),
    msg="default llm report has no additive generation fields",
  )
  let parsed = gc_parse_state(files1)
  assert_true(
    parsed.generator == None && parsed.slot_schema_version == None,
    msg="legacy llm state decodes additive fields as None",
  )
  session1.close()
  // v0.1.9 state shape is exactly this llm state (no generator fields): a
  // no-change update makes zero model calls and keeps state/page bytes.
  let (session2, model2) = gc_empty_llm_session()
  let (code2, out2, err2) = gc_run_update(
    gc_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--no-cache",
    ]),
    session2,
    fs1,
  )
  gc_assert_ok(code2, out2, err2, "no-change update on legacy llm state")
  assert_true(
    model2.recorded_count() == 0,
    msg="no-change update is zero-model",
  )
  assert_true(
    gc_state_text(files1) == state1 && gc_page_text(files1) == page1,
    msg="no-change update keeps legacy state/page bytes",
  )
  let after_update = gc_snapshot(files1)
  session2.close()
  // validate / --strict never write and pass on the legacy state pages.
  let (session3, model3) = gc_empty_llm_session()
  let (vcode, vout, verr) = gc_run_validate(
    gc_validate_flags(["mw", "validate", ".", "--out", "wiki"]),
    session3,
    fs1,
  )
  gc_assert_ok(vcode, vout, verr, "validate legacy llm wiki")
  let (scode, sout, serr) = gc_run_validate(
    gc_validate_flags(["mw", "validate", ".", "--out", "wiki", "--strict"]),
    session3,
    fs1,
  )
  gc_assert_ok(scode, sout, serr, "validate --strict legacy llm wiki")
  assert_true(
    model3.recorded_count() == 0,
    msg="validate never calls the model",
  )
  assert_true(
    gc_snapshot(files1) == after_update,
    msg="validate leaves every artifact byte untouched",
  )
  session3.close()
  // dry-run generate/update write nothing and never call the model.
  let (session4, model4) = gc_empty_llm_session()
  let (dcode, dout, derr) = gc_run_generate(
    gc_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--dry-run",
    ]),
    session4,
    fs1,
  )
  gc_assert_ok(dcode, dout, derr, "dry-run generate")
  let (udcode, udout, uderr) = gc_run_update(
    gc_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--dry-run",
    ]),
    session4,
    fs1,
  )
  gc_assert_ok(udcode, udout, uderr, "dry-run update")
  assert_true(model4.recorded_count() == 0, msg="dry-run never calls the model")
  assert_true(
    gc_snapshot(files1) == after_update,
    msg="dry-run never writes artifacts",
  )
  session4.close()
  // explicit --generator llm + --no-cache matches the default bytes byte for
  // byte (kill switch equivalence; no cache hooks in the fake seam).
  let (fs2, files2, _dirs2) = @cli.fake_file_system()
  let (session5, model5) = gc_llm_session(body, 1)
  let (code5, out5, err5) = gc_run_generate(
    gc_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--generator", "llm", "--no-cache",
    ]),
    session5,
    fs2,
  )
  gc_assert_ok(code5, out5, err5, "explicit llm generate")
  assert_true(model5.recorded_count() == 1, msg="explicit llm calls model once")
  assert_true(
    gc_state_text(files2) == state1 &&
    gc_report_text(files2) == report1 &&
    gc_page_text(files2) == page1,
    msg="explicit --generator llm bytes equal the default run",
  )
  session5.close()
  // legacy llm state + manual edit + --force regenerates (model call) and
  // keeps the current protocol/state schema.
  gc_set_file(files1, "wiki/overview/overview.md", "# Hand edit before force\n")
  let (session6, model6) = gc_llm_session(body, 1)
  let (fcode, fout, ferr) = gc_run_update(
    gc_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--force",
    ]),
    session6,
    fs1,
  )
  gc_assert_ok(fcode, fout, ferr, "forced update on legacy llm state")
  assert_true(model6.recorded_count() == 1, msg="--force regenerates the page")
  assert_true(gc_page_text(files1) == expected, msg="forced page bytes")
  let state6 = gc_state_text(files1)
  assert_true(
    !state6.contains("\"generator\":") &&
    !state6.contains("\"slot_schema_version\":"),
    msg="forced llm update keeps additive fields absent",
  )
  session6.close()
}

///|
test "generator compat: llm/hybrid/deterministic mode switches and scope-changed no-op" {
  let rfs = @cli.real_file_system()
  let body = ca_cli_trim_end(
    ca_cli_read(rfs, CA_CLI_BASE + "replay/overview.json"),
  )
  let expected = ca_cli_read(rfs, CA_CLI_BASE + "expected/overview.md")
  let (fs, files, _dirs) = @cli.fake_file_system()
  // 1. llm baseline
  let (s_llm, m_llm) = gc_llm_session(body, 1)
  let (c0, o0, e0) = gc_run_generate(
    gc_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible",
    ]),
    s_llm,
    fs,
  )
  gc_assert_ok(c0, o0, e0, "llm baseline")
  assert_true(m_llm.recorded_count() == 1, msg="llm baseline called once")
  let llm_page = gc_page_text(files)
  assert_true(llm_page == expected, msg="llm page matches expected")
  s_llm.close()
  // 2. llm -> hybrid (clean page regenerates, state/report additive fields)
  let (s_hyb, m_hyb) = gc_hybrid_session()
  let (c1, o1, e1) = gc_run_update(
    gc_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--generator", "hybrid",
    ]),
    s_hyb,
    fs,
  )
  gc_assert_ok(c1, o1, e1, "switch to hybrid")
  assert_true(
    m_hyb.recorded_count() == 1,
    msg="hybrid regenerates the page once",
  )
  let hyb_page = gc_page_text(files)
  assert_true(
    hyb_page != llm_page && hyb_page.contains("受限叙事槽位"),
    msg="hybrid page includes accepted slot narrative",
  )
  let hyb_state_text = gc_state_text(files)
  let hyb_report_text = gc_report_text(files)
  let hyb_state = gc_parse_state(files)
  assert_true(
    hyb_state.generator == Some("hybrid") &&
    hyb_state.slot_schema_version == Some(1),
    msg="hybrid state additive fields",
  )
  assert_true(
    hyb_state_text.contains("\"schema_version\":1") &&
    hyb_state_text.contains(
      "\"prompt_version\":\"page-json@1+citation-render@1+structure@2\"",
    ),
    msg="hybrid state keeps schema v1 and protocol token",
  )
  assert_true(
    hyb_report_text.contains("\"generation\":{\"generator\":\"hybrid\"") &&
    hyb_report_text.contains("\"slot_schema_version\":1"),
    msg="hybrid report has generation summary",
  )
  s_hyb.close()
  // 2b. same-mode hybrid no-change update and update --scope changed are
  // zero-model and preserve state/page bytes.
  let (s_hyb2, m_hyb2) = gc_hybrid_session()
  let (c2, o2, e2) = gc_run_update(
    gc_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--generator", "hybrid", "--no-cache",
    ]),
    s_hyb2,
    fs,
  )
  gc_assert_ok(c2, o2, e2, "hybrid no-change update")
  assert_true(
    m_hyb2.recorded_count() == 0,
    msg="hybrid no-change is zero-model",
  )
  assert_true(
    gc_state_text(files) == hyb_state_text && gc_page_text(files) == hyb_page,
    msg="hybrid no-change keeps state/page bytes",
  )
  let (c3, o3, e3) = gc_run_update(
    gc_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--generator", "hybrid", "--scope", "changed", "--no-cache",
    ]),
    s_hyb2,
    fs,
  )
  gc_assert_ok(c3, o3, e3, "hybrid scope changed no-change")
  assert_true(
    m_hyb2.recorded_count() == 0 && gc_state_text(files) == hyb_state_text,
    msg="hybrid scope-changed no-change keeps state and zero calls",
  )
  assert_true(
    gc_page_text(files) == hyb_page,
    msg="hybrid scope-changed no-change keeps page bytes",
  )
  let snap_hyb = gc_snapshot(files)
  s_hyb2.close()
  // validate / --strict on the hybrid page (same gates as llm).
  let (s_val, m_val) = gc_hybrid_session()
  let (v1, vo1, ve1) = gc_run_validate(
    gc_validate_flags(["mw", "validate", ".", "--out", "wiki"]),
    s_val,
    fs,
  )
  gc_assert_ok(v1, vo1, ve1, "validate hybrid wiki")
  let (v2, vo2, ve2) = gc_run_validate(
    gc_validate_flags(["mw", "validate", ".", "--out", "wiki", "--strict"]),
    s_val,
    fs,
  )
  gc_assert_ok(v2, vo2, ve2, "validate --strict hybrid wiki")
  assert_true(m_val.recorded_count() == 0, msg="validate is zero-model")
  assert_true(gc_snapshot(files) == snap_hyb, msg="validate writes nothing")
  s_val.close()
  // 3. hybrid -> deterministic (zero model, zero token, no fallback)
  let (s_det, m_det) = gc_det_session()
  let (c4, o4, e4) = gc_run_update(
    gc_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--generator", "deterministic", "--no-cache",
    ]),
    s_det,
    fs,
  )
  gc_assert_ok(c4, o4, e4, "switch to deterministic")
  assert_true(
    m_det.recorded_count() == 0,
    msg="deterministic switch makes zero model calls",
  )
  let det_page = gc_page_text(files)
  assert_true(
    det_page != hyb_page && !det_page.contains("受限叙事槽位"),
    msg="deterministic page has no LLM slot narrative",
  )
  let det_state = gc_parse_state(files)
  assert_true(
    det_state.generator == Some("deterministic") &&
    det_state.slot_schema_version == Some(1),
    msg="deterministic state additive fields",
  )
  let det_report = gc_report_text(files)
  assert_true(
    det_report.contains("\"generation\":{\"generator\":\"deterministic\"") &&
    det_report.contains("\"deterministic_fact_ratio_bps\":10000"),
    msg="deterministic report generation summary",
  )
  s_det.close()
  // validate / --strict on the deterministic page (same gates as llm).
  let det_state_before_validate = gc_state_text(files)
  let det_page_before_validate = gc_page_text(files)
  let (s_dval, m_dval) = gc_det_session()
  let (dv1, dvo1, dve1) = gc_run_validate(
    gc_validate_flags(["mw", "validate", ".", "--out", "wiki"]),
    s_dval,
    fs,
  )
  gc_assert_ok(dv1, dvo1, dve1, "validate deterministic wiki")
  let (dv2, dvo2, dve2) = gc_run_validate(
    gc_validate_flags(["mw", "validate", ".", "--out", "wiki", "--strict"]),
    s_dval,
    fs,
  )
  gc_assert_ok(dv2, dvo2, dve2, "validate --strict deterministic wiki")
  assert_true(m_dval.recorded_count() == 0, msg="det validate is zero-model")
  assert_true(
    gc_state_text(files) == det_state_before_validate &&
    gc_page_text(files) == det_page_before_validate,
    msg="det validate writes nothing",
  )
  s_dval.close()
  // same-mode deterministic update --scope changed is zero-model/no-op.
  let det_state_text_before = gc_state_text(files)
  let det_page_before = gc_page_text(files)
  let (s_det2, m_det2) = gc_det_session()
  let (c5, o5, e5) = gc_run_update(
    gc_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--generator", "deterministic", "--scope", "changed", "--no-cache",
    ]),
    s_det2,
    fs,
  )
  gc_assert_ok(c5, o5, e5, "deterministic scope changed no-op")
  assert_true(
    m_det2.recorded_count() == 0 &&
    gc_state_text(files) == det_state_text_before &&
    gc_page_text(files) == det_page_before,
    msg="deterministic scope-changed no-op preserves state/page bytes",
  )
  s_det2.close()
  // 4. deterministic -> llm (kill switch / default mode restores llm)
  let (s_llm2, m_llm2) = gc_llm_session(body, 1)
  let (c6, o6, e6) = gc_run_update(
    gc_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--generator", "llm",
    ]),
    s_llm2,
    fs,
  )
  gc_assert_ok(c6, o6, e6, "switch back to llm")
  assert_true(m_llm2.recorded_count() == 1, msg="switch to llm calls model")
  assert_true(gc_page_text(files) == llm_page, msg="llm page bytes restored")
  let back_state_text = gc_state_text(files)
  let back_report = gc_report_text(files)
  let back_state = gc_parse_state(files)
  assert_true(
    back_state.generator == None && back_state.slot_schema_version == None,
    msg="llm state removes additive generator fields",
  )
  assert_true(
    !back_state_text.contains("\"generator\":") &&
    !back_state_text.contains("\"slot_schema_version\":"),
    msg="llm state text has no generator fields",
  )
  assert_true(
    !back_report.contains("\"generation\":") &&
    !back_report.contains("\"slot_fallback\":"),
    msg="llm report has no generation/slot_fallback fields",
  )
  s_llm2.close()
  // 5. legacy-shape decode: stripping additive fields from a hybrid state still
  // decodes as an old llm state (additive compatibility direction).
  let stripped = gc_remove_all(
    gc_remove_all(hyb_state_text, ",\"generator\":\"hybrid\""),
    ",\"slot_schema_version\":1",
  )
  match @session.parse_workspace_state(stripped) {
    Ok(state) =>
      assert_true(
        state.generator == None && state.slot_schema_version == None,
        msg="stripped hybrid state decodes as legacy llm state",
      )
    Err(e) => abort("stripped state parse failed: " + e.message())
  }
}

///|
test "generator compat: manual edits are preserved across mode switches and --force overwrites" {
  let rfs = @cli.real_file_system()
  let body = ca_cli_trim_end(
    ca_cli_read(rfs, CA_CLI_BASE + "replay/overview.json"),
  )
  let expected = ca_cli_read(rfs, CA_CLI_BASE + "expected/overview.md")
  let manual = "# Hand edited\n\nMy own review notes for the Ledger demo.\n"
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (s0, _m0) = gc_llm_session(body, 1)
  let (c0, o0, e0) = gc_run_generate(
    gc_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible",
    ]),
    s0,
    fs,
  )
  gc_assert_ok(c0, o0, e0, "llm baseline")
  s0.close()
  // manual edit + mode switch llm -> hybrid without --force
  gc_set_file(files, "wiki/overview/overview.md", manual)
  let (s1, m1) = gc_hybrid_session()
  let (c1, o1, e1) = gc_run_update(
    gc_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--generator", "hybrid",
    ]),
    s1,
    fs,
  )
  gc_assert_ok(c1, o1, e1, "mode switch preserves manual edit")
  assert_true(
    m1.recorded_count() == 0,
    msg="preserved manual edit prevents regeneration model call",
  )
  assert_true(gc_page_text(files) == manual, msg="manual page bytes kept")
  assert_true(
    gc_report_text(files).contains("\"manual_edit_preserved\":[\"overview\"]"),
    msg="report marks manual_edit_preserved",
  )
  assert_true(
    gc_warning_has(e1, "manual edit preserved"),
    msg="warning reports preserved manual edit: " + ac_dump(e1),
  )
  let state1 = gc_parse_state(files)
  assert_true(
    state1.generator == Some("hybrid"),
    msg="mode switch still records the requested generator",
  )
  assert_true(
    gc_state_text(files).contains("\"status\":\"pending\""),
    msg="preserved manual page is pending",
  )
  s1.close()
  // --force on the same mode switch overwrites the manual edit.
  let (s2, m2) = gc_hybrid_session()
  let (c2, o2, e2) = gc_run_update(
    gc_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--generator", "hybrid", "--force",
    ]),
    s2,
    fs,
  )
  gc_assert_ok(c2, o2, e2, "forced mode switch")
  assert_true(m2.recorded_count() == 1, msg="--force regenerates the page")
  let hyb_page = gc_page_text(files)
  assert_true(
    hyb_page != manual && hyb_page.contains("受限叙事槽位"),
    msg="--force overwrote the manual edit with hybrid output",
  )
  assert_true(
    !gc_report_text(files).contains("\"manual_edit_preserved\":"),
    msg="forced update has no manual_edit_preserved",
  )
  assert_true(
    !gc_state_text(files).contains("\"status\":\"pending\""),
    msg="forced update records generated status",
  )
  s2.close()
  // manual edit on hybrid state + switch to llm without --force -> preserved.
  gc_set_file(files, "wiki/overview/overview.md", manual)
  let (s3, m3) = gc_llm_session(body, 1)
  let (c3, o3, e3) = gc_run_update(
    gc_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--generator", "llm",
    ]),
    s3,
    fs,
  )
  gc_assert_ok(c3, o3, e3, "hybrid->llm preserves manual edit")
  assert_true(
    m3.recorded_count() == 0,
    msg="hybrid->llm preserved edit prevents model call",
  )
  assert_true(
    gc_page_text(files) == manual,
    msg="manual page kept on hybrid->llm",
  )
  assert_true(
    gc_report_text(files).contains("\"manual_edit_preserved\":[\"overview\"]"),
    msg="hybrid->llm report marks manual_edit_preserved",
  )
  s3.close()
  // --force llm regenerates and restores the llm page.
  let (s4, m4) = gc_llm_session(body, 1)
  let (c4, o4, e4) = gc_run_update(
    gc_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--generator", "llm", "--force",
    ]),
    s4,
    fs,
  )
  gc_assert_ok(c4, o4, e4, "forced hybrid->llm")
  assert_true(m4.recorded_count() == 1, msg="forced llm update calls model")
  assert_true(gc_page_text(files) == expected, msg="llm page restored")
  assert_true(
    gc_parse_state(files).generator == None,
    msg="forced llm update removes additive generator field",
  )
  s4.close()
  // manual edit on llm state + switch to deterministic: preserved; --force
  // deterministic regenerates with zero model calls.
  gc_set_file(files, "wiki/overview/overview.md", manual)
  let (s5, m5) = gc_det_session()
  let (c5, o5, e5) = gc_run_update(
    gc_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--generator", "deterministic",
    ]),
    s5,
    fs,
  )
  gc_assert_ok(c5, o5, e5, "llm->deterministic preserves manual edit")
  assert_true(m5.recorded_count() == 0, msg="preserved edit zero-model")
  assert_true(
    gc_page_text(files) == manual,
    msg="manual page kept on det switch",
  )
  assert_true(
    gc_report_text(files).contains("\"manual_edit_preserved\":[\"overview\"]"),
    msg="deterministic switch report marks manual edit",
  )
  s5.close()
  let (s6, m6) = gc_det_session()
  let (c6, o6, e6) = gc_run_update(
    gc_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--generator", "deterministic", "--force",
    ]),
    s6,
    fs,
  )
  gc_assert_ok(c6, o6, e6, "forced deterministic update")
  assert_true(
    m6.recorded_count() == 0,
    msg="forced deterministic still zero-model",
  )
  assert_true(
    gc_page_text(files) != manual,
    msg="forced det overwrote manual edit",
  )
  assert_true(
    gc_parse_state(files).generator == Some("deterministic"),
    msg="forced deterministic state keeps generator field",
  )
  s6.close()
}

///|
test "generator compat: retired protocol tokens keep the update/generate --force gates" {
  let rfs = @cli.real_file_system()
  let body = ca_cli_trim_end(
    ca_cli_read(rfs, CA_CLI_BASE + "replay/overview.json"),
  )
  let expected = ca_cli_read(rfs, CA_CLI_BASE + "expected/overview.md")
  let current = @session.workspace_state_prompt_version
  let manual = "# Hand edited old protocol\n\nManual content that must be protected.\n"
  for token in gc_old_tokens() {
    // fresh baseline llm workspace
    let (fs, files, _dirs) = @cli.fake_file_system()
    let (s0, _) = gc_llm_session(body, 1)
    let (c0, o0, e0) = gc_run_generate(
      gc_generate_flags([
        "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
        "openai-compatible",
      ]),
      s0,
      fs,
    )
    gc_assert_ok(c0, o0, e0, "baseline for " + token)
    s0.close()
    let state_current = gc_state_text(files)
    let old_state = ca_cli_rewrite_state_token(state_current, token)
    gc_set_file(files, ".moonwiki/state.json", old_state)
    // update unmodified: auto-regenerate + warning naming old/new token.
    let (s1, m1) = gc_llm_session(body, 1)
    let (c1, o1, e1) = gc_run_update(
      gc_update_flags([
        "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      ]),
      s1,
      fs,
    )
    gc_assert_ok(c1, o1, e1, "retired update " + token)
    assert_true(
      m1.recorded_count() == 1,
      msg="retired state regenerates " + token,
    )
    assert_true(
      gc_page_text(files) == expected,
      msg="retired page regenerated " + token,
    )
    let warning = "warning: workspace state protocol " +
      token +
      " is retired; regenerating all pages under " +
      current
    assert_true(
      gc_warning_has(e1, warning),
      msg="retired warning for " + token + ": " + ac_dump(e1),
    )
    let after = gc_state_text(files)
    assert_true(
      after.contains("\"prompt_version\":\"" + current + "\"") &&
      !after.contains("\"prompt_version\":\"" + token + "\""),
      msg="state upgraded to current token for " + token,
    )
    s1.close()
    // manual edit + retired token: update and generate refuse with exit 2
    // before any model call; page and old state stay byte-identical.
    gc_set_file(files, ".moonwiki/state.json", old_state)
    gc_set_file(files, "wiki/overview/overview.md", manual)
    let snap = gc_snapshot(files)
    let (s2, m2) = gc_empty_llm_session()
    let (c2, _o2, e2) = gc_run_update(
      gc_update_flags([
        "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      ]),
      s2,
      fs,
    )
    assert_true(
      c2 == 2 && m2.recorded_count() == 0,
      msg="retired update+manual exits 2 zero-call for " +
        token +
        ", got " +
        c2.to_string() +
        " err=" +
        ac_dump(e2),
    )
    assert_true(
      gc_warning_has(e2, "is retired") && gc_warning_has(e2, "--force"),
      msg="retired update manual error names --force: " + ac_dump(e2),
    )
    assert_true(
      gc_snapshot(files) == snap,
      msg="retired update+manual leaves page and old state intact for " + token,
    )
    let (gcode, _gout, gerr) = gc_run_generate(
      gc_generate_flags([
        "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
        "openai-compatible",
      ]),
      s2,
      fs,
    )
    assert_true(
      gcode == 2 && m2.recorded_count() == 0,
      msg="retired generate+manual exits 2 zero-call for " +
        token +
        ", got " +
        gcode.to_string() +
        " err=" +
        ac_dump(gerr),
    )
    assert_true(
      gc_snapshot(files) == snap,
      msg="retired generate+manual leaves page and old state intact " + token,
    )
    // --scope changed refuses a retired state (not a trustworthy mapping base).
    let (ccode, _cout, cerr) = gc_run_update(
      gc_update_flags([
        "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
        "--scope", "changed",
      ]),
      s2,
      fs,
    )
    assert_true(
      ccode == 2 && m2.recorded_count() == 0,
      msg="retired --scope changed exits 2 for " + token + ": " + ac_dump(cerr),
    )
    assert_true(
      gc_warning_has(cerr, "retired") ||
      gc_warning_has(cerr, "cannot reliably map"),
      msg="retired scope changed error names retired state: " + ac_dump(cerr),
    )
    assert_true(
      gc_snapshot(files) == snap,
      msg="retired scope changed leaves state intact for " + token,
    )
    s2.close()
    // --force updates: overwrite manual edit, upgrade token, warn retired.
    let (s3, m3) = gc_llm_session(body, 1)
    let (c3, o3, e3) = gc_run_update(
      gc_update_flags([
        "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
        "--force",
      ]),
      s3,
      fs,
    )
    gc_assert_ok(c3, o3, e3, "forced retired update " + token)
    assert_true(
      m3.recorded_count() == 1,
      msg="forced retired update calls model",
    )
    assert_true(
      gc_page_text(files) == expected,
      msg="forced retired page " + token,
    )
    assert_true(
      gc_warning_has(e3, "is retired"),
      msg="forced retired update still warns " + token,
    )
    let forced_state = gc_state_text(files)
    assert_true(
      forced_state.contains("\"prompt_version\":\"" + current + "\""),
      msg="forced state upgraded " + token,
    )
    s3.close()
    // generate path with manual edit + retired state: exit 2 without --force,
    // --force regenerates and upgrades.
    gc_set_file(files, ".moonwiki/state.json", old_state)
    gc_set_file(files, "wiki/overview/overview.md", manual)
    let snap2 = gc_snapshot(files)
    let (s4, m4) = gc_empty_llm_session()
    let (gc2, _go2, ge2) = gc_run_generate(
      gc_generate_flags([
        "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
        "openai-compatible",
      ]),
      s4,
      fs,
    )
    assert_true(
      gc2 == 2 && m4.recorded_count() == 0 && gc_snapshot(files) == snap2,
      msg="retired generate manual gate " + token + ": " + ac_dump(ge2),
    )
    let (s5, m5) = gc_llm_session(body, 1)
    let (gc3, go3, ge3) = gc_run_generate(
      gc_generate_flags([
        "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
        "openai-compatible", "--force",
      ]),
      s5,
      fs,
    )
    gc_assert_ok(gc3, go3, ge3, "forced retired generate " + token)
    assert_true(
      m5.recorded_count() == 1,
      msg="forced retired generate calls model",
    )
    assert_true(
      gc_page_text(files) == expected,
      msg="forced retired generate page",
    )
    assert_true(
      gc_state_text(files).contains("\"prompt_version\":\"" + current + "\""),
      msg="forced retired generate state upgraded " + token,
    )
    s4.close()
    s5.close()
  }
}

///|
test "generator compat: generate --generator llm from hybrid state preserves manual edit unless --force" {
  let rfs = @cli.real_file_system()
  let body = ca_cli_trim_end(
    ca_cli_read(rfs, CA_CLI_BASE + "replay/overview.json"),
  )
  let expected = ca_cli_read(rfs, CA_CLI_BASE + "expected/overview.md")
  let manual = "# Hand edited hybrid page\n\nKeep this note.\n"
  let (fs, files, _dirs) = @cli.fake_file_system()
  // generate a hybrid baseline
  let (sh, mh) = gc_hybrid_session()
  let (ch, oh, eh) = gc_run_generate(
    gc_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--generator", "hybrid",
    ]),
    sh,
    fs,
  )
  gc_assert_ok(ch, oh, eh, "hybrid baseline generate")
  assert_true(mh.recorded_count() == 1, msg="hybrid generate called once")
  assert_true(
    gc_parse_state(files).generator == Some("hybrid"),
    msg="hybrid baseline state",
  )
  sh.close()
  // manual edit + generate --generator llm (no force): llm generation runs
  // (model once) but the on-disk manual page is preserved with a warning and
  // the state is rewritten as llm without additive fields.
  gc_set_file(files, "wiki/overview/overview.md", manual)
  let (sl, ml) = gc_llm_session(body, 1)
  let (cl, ol, el) = gc_run_generate(
    gc_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--generator", "llm",
    ]),
    sl,
    fs,
  )
  gc_assert_ok(cl, ol, el, "generate --generator llm preserves manual edit")
  assert_true(ml.recorded_count() == 1, msg="llm generate called once")
  assert_true(gc_page_text(files) == manual, msg="manual hybrid->llm page kept")
  assert_true(
    gc_warning_has(el, "preserved manual edit"),
    msg="generate warns preserved manual edit: " + ac_dump(el),
  )
  let state_after = gc_state_text(files)
  assert_true(
    !state_after.contains("\"generator\":") &&
    !state_after.contains("\"slot_schema_version\":"),
    msg="llm state after generate has no additive generator fields",
  )
  assert_true(
    !gc_report_text(files).contains("\"generation\":"),
    msg="llm report after generate has no generation field",
  )
  sl.close()
  // --force overwrites the manual edit with the llm page.
  let (sl2, ml2) = gc_llm_session(body, 1)
  let (cl2, ol2, el2) = gc_run_generate(
    gc_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--generator", "llm", "--force",
    ]),
    sl2,
    fs,
  )
  gc_assert_ok(cl2, ol2, el2, "forced generate --generator llm")
  assert_true(ml2.recorded_count() == 1, msg="forced llm generate called once")
  assert_true(gc_page_text(files) == expected, msg="forced llm page restored")
  assert_true(
    gc_parse_state(files).generator == None,
    msg="forced llm state has no generator field",
  )
  sl2.close()
}
