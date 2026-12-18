// WP4 citation acceptance at the CLI boundary (ADR-010) — offline only.
//
// The repository under scripts/testdata/citation_acceptance/repo is read from
// disk (moon test runs with the module root as cwd), fed into the in-memory
// FakeGitAccess and answered by the checked-in replay PageJson
// (replay/overview.json). The rendered page must equal expected/overview.md byte
// for byte; the expected file and the embedded mirror in
// src/app/usecases/citation_acceptance_test.mbt are anchored to the same
// manifest (line count, UTF-8 byte length, checksum) and body checksum.
//
// Every scenario is deterministic and offline: fixed run id, fixed
// generated_at (1970-01-01T00:00:00Z), in-memory FakeFileSystem, captured stdio
// and a scripted replay model. No clock, network, real provider or temp file.
//
// Coverage (8 tests):
//   * on-disk fixture manifest, default PageJson generate publishing the expected
//     page (including **代码来源** / **列表来源**), no bare evidence id, report
//     not_run empty, state prompt token page-json@1+citation-render@1, clean
//     strict/plain validate exit 0 and a tampered anchor failing with exit 6;
//   * audit-only tamper cases that keep links/references/contract valid and fail
//     only the rendered-citation audit (label line mismatch, label without range,
//     removed claim citation, all citations removed, bare evidence id leak,
//     forged pool-only citation): strict and plain validate both exit 6 with
//     "error: citation: overview/overview.md: <code> at <location>: <detail>";
//   * --output-format markdown: parses lexically but persist runs refuse with
//     exit 2, the required message and zero model calls / zero artifacts;
//   * retired protocol state (prompt_version rewritten to page-json@1): update
//     and generate auto-regenerate without manual edits (warning names both
//     tokens, state rewritten); a manual edit is refused with exit 2 asking for
//     --force (zero model calls, manual page and old state preserved), and
//     --force regenerates and upgrades the state token.

// ---------------------------------------------------------------------------
// Fixture helpers (unique ca_ prefix: blackbox test files share one target)
// ---------------------------------------------------------------------------

///|
const CA_CLI_BASE : String = "scripts/testdata/citation_acceptance/"

///|
const CA_CLI_LEDGER_LINK : String = "[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)"

///|
// ADR-015: local-directory pages record `commit: "local-directory-no-commit"`
// instead of the earlier ambiguous `commit: "local"` (body checksum unchanged).
const CA_CLI_EXPECTED_CHECKSUM : String = "539023231"

///|
/// ADR-014: README.md is split on ATX headings, so the cited section is
/// README.md#L1-L6 (body checksum updated from 245299594).
const CA_CLI_EXPECTED_BODY_CHECKSUM : String = "716832083"

///|
fn ca_cli_repo_files() -> Array[String] {
  [
    "README.md", "moon.mod", "src/ledger.mbt", "src/money.mbt", "src/formatter.mbt",
    "src/storage.mbt", "src/report.mbt", "src/entry.mbt",
  ]
}

///|
fn ca_cli_read(fs : @cli.RealFileSystem, rel : String) -> String {
  match @cli.real_fs_read(fs, rel) {
    Some(text) => text
    None => abort("missing fixture file: " + rel)
  }
}

///|
fn ca_cli_bytes(text : String) -> Array[Byte] {
  @encoding/utf8.encode(text).to_array()
}

///|
fn ca_cli_trim_end(text : String) -> String {
  let mut out = text
  while out.length() > 0 {
    let last = out.at(out.length() - 1).to_int()
    if last == 10 || last == 13 {
      out = out[:out.length() - 1].to_owned()
    } else {
      break
    }
  }
  out
}

///|
fn ca_cli_count_lines(text : String) -> Int32 {
  let mut count = 0
  for c in text {
    if c == '\n' {
      count = count + 1
    }
  }
  count
}

///|
/// Same polynomial checksum as the app-level acceptance test.
fn ca_cli_checksum(text : String) -> String {
  let mut h : Int64 = 0L
  for c in text {
    h = (h * 131L + (c.to_int() + 128).to_int64()) % 1000000007L
  }
  h.to_string()
}

///|
fn ca_cli_strip_frontmatter(markdown : String) -> String {
  if !markdown.has_prefix("---\n") {
    return markdown
  }
  let rest = markdown[4:].to_owned()
  match rest.find("\n---\n") {
    Some(pos) => rest[pos + 5:].to_owned()
    None => rest
  }
}

///|
fn ca_cli_scan_surface(markdown : String) -> String {
  let body = ca_cli_strip_frontmatter(markdown)
  let out : Array[String] = []
  let mut fence_char : Int32 = 0
  let mut fence_len : Int32 = 0
  for raw in body.split("\n") {
    let line = raw.to_owned()
    let trimmed = line.trim().to_owned()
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
    if fence_len > 0 {
      if run >= fence_len && ch == fence_char {
        fence_len = 0
        fence_char = 0
      }
      out.push("")
      continue
    }
    if run >= 3 {
      fence_char = ch
      fence_len = run
      out.push("")
      continue
    }
    let buf = StringBuilder()
    let chars = line.to_array()
    let mut i = 0
    while i < chars.length() {
      if chars[i].to_int() == 93 &&
        i + 1 < chars.length() &&
        chars[i + 1].to_int() == 40 {
        buf.write_string("]()")
        i = i + 2
        while i < chars.length() && chars[i].to_int() != 41 {
          i = i + 1
        }
        if i < chars.length() {
          i = i + 1
        }
      } else {
        buf.write_char(chars[i])
        i = i + 1
      }
    }
    out.push(buf.to_string())
  }
  let joined = StringBuilder()
  for line in out {
    joined.write_string(line)
    joined.write_string("\n")
  }
  joined.to_string()
}

///|
fn ca_cli_bare_findings(
  markdown : String,
  ids : Array[String],
) -> Array[String] {
  let surface = ca_cli_scan_surface(markdown)
  let hits : Array[String] = []
  for id in ids {
    if surface.contains(id) {
      hits.push("evidence id: " + id)
    }
  }
  if surface.contains("#L") {
    hits.push("anchor-shaped text: #L")
  }
  hits
}

///|
fn ca_cli_evidence_ids() -> Array[String] {
  [
    "src/ledger.mbt#L1-L11", "src/ledger.mbt#L12-L18", "src/money.mbt#L1-L27", "src/formatter.mbt#L1-L30",
    "src/storage.mbt#L1-L30", "src/report.mbt#L1-L18", "src/entry.mbt#L1-L12", "README.md#L1-L6",
  ]
}

///|
fn ca_cli_caps() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 100000,
    max_output_tokens: 10000,
    context_window: 100000,
    supports_tools: true,
    supports_structured_output: false,
  }
}

///|
fn ca_cli_emb_caps() -> @spi.EmbeddingCapabilities {
  @spi.EmbeddingCapabilities::{
    max_batch_size: 64,
    max_dimensions: 1024,
    supports_normalization: true,
  }
}

