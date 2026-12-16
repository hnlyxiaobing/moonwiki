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
// Wave 1/2a: on-disk fixture manifest, default PageJson generate publishing the
// expected page (including **代码来源** / **列表来源**), no bare evidence id,
// report not_run empty, state prompt token page-json@1+citation-render@1, strict
// validate exit 0 and a tampered anchor failing with exit 6.
// Wave 2b (after WP2/WP3 merge; tracked on task-2): --output-format markdown
// exit 2 with zero model calls / zero artifacts; audit-specific tamper cases
// that keep links/references valid and fail only the rendered-citation audit
// (label line, label without range, removed block citation, bare evidence id,
// forged pool/fake citation) with error: citation: diagnostics and exit 6; and
// the old-protocol state gate (auto-regenerate without manual edits; exit 2
// requiring --force when a manual edit would otherwise preserve a stale page).

// ---------------------------------------------------------------------------
// Fixture helpers (unique ca_ prefix: blackbox test files share one target)
// ---------------------------------------------------------------------------

///|
const CA_CLI_BASE : String = "scripts/testdata/citation_acceptance/"

///|
const CA_CLI_LEDGER_LINK : String = "[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)"

///|
const CA_CLI_EXPECTED_CHECKSUM : String = "198429724"

///|
const CA_CLI_EXPECTED_BODY_CHECKSUM : String = "245299594"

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
    "src/storage.mbt#L1-L30", "src/report.mbt#L1-L18", "src/entry.mbt#L1-L12", "README.md#L1-L20",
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
    ca_cli_bytes(expected).length() == 6238,
    msg="expected page bytes " +
      ca_cli_bytes(expected).length().to_string() +
      " != 6238",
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
    page.contains(
      "**列表来源**：[README.md:L1-L20](../../README.md#L1-L20)",
    ),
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
  // ADR-010 §G: the page protocol token carries the citation render contract
  // version; new state never records the old page-json@1 / markdown-fallback@1
  // token again.
  assert_true(
    state.prompt_version == "page-json@1+citation-render@1",
    msg="state prompt_version records page-json@1+citation-render@1, got " +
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
  session.close()
}

// ---------------------------------------------------------------------------
// Wave 2b additions (after WP2/WP3 merge; tracked on task-2). Each tamper keeps
// links + references + page contract passing, so only the rendered-citation
// audit can reject it; assert exit 6 and stderr containing error: citation:
// (plus the citation_* code when the CLI prints it):
//   * label line mismatch: [src/ledger.mbt:L1-L11](../../src/ledger.mbt#L12-L18)
//     (href stays allowlisted) -> citation_mismatch;
//   * label without line range: [src/ledger.mbt](../../src/ledger.mbt#L12-L18)
//     -> citation_line_missing;
//   * removed claim inline citation (header/section sources kept) and removed
//     all citations -> citation_missing;
//   * bare evidence id / #Lx-Ly anchor injected in non-fenced body text
//     -> citation_id_leaked;
//   * forged citation to pool-only evidence (src/ledger.mbt:L1-L11) or to
//     src/fake.mbt -> citation_mismatch.
//   * --output-format markdown: parse/run rejects with exit 2, message
//     "Markdown 仅作为 PageJson 的渲染产物存在", zero model calls, empty FS;
//   * old-protocol state (state.prompt_version rewritten to page-json@1 plus
//     stale page fingerprints): no manual edit auto-regenerates under the new
//     protocol; a manual edit without --force exits 2 and asks for
//     mw update --force; with --force it regenerates and rewrites state.
// ---------------------------------------------------------------------------