///|
/// Build the FakeGitAccess snapshot from the on-disk fixture repository.
fn ca_cli_fixture_git(rfs : @cli.RealFileSystem) -> @spi.FakeGitAccess {
  let files : Array[@spi.FakeFile] = []
  for rel in ca_cli_repo_files() {
    let content = ca_cli_read(rfs, CA_CLI_BASE + "repo/" + rel)
    files.push(@spi.FakeFile::{ path: rel, content: ca_cli_bytes(content), })
  }
  match @spi.FakeGitAccess::make(files, None, None) {
    Ok(git) => git
    Err(e) => abort("acceptance CLI fixture git: " + e.message())
  }
}

///|
/// Replay model: returns the checked-in PageJson response verbatim and counts
/// calls so tests can prove no model ran on rejected inputs.
struct CaCliReplayModel {
  caps : @spi.ModelCapabilities
  body : String
  calls : Array[Int32]
}

///|
fn CaCliReplayModel::make(body : String) -> CaCliReplayModel {
  CaCliReplayModel::{ caps: ca_cli_caps(), body, calls: [], }
}

///|
fn CaCliReplayModel::recorded_count(self : CaCliReplayModel) -> Int32 {
  self.calls.length()
}

///|
impl @spi.ModelProvider for CaCliReplayModel with fn capabilities(
  self : CaCliReplayModel,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for CaCliReplayModel with fn[T : @spi.CancellationToken] complete(
  self : CaCliReplayModel,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  let _ = request
  self.calls.push(1)
  match @spi.Usage::make(100, 50, 150) {
    Ok(usage) =>
      Ok(
        @spi.ModelResponse::make(
          self.body,
          @spi.FinishReason::Stop,
          usage,
          false,
        ),
      )
    Err(e) => Err(e)
  }
}

///|
fn ca_cli_session(
  rfs : @cli.RealFileSystem,
  body : String,
) -> (
  @session.Session[
    @spi.FakeGitAccess,
    CaCliReplayModel,
    @spi.RecordingEmbeddingProvider,
  ],
  CaCliReplayModel,
) {
  let model = CaCliReplayModel::make(body)
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "zh"),
    ca_cli_fixture_git(rfs),
    model,
    @spi.RecordingEmbeddingProvider::make(ca_cli_emb_caps(), []),
  )
  (session, model)
}

///|
fn ca_cli_generate_flags(args : Array[String]) -> @cli.GenerateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Generate(f)) => f
    Ok(_) => abort("expected Generate command")
    Err(e) => abort("parse generate: " + e)
  }
}

///|
fn ca_cli_validate_flags(args : Array[String]) -> @cli.ValidateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Validate(f)) => f
    Ok(_) => abort("expected Validate command")
    Err(e) => abort("parse validate: " + e)
  }
}

///|
fn ca_cli_find(files : Array[(String, String)], path : String) -> String? {
  for (candidate, content) in files {
    if candidate == path {
      return Some(content)
    }
  }
  None
}

///|
fn ca_cli_has_file(files : Array[(String, String)], path : String) -> Bool {
  ca_cli_find(files, path) is Some(_)
}

///|
fn ca_cli_dump(lines : Array[String]) -> String {
  let mut out = ""
  for line in lines {
    out = out + line + " | "
  }
  out
}

///|
fn ca_cli_replace_file(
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
fn ca_cli_page_text(files : Array[(String, String)]) -> String {
  match ca_cli_find(files, "wiki/overview/overview.md") {
    Some(text) => text
    None =>
      abort(
        "expected wiki/overview/overview.md; written=" +
        ca_cli_dump(files.map(fn(pair) { pair.0 })),
      )
  }
}

///|
fn ca_cli_state_text(files : Array[(String, String)]) -> String {
  match ca_cli_find(files, ".moonwiki/state.json") {
    Some(text) => text
    None => abort("expected .moonwiki/state.json after generate")
  }
}

///|
/// Run the default generate over the fixture through the CLI seam (the model
/// answers with replay/overview.json). Returns the fake FS files and the model
/// for follow-up assertions; aborts if generate does not exit 0.
fn ca_cli_generate_default(
  rfs : @cli.RealFileSystem,
) -> (
  Array[(String, String)],
  CaCliReplayModel,
  @session.Session[
    @spi.FakeGitAccess,
    CaCliReplayModel,
    @spi.RecordingEmbeddingProvider,
  ],
  @cli.FakeFileSystem,
  @cli.Stdio,
) {
  let body = ca_cli_trim_end(
    ca_cli_read(rfs, CA_CLI_BASE + "replay/overview.json"),
  )
  let (session, model) = ca_cli_session(rfs, body)
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ca_cli_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
  ])
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  if @cli.exit_code_of(outcome) != 0 {
    abort(
      "default generate exits 0, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ca_cli_dump(err),
    )
  }
  (files, model, session, fs, io)
}

// ---------------------------------------------------------------------------
// Wave 1 tests
// ---------------------------------------------------------------------------

///|
test "citation acceptance CLI: on-disk fixture and expected page match the fixed manifest" {
  let rfs = @cli.real_file_system()
  let manifest : Array[(String, Int32, Int32, String)] = [
    ("README.md", 20, 774, "561771067"),
    ("moon.mod", 7, 164, "967538284"),
    ("src/ledger.mbt", 18, 8072, "31810499"),
    ("src/money.mbt", 27, 526, "451628186"),
    ("src/formatter.mbt", 30, 491, "950810279"),
    ("src/storage.mbt", 30, 516, "607652512"),
    ("src/report.mbt", 18, 468, "431926559"),
    ("src/entry.mbt", 12, 335, "545367464"),
  ]
  for (rel, lines, bytes, checksum) in manifest {
    let text = ca_cli_read(rfs, CA_CLI_BASE + "repo/" + rel)
    assert_true(
      ca_cli_count_lines(text) == lines,
      msg=rel +
        " line count " +
        ca_cli_count_lines(text).to_string() +
        " != " +
        lines.to_string(),
    )
    assert_true(
      ca_cli_bytes(text).length() == bytes,
      msg=rel +
        " UTF-8 byte length " +
        ca_cli_bytes(text).length().to_string() +
        " != " +
        bytes.to_string(),
    )
    assert_true(
      ca_cli_checksum(text) == checksum,
      msg=rel + " checksum " + ca_cli_checksum(text) + " != " + checksum,
    )
  }
  let expected = ca_cli_read(rfs, CA_CLI_BASE + "expected/overview.md")
  assert_true(
    ca_cli_count_lines(expected) == 96,
    msg="expected page line count " +
      ca_cli_count_lines(expected).to_string() +
      " != 96",
  )
  assert_true(
    ca_cli_bytes(expected).length() == 6252,
    msg="expected page bytes " +
      ca_cli_bytes(expected).length().to_string() +
      " != 6252",
  )
  assert_true(
    ca_cli_checksum(expected) == CA_CLI_EXPECTED_CHECKSUM,
    msg="expected page checksum " +
      ca_cli_checksum(expected) +
      " != " +
      CA_CLI_EXPECTED_CHECKSUM,
  )
  assert_true(
    ca_cli_checksum(ca_cli_strip_frontmatter(expected)) ==
    CA_CLI_EXPECTED_BODY_CHECKSUM,
    msg="expected page body checksum matches the app-level acceptance page",
  )
  assert_true(
    ca_cli_checksum(
      ca_cli_trim_end(ca_cli_read(rfs, CA_CLI_BASE + "replay/overview.json")),
    ) !=
    "",
    msg="replay PageJson fixture is present",
  )
}

///|
test "citation acceptance CLI: default generate publishes the expected page and strict validate passes" {
  let rfs = @cli.real_file_system()
  let expected = ca_cli_read(rfs, CA_CLI_BASE + "expected/overview.md")
  let (files, model, session, fs, _io) = ca_cli_generate_default(rfs)
  assert_true(
    model.recorded_count() == 1,
    msg="one page means exactly one model call, got " +
      model.recorded_count().to_string(),
  )
  let page = ca_cli_page_text(files)
  assert_true(
    page == expected,
    msg="generated page equals expected/overview.md byte for byte",
  )
  assert_true(
    page.contains(CA_CLI_LEDGER_LINK),
    msg="page shows [src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)",
  )
  let leaks = ca_cli_bare_findings(page, ca_cli_evidence_ids())
  assert_true(
    leaks.length() == 0,
    msg="no bare evidence id outside legal link targets: " + ca_cli_dump(leaks),
  )
  // The expected page carries the exact block/section citations and the system
  // frontmatter (deterministic placeholder timestamp, fixed model/language).
  assert_true(
    page.contains(
      "**图表来源**：[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)、[src/entry.mbt:L1-L12](../../src/entry.mbt#L1-L12)",
    ),
    msg="mermaid source line present",
  )
  assert_true(
    page.contains(
      "**表格来源**：[src/money.mbt:L1-L27](../../src/money.mbt#L1-L27)",
    ),
    msg="table source line present",
  )
  assert_true(
    page.contains(
      "**来源**：[src/report.mbt:L1-L18](../../src/report.mbt#L1-L18)、[src/formatter.mbt:L1-L30](../../src/formatter.mbt#L1-L30)",
    ),
    msg="citation source line present",
  )
  assert_true(
    page.contains(
      "**代码来源**：[src/entry.mbt:L1-L12](../../src/entry.mbt#L1-L12)",
    ),
    msg="code source line present (ADR-010 C)",
  )
  assert_true(
    page.contains("**列表来源**：[README.md:L1-L6](../../README.md#L1-L6)"),
    msg="list source line present (ADR-010 C)",
  )
  assert_true(
    page.contains("generated_at: \"1970-01-01T00:00:00Z\""),
    msg="generated_at is the deterministic placeholder",
  )
  // Report and IR sidecar provenance.
  let report = match ca_cli_find(files, "wiki/report.json") {
    Some(text) => text
    None => abort("report.json is missing")
  }
  assert_true(
    report.contains("\"not_run\":[]"),
    msg="successful PageJson run reports no not_run families: " + report,
  )
  assert_true(
    report.contains("\"references\":{\"errors\":0,\"warnings\":0}"),
    msg="references ran and found zero issues: " + report,
  )
  assert_true(
    report.contains("\"frontmatter\":{\"errors\":0,\"warnings\":0}"),
    msg="frontmatter ran and found zero issues: " + report,
  )
  assert_true(
    report.contains("\"contract\":{\"errors\":0,\"warnings\":0}"),
    msg="contract ran and found zero issues: " + report,
  )
  assert_true(
    ca_cli_has_file(files, ".moonwiki/ir/overview/overview.json"),
    msg="templated PageIr sidecar is published",
  )
  let state_text = ca_cli_state_text(files)
  let state = match @session.parse_workspace_state(state_text) {
    Ok(s) => s
    Err(e) => abort("published state must parse: " + e.message())
  }
  assert_true(state.complete, msg="clean run records complete=true")
  assert_true(state.pages.length() == 1, msg="state covers the single page")
  assert_true(
    state.pages[0].page_id == "overview",
    msg="state page id is overview",
  )
  // ADR-010 §G + ADR-013/ADR-014: the page protocol token carries the citation
  // render contract and structure@2; new state never records an older token.
  assert_true(
    state.prompt_version == "page-json@1+citation-render@1+structure@2",
    msg="state prompt_version records page-json@1+citation-render@1+structure@2, got " +
      state.prompt_version,
  )
  // Strict validate over the published wiki exits 0.
  let (io2, out2, err2) = @cli.capturing_stdio()
  let strict = @cli.run_validate_fake(
    ca_cli_validate_flags(["mw", "validate", ".", "--out", "wiki", "--strict"]),
    fs,
    session,
    io2,
  )
  assert_true(
    @cli.exit_code_of(strict) == 0,
    msg="strict validate exits 0, got " +
      @cli.exit_code_of(strict).to_string() +
      " out=" +
      ca_cli_dump(out2) +
      " err=" +
      ca_cli_dump(err2),
  )
  assert_true(
    ca_cli_dump(out2).contains("is_ok: true"),
    msg="strict validate reports is_ok: true: " + ca_cli_dump(out2),
  )
  assert_true(
    ca_cli_dump(out2).contains("error_pages: 0"),
    msg="strict validate reports zero error pages: " + ca_cli_dump(out2),
  )
  // Normal validate also passes.
  let (io3, _out3, err3) = @cli.capturing_stdio()
  let normal = @cli.run_validate_fake(
    ca_cli_validate_flags(["mw", "validate", ".", "--out", "wiki"]),
    fs,
    session,
    io3,
  )
  assert_true(
    @cli.exit_code_of(normal) == 0,
    msg="normal validate exits 0, got " +
      @cli.exit_code_of(normal).to_string() +
      " err=" +
      ca_cli_dump(err3),
  )
  session.close()
}

///|
test "citation acceptance CLI: tampered anchor fails strict validate with exit 6" {
  let rfs = @cli.real_file_system()
  let (files, _model, session, fs, _io) = ca_cli_generate_default(rfs)
  let page = ca_cli_page_text(files)
  let tampered = page.replace_all(old="#L12-L18)", new="#L12-L19)")
  assert_true(tampered != page, msg="anchor tamper changed the page")
  ca_cli_replace_file(files, "wiki/overview/overview.md", tampered)
  let (io, out, err) = @cli.capturing_stdio()
  let strict = @cli.run_validate_fake(
    ca_cli_validate_flags(["mw", "validate", ".", "--out", "wiki", "--strict"]),
    fs,
    session,
    io,
  )
  assert_true(
    @cli.exit_code_of(strict) == 6,
    msg="tampered anchor maps to exit 6, got " +
      @cli.exit_code_of(strict).to_string() +
      " out=" +
      ca_cli_dump(out) +
      " err=" +
      ca_cli_dump(err),
  )
  assert_true(
    ca_cli_dump(out).contains("is_ok: false"),
    msg="tampered anchor reports is_ok: false: " + ca_cli_dump(out),
  )
  assert_true(
    ca_cli_dump(out).contains("error_pages: 1"),
    msg="tampered anchor counts one error page: " + ca_cli_dump(out),
  )
  assert_true(
    ca_cli_dump(err).contains("error:"),
    msg="tampered anchor emits an error diagnostic: " + ca_cli_dump(err),
  )
  // The anchor tamper also trips the rendered-citation audit and the link
  // allowlist; both strict and plain validate must report the citation code.
  assert_true(
    ca_cli_lines_contain(err, "error: citation: overview/overview.md:"),
    msg="tampered anchor emits a citation diagnostic: " + ca_cli_dump(err),
  )
  assert_true(
    ca_cli_lines_contain(err, "citation_mismatch"),
    msg="tampered anchor reports citation_mismatch: " + ca_cli_dump(err),
  )
  let (io2, out2, err2) = @cli.capturing_stdio()
  let normal = @cli.run_validate_fake(
    ca_cli_validate_flags(["mw", "validate", ".", "--out", "wiki"]),
    fs,
    session,
    io2,
  )
  assert_true(
    @cli.exit_code_of(normal) == 6,
    msg="plain validate also exits 6 on a tampered anchor, got " +
      @cli.exit_code_of(normal).to_string() +
      " out=" +
      ca_cli_dump(out2) +
      " err=" +
      ca_cli_dump(err2),
  )
  assert_true(
    ca_cli_lines_contain(err2, "error: citation: overview/overview.md:"),
    msg="plain validate emits the citation diagnostic: " + ca_cli_dump(err2),
  )
  assert_true(
    ca_cli_lines_contain(err2, "citation_mismatch"),
    msg="plain validate reports citation_mismatch: " + ca_cli_dump(err2),
  )
  session.close()
}

// ---------------------------------------------------------------------------
// Wave 2b helpers: audit-only tampering, retired protocol state, formatting
// ---------------------------------------------------------------------------

///|
const CA_CLI_CLAIM_PREFIX : String = "Ledger 的公开算术入口位于第 12 至 18 行"

///|
const CA_CLI_MONEY_LINK : String = "[src/money.mbt:L1-L27](../../src/money.mbt#L1-L27)"

///|
const CA_CLI_FORMATTER_LINK : String = "[src/formatter.mbt:L1-L30](../../src/formatter.mbt#L1-L30)"

///|
const CA_CLI_STORAGE_LINK : String = "[src/storage.mbt:L1-L30](../../src/storage.mbt#L1-L30)"

///|
const CA_CLI_REPORT_LINK : String = "[src/report.mbt:L1-L18](../../src/report.mbt#L1-L18)"

///|
const CA_CLI_ENTRY_LINK : String = "[src/entry.mbt:L1-L12](../../src/entry.mbt#L1-L12)"

///|
const CA_CLI_README_LINK : String = "[README.md:L1-L6](../../README.md#L1-L6)"

///|
fn ca_cli_citation_links() -> Array[String] {
  [
    CA_CLI_LEDGER_LINK,
    CA_CLI_MONEY_LINK,
    CA_CLI_FORMATTER_LINK,
    CA_CLI_STORAGE_LINK,
    CA_CLI_REPORT_LINK,
    CA_CLI_ENTRY_LINK,
    CA_CLI_README_LINK,
  ]
}

///|
fn ca_cli_lines_contain(lines : Array[String], needle : String) -> Bool {
  for line in lines {
    if line.contains(needle) {
      return true
    }
  }
  false
}

///|
fn ca_cli_rejoin_lines(lines : Array[String]) -> String {
  let buf = StringBuilder()
  let mut i = 0
  while i < lines.length() {
    if i > 0 {
      buf.write_string("\n")
    }
    buf.write_string(lines[i])
    i = i + 1
  }
  buf.to_string()
}

///|
/// Replace the first occurrence of `old` on the first line containing
/// `line_contains`; abort when the anchor or token is missing.
fn ca_cli_replace_in_line(
  markdown : String,
  line_contains : String,
  old : String,
  new : String,
) -> String {
  let out : Array[String] = []
  let mut hit = false
  for raw in markdown.split("\n") {
    let line = raw.to_owned()
    if !hit && line.contains(line_contains) && line.contains(old) {
      out.push(line.replace_all(old~, new~))
      hit = true
    } else {
      out.push(line)
    }
  }
  if !hit {
    abort("ca_cli_replace_in_line: anchor or token not found: " + line_contains)
  }
  ca_cli_rejoin_lines(out)
}

///|
fn ca_cli_strip_citation_links(markdown : String) -> String {
  let mut out = markdown
  for link in ca_cli_citation_links() {
    out = out.replace_all(old=link, new="")
  }
  out
}

///|
fn ca_cli_update_flags(args : Array[String]) -> @cli.UpdateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Update(f)) => f
    Ok(_) => abort("expected Update command")
    Err(e) => abort("parse update: " + e)
  }
}

///|
/// Rewrite the state prompt token to an arbitrary historical token.
fn ca_cli_rewrite_state_token(state_text : String, token : String) -> String {
  let current = @session.workspace_state_prompt_version
  let old = "\"prompt_version\":\"" + current + "\""
  let retired = "\"prompt_version\":\"" + token + "\""
  let updated = state_text.replace_all(old~, new=retired)
  if updated == state_text {
    abort(
      "state does not carry the current prompt token " +
      current +
      ": " +
      state_text,
    )
  }
  updated
}

///|
/// Rewrite the state prompt token to the retired page-json@1 token.
fn ca_cli_retire_state_token(state_text : String) -> String {
  ca_cli_rewrite_state_token(state_text, "page-json@1")
}

///|
fn ca_cli_validate_page_name(page_path : String) -> String {
  if page_path.has_prefix("wiki/") {
    page_path[5:page_path.length()].to_owned()
  } else {
    page_path
  }
}

///|
fn[G : @spi.GitAccess, M, E] ca_cli_run_validate(
  fs : @cli.FakeFileSystem,
  session : @session.Session[G, M, E],
  args : Array[String],
) -> (Int32, Array[String], Array[String]) {
  let (io, out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_validate_fake(
    ca_cli_validate_flags(args),
    fs,
    session,
    io,
  )
  (@cli.exit_code_of(outcome), out, err)
}

///|
/// Replace the acceptance page with an audit-only tamper and assert that both
/// strict and plain validate exit 6 with `error: citation: <page>: <code>`,
/// while links / references / contract / mermaid / frontmatter keep passing.
fn[G : @spi.GitAccess, M, E] ca_cli_expect_citation_failure(
  files : Array[(String, String)],
  fs : @cli.FakeFileSystem,
  session : @session.Session[G, M, E],
  tampered : String,
  code : String,
  label : String,
) -> Unit raise {
  let page_path = "wiki/overview/overview.md"
  ca_cli_replace_file(files, page_path, tampered)
  let page_name = ca_cli_validate_page_name(page_path)
  let (strict_code, strict_out, strict_err) = ca_cli_run_validate(fs, session, [
    "mw", "validate", ".", "--out", "wiki", "--strict",
  ])
  assert_true(
    strict_code == 6,
    msg=label +
      " strict exit 6, got " +
      strict_code.to_string() +
      " err=" +
      ca_cli_dump(strict_err),
  )
  assert_true(
    ca_cli_lines_contain(strict_err, "error: citation: " + page_name + ":"),
    msg=label + " strict citation diagnostic: " + ca_cli_dump(strict_err),
  )
  assert_true(
    ca_cli_lines_contain(strict_err, code),
    msg=label + " strict code " + code + ": " + ca_cli_dump(strict_err),
  )
  assert_true(
    !ca_cli_lines_contain(strict_err, "error: links:"),
    msg=label + " links must pass: " + ca_cli_dump(strict_err),
  )
  assert_true(
    !ca_cli_lines_contain(strict_err, "error: references:"),
    msg=label + " references must pass: " + ca_cli_dump(strict_err),
  )
  assert_true(
    !ca_cli_lines_contain(strict_err, "error: contract:"),
    msg=label + " contract must pass: " + ca_cli_dump(strict_err),
  )
  assert_true(
    !ca_cli_lines_contain(strict_err, "error: mermaid:") &&
    !ca_cli_lines_contain(strict_err, "error: frontmatter:"),
    msg=label + " mermaid/frontmatter must pass: " + ca_cli_dump(strict_err),
  )
  assert_true(
    ca_cli_lines_contain(strict_out, "is_ok: false") &&
    ca_cli_lines_contain(strict_out, "error_pages: 1"),
    msg=label + " strict summary: " + ca_cli_dump(strict_out),
  )
  let (normal_code, normal_out, normal_err) = ca_cli_run_validate(fs, session, [
    "mw", "validate", ".", "--out", "wiki",
  ])
  assert_true(
    normal_code == 6,
    msg=label +
      " normal exit 6, got " +
      normal_code.to_string() +
      " err=" +
      ca_cli_dump(normal_err),
  )
  assert_true(
    ca_cli_lines_contain(normal_err, "error: citation: " + page_name + ":"),
    msg=label + " normal citation diagnostic: " + ca_cli_dump(normal_err),
  )
  assert_true(
    ca_cli_lines_contain(normal_err, code),
    msg=label + " normal code " + code + ": " + ca_cli_dump(normal_err),
  )
  assert_true(
    ca_cli_lines_contain(normal_out, "is_ok: false") &&
    ca_cli_lines_contain(normal_out, "error_pages: 1"),
    msg=label + " normal summary: " + ca_cli_dump(normal_out),
  )
}

// ---------------------------------------------------------------------------
// Wave 2b tests: audit-only tampering, json-only CLI, retired state gate
// ---------------------------------------------------------------------------

///|
test "citation acceptance CLI: audit-only tampering fails strict and plain validate with exit 6" {
  let rfs = @cli.real_file_system()
  let (files, _gen_model, session, fs, _io) = ca_cli_generate_default(rfs)
  let original = ca_cli_page_text(files)
  let claim_prefix = CA_CLI_CLAIM_PREFIX
  // (1) only the label line range is wrong; the href stays the allowlisted #L12-L18.
  let label_mismatch = ca_cli_replace_in_line(
    original,
    claim_prefix,
    CA_CLI_LEDGER_LINK,
    "[src/ledger.mbt:L1-L11](../../src/ledger.mbt#L12-L18)",
  )
  assert_true(label_mismatch != original, msg="label-mismatch tamper applied")
  ca_cli_expect_citation_failure(
    files, fs, session, label_mismatch, "citation_mismatch", "label-line-mismatch",
  )
  // (2) the label loses its line range while the href keeps #L12-L18.
  let label_no_range = ca_cli_replace_in_line(
    original,
    claim_prefix,
    CA_CLI_LEDGER_LINK,
    "[src/ledger.mbt](../../src/ledger.mbt#L12-L18)",
  )
  assert_true(label_no_range != original, msg="label-no-range tamper applied")
  ca_cli_expect_citation_failure(
    files, fs, session, label_no_range, "citation_line_missing", "label-no-range",
  )
  // (3) the claim inline citation is removed; header/section/other citations stay.
  let claim_removed = ca_cli_replace_in_line(
    original,
    claim_prefix,
    CA_CLI_LEDGER_LINK,
    "",
  )
  assert_true(claim_removed != original, msg="claim-citation removal applied")
  ca_cli_expect_citation_failure(
    files, fs, session, claim_removed, "citation_missing", "claim-citation-removed",
  )
  // (4) every citation link is removed from the page.
  let all_removed = ca_cli_strip_citation_links(original)
  assert_true(
    all_removed != original && !all_removed.contains("](../../"),
    msg="all citation links stripped",
  )
  ca_cli_expect_citation_failure(
    files, fs, session, all_removed, "citation_missing", "all-citations-removed",
  )
  // (5) a bare evidence id leaks into prose (non-fenced, non-link).
  let leak_anchor = "并重新运行完整门禁。"
  assert_true(
    original.contains(leak_anchor),
    msg="leak injection anchor present",
  )
  let leaked = original.replace_all(
    old=leak_anchor,
    new=leak_anchor + "裸 src/ledger.mbt#L12-L18。",
  )
  assert_true(leaked != original, msg="bare-id injection applied")
  ca_cli_expect_citation_failure(
    files, fs, session, leaked, "citation_id_leaked", "bare-evidence-id",
  )
  // (6) forged citation to evidence offered in the pool but never cited by the
  // page IR; the href is allowlisted so links keep passing.
  let forged = original.replace_all(
    old=leak_anchor,
    new=leak_anchor + "[src/ledger.mbt:L1-L11](../../src/ledger.mbt#L1-L11)",
  )
  assert_true(forged != original, msg="forged pool citation applied")
  ca_cli_expect_citation_failure(
    files, fs, session, forged, "citation_mismatch", "forged-pool-citation",
  )
  // Restoring the clean page makes strict validate pass again.
  ca_cli_replace_file(files, "wiki/overview/overview.md", original)
  let (code, out, err) = ca_cli_run_validate(fs, session, [
    "mw", "validate", ".", "--out", "wiki", "--strict",
  ])
  assert_true(
    code == 0,
    msg="restored page passes strict validate, got " +
      code.to_string() +
      " err=" +
      ca_cli_dump(err),
  )
  assert_true(
    ca_cli_lines_contain(out, "is_ok: true"),
    msg="restored page reports is_ok: true: " + ca_cli_dump(out),
  )
  session.close()
}

///|
test "citation acceptance CLI: --output-format markdown is refused with exit 2 before model or artifacts" {
  let rfs = @cli.real_file_system()
  let body = ca_cli_trim_end(
    ca_cli_read(rfs, CA_CLI_BASE + "replay/overview.json"),
  )
  // The flag value still parses lexically (ca_cli_generate_flags aborts on a
  // parse error); the persist runner refuses it before any model call/artifact.
  // generate
  let (gen_session, gen_model) = ca_cli_session(rfs, body)
  let (gfs, gfiles, _gdirs) = @cli.fake_file_system()
  let (gio, _gout, gerr) = @cli.capturing_stdio()
  let gen = @cli.run_generate_persist_fake(
    ca_cli_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--output-format", "markdown",
    ]),
    gen_session,
    gfs,
    gio,
  )
  assert_true(
    @cli.exit_code_of(gen) == 2,
    msg="markdown generate exits 2, got " +
      @cli.exit_code_of(gen).to_string() +
      " err=" +
      ca_cli_dump(gerr),
  )
  assert_true(
    gen_model.recorded_count() == 0,
    msg="no model call before the format refusal, got " +
      gen_model.recorded_count().to_string(),
  )
  assert_true(
    gfiles.length() == 0,
    msg="no artifact written before the format refusal: " +
      ca_cli_dump(gfiles.map(fn(p) { p.0 })),
  )
  assert_true(
    ca_cli_lines_contain(
      gerr, "Markdown 仅作为 PageJson 的渲染产物存在",
    ),
    msg="refusal says Markdown is only a PageJson rendering product: " +
      ca_cli_dump(gerr),
  )
  assert_true(
    ca_cli_lines_contain(gerr, "--output-format json"),
    msg="refusal points at the default json flag: " + ca_cli_dump(gerr),
  )
  assert_true(
    !ca_cli_lines_contain(gerr, "error: internal:"),
    msg=ca_cli_dump(gerr),
  )
  gen_session.close()
  // update
  let (upd_session, upd_model) = ca_cli_session(rfs, body)
  let (ufs, ufiles, _udirs) = @cli.fake_file_system()
  let (uio, _uout, uerr) = @cli.capturing_stdio()
  let upd = @cli.run_update_persist_fake(
    ca_cli_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--output-format", "markdown",
    ]),
    upd_session,
    ufs,
    uio,
  )
  assert_true(
    @cli.exit_code_of(upd) == 2,
    msg="markdown update exits 2, got " +
      @cli.exit_code_of(upd).to_string() +
      " err=" +
      ca_cli_dump(uerr),
  )
  assert_true(
    upd_model.recorded_count() == 0,
    msg="update makes no model call, got " +
      upd_model.recorded_count().to_string(),
  )
  assert_true(
    ufiles.length() == 0,
    msg="update writes no artifact: " + ca_cli_dump(ufiles.map(fn(p) { p.0 })),
  )
  assert_true(
    ca_cli_lines_contain(
      uerr, "Markdown 仅作为 PageJson 的渲染产物存在",
    ),
    msg="update refusal text: " + ca_cli_dump(uerr),
  )
  assert_true(
    ca_cli_lines_contain(uerr, "--output-format json"),
    msg="update refusal points at json: " + ca_cli_dump(uerr),
  )
  upd_session.close()
}

///|
test "citation acceptance CLI: old-protocol state auto-regenerates all pages on update and generate" {
  let rfs = @cli.real_file_system()
  let expected = ca_cli_read(rfs, CA_CLI_BASE + "expected/overview.md")
  let body = ca_cli_trim_end(
    ca_cli_read(rfs, CA_CLI_BASE + "replay/overview.json"),
  )
  let old_token = "page-json@1"
  let new_token = @session.workspace_state_prompt_version
  assert_true(
    new_token == "page-json@1+citation-render@1+structure@2",
    msg="workspace_state_prompt_version carries the citation render contract and structure@2: " +
      new_token,
  )
  let (files, _gen_model, gen_session, fs, _gen_io) = ca_cli_generate_default(
    rfs,
  )
  gen_session.close()
  let state0 = ca_cli_state_text(files)
  assert_true(
    state0.contains("\"prompt_version\":\"" + new_token + "\""),
    msg="baseline state carries the current token: " + state0,
  )
  ca_cli_replace_file(
    files,
    ".moonwiki/state.json",
    ca_cli_retire_state_token(state0),
  )
  // update over the retired state without manual edits: warn + regenerate all pages.
  let (upd_session, upd_model) = ca_cli_session(rfs, body)
  let (uio, uout, uerr) = @cli.capturing_stdio()
  let upd = @cli.run_update_persist_fake(
    ca_cli_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
    ]),
    upd_session,
    fs,
    uio,
  )
  assert_true(
    @cli.exit_code_of(upd) == 0,
    msg="retired-state update exits 0, got " +
      @cli.exit_code_of(upd).to_string() +
      " err=" +
      ca_cli_dump(uerr),
  )
  assert_true(
    upd_model.recorded_count() == 1,
    msg="all planned pages regenerate, got " +
      upd_model.recorded_count().to_string(),
  )
  assert_true(
    ca_cli_lines_contain(
      uerr,
      "warning: workspace state protocol " +
      old_token +
      " is retired; regenerating all pages under " +
      new_token,
    ),
    msg="retired protocol warning names both tokens: " + ca_cli_dump(uerr),
  )
  assert_true(
    ca_cli_lines_contain(uout, "no_change: false") &&
    ca_cli_lines_contain(uout, "regenerated: 1") &&
    ca_cli_lines_contain(uout, "preserved: 0"),
    msg="retired-state update summary: " + ca_cli_dump(uout),
  )
  assert_true(
    ca_cli_page_text(files) == expected,
    msg="update regenerated the page to expected/overview.md",
  )
  let state1 = ca_cli_state_text(files)
  assert_true(
    state1.contains("\"prompt_version\":\"" + new_token + "\""),
    msg="update state records the new token: " + state1,
  )
  assert_true(
    !state1.contains("\"prompt_version\":\"" + old_token + "\""),
    msg="retired token is gone from state: " + state1,
  )
  upd_session.close()
  // generate over a retired state without manual edits: warn + regenerate.
  ca_cli_replace_file(
    files,
    ".moonwiki/state.json",
    ca_cli_retire_state_token(state1),
  )
  let (gen_session2, gen_model2) = ca_cli_session(rfs, body)
  let (gio2, _gout2, gerr2) = @cli.capturing_stdio()
  let gen2 = @cli.run_generate_persist_fake(
    ca_cli_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible",
    ]),
    gen_session2,
    fs,
    gio2,
  )
  assert_true(
    @cli.exit_code_of(gen2) == 0,
    msg="retired-state generate exits 0, got " +
      @cli.exit_code_of(gen2).to_string() +
      " err=" +
      ca_cli_dump(gerr2),
  )
  assert_true(
    gen_model2.recorded_count() == 1,
    msg="generate regenerates the page, got " +
      gen_model2.recorded_count().to_string(),
  )
  assert_true(
    ca_cli_lines_contain(
      gerr2,
      "warning: workspace state protocol " +
      old_token +
      " is retired; regenerating all pages under " +
      new_token,
    ),
    msg="generate retired-protocol warning names both tokens: " +
      ca_cli_dump(gerr2),
  )
  assert_true(
    ca_cli_page_text(files) == expected,
    msg="generate refreshed the page to expected/overview.md",
  )
  let state2 = ca_cli_state_text(files)
  assert_true(
    state2.contains("\"prompt_version\":\"" + new_token + "\""),
    msg="generate state records the new token: " + state2,
  )
  gen_session2.close()
}

///|
test "citation acceptance CLI: old-protocol manual edit requires --force on update" {
  let rfs = @cli.real_file_system()
  let expected = ca_cli_read(rfs, CA_CLI_BASE + "expected/overview.md")
  let body = ca_cli_trim_end(
    ca_cli_read(rfs, CA_CLI_BASE + "replay/overview.json"),
  )
  let old_token = "page-json@1"
  let new_token = @session.workspace_state_prompt_version
  let (files, _gen_model, gen_session, fs, _gen_io) = ca_cli_generate_default(
    rfs,
  )
  gen_session.close()
  let state0 = ca_cli_state_text(files)
  ca_cli_replace_file(
    files,
    ".moonwiki/state.json",
    ca_cli_retire_state_token(state0),
  )
  let manual = "# Hand edited\n\nMy own review notes for the Ledger demo.\n"
  ca_cli_replace_file(files, "wiki/overview/overview.md", manual)
  // Without --force: exit 2 before any model call; manual edit and old state stay.
  let (blocked_session, blocked_model) = ca_cli_session(rfs, body)
  let (bio, _bout, berr) = @cli.capturing_stdio()
  let blocked = @cli.run_update_persist_fake(
    ca_cli_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
    ]),
    blocked_session,
    fs,
    bio,
  )
  assert_true(
    @cli.exit_code_of(blocked) == 2,
    msg="retired state + manual edit without --force exits 2, got " +
      @cli.exit_code_of(blocked).to_string() +
      " err=" +
      ca_cli_dump(berr),
  )
  assert_true(
    blocked_model.recorded_count() == 0,
    msg="no model call before the retired-state gate, got " +
      blocked_model.recorded_count().to_string(),
  )
  assert_true(
    ca_cli_lines_contain(berr, "--force"),
    msg="refusal requires --force: " + ca_cli_dump(berr),
  )
  assert_true(
    ca_cli_lines_contain(berr, "retired"),
    msg="refusal states the old protocol is retired: " + ca_cli_dump(berr),
  )
  assert_true(
    ca_cli_lines_contain(berr, old_token) &&
    ca_cli_lines_contain(berr, new_token),
    msg="refusal names the old and new protocol tokens: " + ca_cli_dump(berr),
  )
  assert_true(
    ca_cli_page_text(files) == manual,
    msg="manual edit is untouched on refusal",
  )
  let state_blocked = ca_cli_state_text(files)
  assert_true(
    state_blocked.contains("\"prompt_version\":\"" + old_token + "\"") &&
    !state_blocked.contains("\"prompt_version\":\"" + new_token + "\""),
    msg="state is not rewritten on refusal: " + state_blocked,
  )
  blocked_session.close()
  // With --force: exit 0, page regenerated, manual edit overwritten, new token.
  let (forced_session, forced_model) = ca_cli_session(rfs, body)
  let (fio, fout, ferr) = @cli.capturing_stdio()
  let forced = @cli.run_update_persist_fake(
    ca_cli_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--force",
    ]),
    forced_session,
    fs,
    fio,
  )
  assert_true(
    @cli.exit_code_of(forced) == 0,
    msg="forced update exits 0, got " +
      @cli.exit_code_of(forced).to_string() +
      " err=" +
      ca_cli_dump(ferr),
  )
  assert_true(
    forced_model.recorded_count() == 1,
    msg="--force regenerates the page, got " +
      forced_model.recorded_count().to_string(),
  )
  assert_true(
    ca_cli_lines_contain(
      ferr,
      "is retired; regenerating all pages under " + new_token,
    ),
    msg="forced run still warns about the retired protocol: " +
      ca_cli_dump(ferr),
  )
  assert_true(
    ca_cli_lines_contain(fout, "regenerated: 1") &&
    ca_cli_lines_contain(fout, "no_change: false"),
    msg="forced update summary: " + ca_cli_dump(fout),
  )
  assert_true(
    ca_cli_page_text(files) == expected,
    msg="--force overwrote the manual edit with the regenerated page",
  )
  let state_after = ca_cli_state_text(files)
  assert_true(
    state_after.contains("\"prompt_version\":\"" + new_token + "\""),
    msg="forced update writes the new protocol token: " + state_after,
  )
  forced_session.close()
}

///|
test "citation acceptance CLI: pre-C2 combined protocol state upgrades and gates manual edits" {
  // ADR-013/ADR-014: the previous combined token
  // `page-json@1+citation-render@1` is treated exactly like any other retired
  // protocol token (auto-regenerate without manual edits; exit 2 with manual
  // edits unless --force).
  let rfs = @cli.real_file_system()
  let expected = ca_cli_read(rfs, CA_CLI_BASE + "expected/overview.md")
  let body = ca_cli_trim_end(
    ca_cli_read(rfs, CA_CLI_BASE + "replay/overview.json"),
  )
  let old_token = "page-json@1+citation-render@1"
  let new_token = @session.workspace_state_prompt_version
  assert_true(
    old_token != new_token,
    msg="pre-C2 combined token must be retired: " + new_token,
  )
  let (files, _gen_model, gen_session, fs, _gen_io) = ca_cli_generate_default(
    rfs,
  )
  gen_session.close()
  let state0 = ca_cli_state_text(files)
  ca_cli_replace_file(
    files,
    ".moonwiki/state.json",
    ca_cli_rewrite_state_token(state0, old_token),
  )
  // Without manual edits: warning + full regeneration under the new token.
  let (upd_session, upd_model) = ca_cli_session(rfs, body)
  let (uio, _uout, uerr) = @cli.capturing_stdio()
  let upd = @cli.run_update_persist_fake(
    ca_cli_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
    ]),
    upd_session,
    fs,
    uio,
  )
  assert_true(
    @cli.exit_code_of(upd) == 0,
    msg="pre-C2 retired-state update exits 0, got " +
      @cli.exit_code_of(upd).to_string() +
      " err=" +
      ca_cli_dump(uerr),
  )
  assert_true(
    upd_model.recorded_count() == 1,
    msg="all planned pages regenerate, got " +
      upd_model.recorded_count().to_string(),
  )
  assert_true(
    ca_cli_lines_contain(
      uerr,
      "warning: workspace state protocol " +
      old_token +
      " is retired; regenerating all pages under " +
      new_token,
    ),
    msg="pre-C2 retirement warning names both tokens: " + ca_cli_dump(uerr),
  )
  assert_true(
    ca_cli_page_text(files) == expected,
    msg="regenerated page matches expected/overview.md",
  )
  let state1 = ca_cli_state_text(files)
  assert_true(
    state1.contains("\"prompt_version\":\"" + new_token + "\"") &&
    !state1.contains("\"prompt_version\":\"" + old_token + "\""),
    msg="state upgraded to the new token: " + state1,
  )
  upd_session.close()
  // Manual edit under the retired token: exit 2 without --force, no model call.
  let (files2, _gen_model2, gen_session2, fs2, _gen_io2) = ca_cli_generate_default(
    rfs,
  )
  gen_session2.close()
  let state2 = ca_cli_state_text(files2)
  ca_cli_replace_file(
    files2,
    ".moonwiki/state.json",
    ca_cli_rewrite_state_token(state2, old_token),
  )
  let manual = "# Hand edited\n\nMy own review notes for the Ledger demo.\n"
  ca_cli_replace_file(files2, "wiki/overview/overview.md", manual)
  let (blocked_session, blocked_model) = ca_cli_session(rfs, body)
  let (bio, _bout, berr) = @cli.capturing_stdio()
  let blocked = @cli.run_update_persist_fake(
    ca_cli_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
    ]),
    blocked_session,
    fs2,
    bio,
  )
  assert_true(
    @cli.exit_code_of(blocked) == 2,
    msg="pre-C2 retired state + manual edit exits 2, got " +
      @cli.exit_code_of(blocked).to_string() +
      " err=" +
      ca_cli_dump(berr),
  )
  assert_true(
    blocked_model.recorded_count() == 0,
    msg="no model call before the retired-state gate",
  )
  assert_true(
    ca_cli_page_text(files2) == manual,
    msg="manual edit untouched on refusal",
  )
  let state_blocked = ca_cli_state_text(files2)
  assert_true(
    state_blocked.contains("\"prompt_version\":\"" + old_token + "\""),
    msg="retired state untouched on refusal: " + state_blocked,
  )
  blocked_session.close()
  let (forced_session, forced_model) = ca_cli_session(rfs, body)
  let (fio, _fout, ferr) = @cli.capturing_stdio()
  let forced = @cli.run_update_persist_fake(
    ca_cli_update_flags([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
      "--force",
    ]),
    forced_session,
    fs2,
    fio,
  )
  assert_true(
    @cli.exit_code_of(forced) == 0,
    msg="pre-C2 retired state + --force exits 0, got " +
      @cli.exit_code_of(forced).to_string() +
      " err=" +
      ca_cli_dump(ferr),
  )
  assert_true(
    forced_model.recorded_count() == 1,
    msg="--force regenerates the page",
  )
  assert_true(
    ca_cli_page_text(files2) == expected,
    msg="--force overwrites the manual edit under the new protocol",
  )
  let state_forced = ca_cli_state_text(files2)
  assert_true(
    state_forced.contains("\"prompt_version\":\"" + new_token + "\""),
    msg="forced run records the new token: " + state_forced,
  )
  forced_session.close()
  // generate over the pre-C2 combined token without manual edits: warn + regenerate.
  ca_cli_replace_file(
    files2,
    ".moonwiki/state.json",
    ca_cli_rewrite_state_token(state_forced, old_token),
  )
  let (gen_session, gen_model) = ca_cli_session(rfs, body)
  let (gio, _gout, gerr) = @cli.capturing_stdio()
  let gen = @cli.run_generate_persist_fake(
    ca_cli_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible",
    ]),
    gen_session,
    fs2,
    gio,
  )
  assert_true(
    @cli.exit_code_of(gen) == 0,
    msg="pre-C2 retired-state generate exits 0, got " +
      @cli.exit_code_of(gen).to_string() +
      " err=" +
      ca_cli_dump(gerr),
  )
  assert_true(
    gen_model.recorded_count() == 1,
    msg="generate regenerates the page",
  )
  assert_true(
    ca_cli_lines_contain(
      gerr,
      "warning: workspace state protocol " +
      old_token +
      " is retired; regenerating all pages under " +
      new_token,
    ),
    msg="generate retirement warning names both tokens: " + ca_cli_dump(gerr),
  )
  assert_true(
    ca_cli_page_text(files2) == expected,
    msg="generate refreshed the page to expected/overview.md",
  )
  let state_gen = ca_cli_state_text(files2)
  assert_true(
    state_gen.contains("\"prompt_version\":\"" + new_token + "\""),
    msg="generate wrote the new token: " + state_gen,
  )
  gen_session.close()
}

///|
test "citation acceptance CLI: old-protocol manual edit gates generate too" {
  let rfs = @cli.real_file_system()
  let expected = ca_cli_read(rfs, CA_CLI_BASE + "expected/overview.md")
  let body = ca_cli_trim_end(
    ca_cli_read(rfs, CA_CLI_BASE + "replay/overview.json"),
  )
  let old_token = "page-json@1"
  let new_token = @session.workspace_state_prompt_version
  let (files, _gen_model, gen_session, fs, _gen_io) = ca_cli_generate_default(
    rfs,
  )
  gen_session.close()
  let state0 = ca_cli_state_text(files)
  ca_cli_replace_file(
    files,
    ".moonwiki/state.json",
    ca_cli_retire_state_token(state0),
  )
  let manual = "# Hand edited\n\nMy own review notes for the Ledger demo.\n"
  ca_cli_replace_file(files, "wiki/overview/overview.md", manual)
  // generate without --force is refused before any model call or write.
  let (blocked_session, blocked_model) = ca_cli_session(rfs, body)
  let (bio, _bout, berr) = @cli.capturing_stdio()
  let blocked = @cli.run_generate_persist_fake(
    ca_cli_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible",
    ]),
    blocked_session,
    fs,
    bio,
  )
  assert_true(
    @cli.exit_code_of(blocked) == 2,
    msg="generate over retired state + manual edit exits 2, got " +
      @cli.exit_code_of(blocked).to_string() +
      " err=" +
      ca_cli_dump(berr),
  )
  assert_true(
    blocked_model.recorded_count() == 0,
    msg="generate makes no model call before the gate, got " +
      blocked_model.recorded_count().to_string(),
  )
  assert_true(
    ca_cli_lines_contain(berr, "--force"),
    msg="generate refusal requires --force: " + ca_cli_dump(berr),
  )
  assert_true(
    ca_cli_lines_contain(berr, old_token) &&
    ca_cli_lines_contain(berr, new_token),
    msg="generate refusal names the old and new tokens: " + ca_cli_dump(berr),
  )
  assert_true(
    ca_cli_page_text(files) == manual,
    msg="manual edit is untouched on generate refusal",
  )
  blocked_session.close()
  // generate --force regenerates everything under the new protocol.
  let (forced_session, forced_model) = ca_cli_session(rfs, body)
  let (fio, _fout, ferr) = @cli.capturing_stdio()
  let forced = @cli.run_generate_persist_fake(
    ca_cli_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--force",
    ]),
    forced_session,
    fs,
    fio,
  )
  assert_true(
    @cli.exit_code_of(forced) == 0,
    msg="forced generate exits 0, got " +
      @cli.exit_code_of(forced).to_string() +
      " err=" +
      ca_cli_dump(ferr),
  )
  assert_true(
    forced_model.recorded_count() == 1,
    msg="forced generate regenerates the page, got " +
      forced_model.recorded_count().to_string(),
  )
  assert_true(
    ca_cli_lines_contain(
      ferr,
      "is retired; regenerating all pages under " + new_token,
    ),
    msg="forced generate warns about the retired protocol: " + ca_cli_dump(ferr),
  )
  assert_true(
    ca_cli_page_text(files) == expected,
    msg="forced generate overwrote the manual edit with the regenerated page",
  )
  let state_after = ca_cli_state_text(files)
  assert_true(
    state_after.contains("\"prompt_version\":\"" + new_token + "\""),
    msg="forced generate writes the new protocol token: " + state_after,
  )
  forced_session.close()
}
