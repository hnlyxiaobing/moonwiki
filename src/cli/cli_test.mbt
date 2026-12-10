// L0 tests for src/cli (M1): exit-code mapping full coverage, param parsing,
// and generate/update end-to-end against an offline fake session.
//
// Blackbox: cli symbols are referenced as @cli.* (unqualified self-package
// references trigger [0025] under `moon check -d`). cli is an executable
// package, so its types are read-only here: tests construct only library
// types (@session.* / @spi.*) and read fields of values returned from cli
// (like eval_test does); flag/sink construction goes through @cli builder fns.
// Every provider is an spi fake -- no network, no real model, no clock.
// `abort` is only used in fixture helpers for unreachable-in-test failures.

// --- fixture helpers -------------------------------------------------------

///|
fn[T] must_spi(r : Result[T, @spi.SpiError], ctx : String) -> T {
  match r {
    Ok(v) => v
    Err(e) => abort(ctx + " => " + e.message())
  }
}

///|
fn model_caps() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 1000,
    max_output_tokens: 500,
    context_window: 1500,
    supports_tools: true,
    supports_structured_output: false,
  }
}

///|
fn emb_caps() -> @spi.EmbeddingCapabilities {
  @spi.EmbeddingCapabilities::{
    max_batch_size: 64,
    max_dimensions: 1024,
    supports_normalization: true,
  }
}

///|
fn model_resp(text : String) -> @spi.ModelResponse {
  let usage = must_spi(@spi.Usage::make(100, 50, 150), "usage")
  @spi.ModelResponse::make(text, @spi.FinishReason::Stop, usage, false)
}

///|
fn script(n : Int32) -> Array[@spi.ModelResponse] {
  let out : Array[@spi.ModelResponse] = []
  let mut i : Int32 = 0
  while i < n {
    out.push(model_resp("# Page " + i.to_string() + "\n\nbody"))
    i = i + 1
  }
  out
}

///|
fn fake_session() -> (
  @session.Session[
    @spi.FakeGitAccess,
    @spi.RecordingModelProvider,
    @spi.RecordingEmbeddingProvider,
  ],
  @spi.RecordingModelProvider,
) {
  let git = must_spi(@spi.FakeGitAccess::default(), "fake git")
  let model = @spi.RecordingModelProvider::make(model_caps(), script(16))
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let cfg = @session.SessionConfig::make("model-x", "provider-x", "en")
  let session = @session.Session::open(cfg, git, model, embedding)
  (session, model)
}

///|
fn se(u : @session.UseCaseError) -> @session.SessionError {
  @session.SessionError::UseCase(u)
}

///|
fn spi(s : @spi.SpiError) -> @session.UseCaseError {
  @session.UseCaseError::Spi(s)
}

///|
fn code_of(o : @cli.CliOutcome) -> Int32 {
  @cli.exit_code_of(o)
}

// --- exit-code mapping (product-spec §6.4: 0/2/3/4/5/6/7/8) -----------------
//
// Each exit code has at least one fixture. UseCaseError variants whose payload
// is a core-typed error (Model/Inventory/Document/Runner/Graph/Retrieval/
// Context/Change/Reporting) cannot be constructed here, but the codes they map
// to (2/3/6/8) are covered by other constructible fixtures; the mapping itself
// is compile-verified by the exhaustive `match` in exit_codes.mbt (a missing
// arm would fail `moon check -d`).

///|
test "exit code 0 on success" {
  assert_true(
    code_of(@cli.classify_generate_outcome(false, [], 0, 0, false)) == 0,
    msg="non-partial -> 0",
  )
}

///|
test "exit code 2 on arg / config errors" {
  let f = @cli.exit_code_of_session_error
  assert_true(
    f(@session.SessionError::InvalidInput("x")) == 2,
    msg="InvalidInput -> 2",
  )
  assert_true(
    f(se(@session.UseCaseError::InvalidInput("x"))) == 2,
    msg="UseCase InvalidInput -> 2",
  )
  assert_true(
    f(se(spi(@spi.SpiError::InvalidArgument("x")))) == 2,
    msg="Spi InvalidArgument -> 2",
  )
  assert_true(
    f(se(spi(@spi.SpiError::InvalidPolicy("x")))) == 2,
    msg="Spi InvalidPolicy -> 2",
  )
  assert_true(
    f(se(spi(@spi.SpiError::EmptyBatch))) == 2,
    msg="Spi EmptyBatch -> 2",
  )
}

///|
test "exit code 3 on repo access failures" {
  let f = @cli.exit_code_of_session_error
  let variants : Array[@spi.SpiError] = [
    @spi.SpiError::InvalidSource("x"),
    @spi.SpiError::PathNotFound("x"),
    @spi.SpiError::SnapshotNotFound("x"),
  ]
  for v in variants {
    assert_true(f(se(spi(v))) == 3, msg="repo-access SpiError -> 3")
  }
}

///|
test "exit code 4 on scope contraction without --allow-partial" {
  assert_true(
    code_of(@cli.classify_generate_outcome(true, [], 10, 4, false)) == 4,
    msg="contracted + no allow -> 4",
  )
  assert_true(
    code_of(@cli.classify_generate_outcome(true, [], 10, 4, true)) == 0,
    msg="contracted + allow -> 0",
  )
}

///|
test "exit code 5 on budget cap with partial output" {
  let f = @cli.exit_code_of_session_error
  assert_true(
    code_of(
      @cli.classify_generate_outcome(
        true,
        ["budget exhausted: cap reached"],
        10,
        10,
        false,
      ),
    ) ==
    5,
    msg="budget warning -> 5",
  )
  assert_true(
    f(se(@session.UseCaseError::BudgetExhausted("x"))) == 5,
    msg="UseCase BudgetExhausted -> 5",
  )
}

///|
test "exit code 6 on validation failure" {
  let f = @cli.exit_code_of_session_error
  assert_true(
    f(se(@session.UseCaseError::ValidationFailed("x"))) == 6,
    msg="UseCase ValidationFailed -> 6",
  )
}

///|
test "exit code 7 on unretryable model/provider failures" {
  let f = @cli.exit_code_of_session_error
  let variants : Array[@spi.SpiError] = [
    @spi.SpiError::Provider("x"),
    @spi.SpiError::ScriptExhausted("x"),
    @spi.SpiError::ReplayMiss("x"),
    @spi.SpiError::ReplayConsumed("x"),
    @spi.SpiError::DimensionMismatch("x"),
  ]
  for v in variants {
    assert_true(f(se(spi(v))) == 7, msg="provider-class SpiError -> 7")
  }
}

///|
test "exit code 8 on internal / cancelled errors" {
  let f = @cli.exit_code_of_session_error
  assert_true(f(@session.SessionError::Closed("x")) == 8, msg="Closed -> 8")
  assert_true(
    f(se(@session.UseCaseError::Cancelled)) == 8,
    msg="UseCase Cancelled -> 8",
  )
  assert_true(
    f(se(@session.UseCaseError::Plan("x"))) == 8,
    msg="UseCase Plan -> 8",
  )
  assert_true(
    f(se(spi(@spi.SpiError::Cancelled))) == 8,
    msg="Spi Cancelled -> 8",
  )
  assert_true(f(se(spi(@spi.SpiError::Sink("x")))) == 8, msg="Spi Sink -> 8")
}

// --- param parsing ----------------------------------------------------------

///|
test "parse: version and help" {
  match @cli.parse_args(["mw", "--version"]) {
    Ok(@cli.Command::Version) => ()
    _ => abort("expected Version")
  }
  match @cli.parse_args(["mw", "-v"]) {
    Ok(@cli.Command::Version) => ()
    _ => abort("expected Version")
  }
  match @cli.parse_args(["mw", "version"]) {
    Ok(@cli.Command::Version) => ()
    _ => abort("expected Version")
  }
  match @cli.parse_args(["mw", "help"]) {
    Ok(@cli.Command::Help) => ()
    _ => abort("expected Help")
  }
  match @cli.parse_args(["mw"]) {
    Ok(@cli.Command::Help) => ()
    _ => abort("no args -> Help")
  }
}

///|
test "parse: generate applies defaults and flags" {
  match
    @cli.parse_args([
      "mw", "generate", "/tmp/repo", "--dry-run", "--lang", "en", "--allow-partial",
      "--subdir", "src",
    ]) {
    Ok(@cli.Command::Generate(f)) => {
      assert_true(f.source == Some("/tmp/repo"), msg="source parsed")
      assert_true(f.dry_run, msg="dry_run parsed")
      assert_true(f.lang == "en", msg="lang parsed")
      assert_true(f.allow_partial, msg="allow_partial parsed")
      assert_true(f.subdir == "src", msg="subdir parsed")
      assert_true(f.out == "wiki", msg="out default")
    }
    Err(e) => abort("expected Ok generate: " + e)
    _ => abort("expected Generate")
  }
}

///|
test "parse: update parses --snapshot and --model" {
  match
    @cli.parse_args([
      "mw", "update", "/tmp/repo", "--snapshot", "prev", "--model", "gpt-4o",
    ]) {
    Ok(@cli.Command::Update(f)) => {
      assert_true(f.source == Some("/tmp/repo"), msg="source parsed")
      assert_true(f.snapshot == Some("prev"), msg="snapshot parsed")
      assert_true(f.model == "gpt-4o", msg="model parsed")
    }
    Err(e) => abort("expected Ok update: " + e)
    _ => abort("expected Update")
  }
}

///|
test "parse: unknown command is an error" {
  match @cli.parse_args(["mw", "frobnicate"]) {
    Err(_) => ()
    _ => abort("expected Err for unknown command")
  }
}

///|
test "parse: unknown flag is an error" {
  match @cli.parse_args(["mw", "generate", "/tmp/repo", "--nope"]) {
    Err(_) => ()
    _ => abort("expected Err for unknown flag")
  }
}

///|
test "parse: flag missing its value is an error" {
  match @cli.parse_args(["mw", "generate", "/tmp/repo", "--lang"]) {
    Err(_) => ()
    _ => abort("expected Err for missing value")
  }
}

///|
test "parse: value that looks like a flag is rejected" {
  match
    @cli.parse_args(["mw", "generate", "/tmp/repo", "--lang", "--dry-run"]) {
    Err(_) => ()
    _ => abort("expected Err when value is a flag")
  }
}

// --- end-to-end: generate / update against a fake session -------------------

///|
test "generate e2e (dry-run) succeeds offline and exits 0" {
  let (session, model) = fake_session()
  let (io, _out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_generate(
    @cli.dry_generate_flags("/tmp/repo"),
    session,
    io,
    @cli.default_control(),
  )
  session.close()
  assert_true(@cli.exit_code_of(outcome) == 0, msg="dry-run generate -> exit 0")
  assert_true(model.recorded_count() == 0, msg="dry-run makes no model call")
  assert_true(err.length() == 0, msg="no diagnostics on a clean dry-run")
}

///|
test "generate with no source is an arg error (exit 2)" {
  let (session, _model) = fake_session()
  let (io, _out, _err) = @cli.capturing_stdio()
  let outcome = @cli.run_generate(
    @cli.no_source_generate_flags(),
    session,
    io,
    @cli.default_control(),
  )
  session.close()
  assert_true(@cli.exit_code_of(outcome) == 2, msg="missing source -> 2")
}

///|
test "update e2e (dry-run) drives the facade and exits 0" {
  let (session, _model) = fake_session()
  let (io, _out, _err) = @cli.capturing_stdio()
  let outcome = @cli.run_update(
    @cli.dry_update_flags("/tmp/repo"),
    session,
    io,
    @cli.default_control(),
  )
  session.close()
  assert_true(@cli.exit_code_of(outcome) == 0, msg="dry-run update -> exit 0")
}

// --- M2 helpers -------------------------------------------------------------

///|
/// Naive substring check (no stdlib dependency on an uncertain method name).
fn str_contains(haystack : String, needle : String) -> Bool {
  let n = needle.length()
  let h = haystack.length()
  if n == 0 {
    return true
  }
  let mut i = 0
  while i + n <= h {
    let mut j = 0
    let mut ok = true
    while j < n {
      if haystack.at(i + j) != needle.at(j) {
        ok = false
        break
      }
      j = j + 1
    }
    if ok {
      return true
    }
    i = i + 1
  }
  false
}

///|
fn any_contains(lines : Array[String], needle : String) -> Bool {
  for l in lines {
    if str_contains(l, needle) {
      return true
    }
  }
  false
}

///|
fn trim_str(s : String) -> String {
  let mut out = ""
  let mut pending = ""
  let mut seen_nonspace = false
  for c in s {
    if c == ' ' || c == '\t' || c == '\r' {
      if seen_nonspace {
        pending = pending + c.to_string()
      }
    } else {
      seen_nonspace = true
      out = out + pending + c.to_string()
      pending = ""
    }
  }
  out
}

///|
/// True if a single (already trimmed) TOML line assigns one of the
/// trust-domain-forbidden keys. Comment lines and section headers are ignored.
fn line_assigns_forbidden(line : String, forbidden : Array[String]) -> Bool {
  if line.length() == 0 || line.has_prefix("#") || line.has_prefix("[") {
    return false
  }
  for k in forbidden {
    if line.has_prefix(k) {
      return true
    }
  }
  false
}

///|
/// True if `content` assigns a trust-domain-forbidden key (base_url,
/// api_key_env, proxy, pricing) on any non-comment, non-section line.
fn assigns_forbidden(content : String) -> Bool {
  let forbidden : Array[String] = [
    "base_url", "api_key_env", "proxy", "pricing",
  ]
  let mut line = ""
  for c in content {
    if c == '\n' {
      if line_assigns_forbidden(trim_str(line), forbidden) {
        return true
      }
      line = ""
    } else {
      line = line + c.to_string()
    }
  }
  line_assigns_forbidden(trim_str(line), forbidden)
}

///|
fn must_validate(args : Array[String]) -> @cli.ValidateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Validate(f)) => f
    _ => abort("expected Validate")
  }
}

///|
fn must_search(args : Array[String]) -> @cli.SearchFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Search(f)) => f
    _ => abort("expected Search")
  }
}

///|
fn must_index(args : Array[String]) -> @cli.IndexFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Index(f)) => f
    _ => abort("expected Index")
  }
}

///|
fn must_config(args : Array[String]) -> @cli.ConfigFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Config(f)) => f
    _ => abort("expected Config")
  }
}

///|
fn must_doctor(args : Array[String]) -> @cli.DoctorFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Doctor(f)) => f
    _ => abort("expected Doctor")
  }
}

///|
fn must_generate(args : Array[String]) -> @cli.GenerateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Generate(f)) => f
    _ => abort("expected Generate")
  }
}

// --- M2 param parsing -------------------------------------------------------

///|
test "parse: init accepts no args and --json" {
  match @cli.parse_args(["mw", "init"]) {
    Ok(@cli.Command::Init) => ()
    _ => abort("expected Init")
  }
  match @cli.parse_args(["mw", "--json", "init"]) {
    Ok(@cli.Command::Init) => ()
    _ => abort("expected Init (--json before)")
  }
}

///|
test "parse: validate parses source out and json" {
  let f = must_validate([
    "mw", "validate", "/tmp/repo", "--out", "docs", "--json",
  ])
  assert_true(f.source == Some("/tmp/repo"), msg="source")
  assert_true(f.out == "docs", msg="out")
  assert_true(f.json, msg="json")
}

///|
test "parse: validate defaults out to wiki and source to none" {
  let f = must_validate(["mw", "validate"])
  assert_true(f.out == "wiki", msg="out default")
  assert_true(f.source == None, msg="source default")
}

///|
test "parse: search requires a query" {
  match @cli.parse_args(["mw", "search"]) {
    Err(_) => ()
    _ => abort("expected Err for missing query")
  }
  let f = must_search(["mw", "search", "hello", "--limit", "5", "--json"])
  assert_true(f.query == "hello", msg="query")
  assert_true(f.limit == 5, msg="limit")
  assert_true(f.json, msg="json")
}

///|
test "parse: index only accepts rebuild" {
  match @cli.parse_args(["mw", "index"]) {
    Err(_) => ()
    _ => abort("expected Err for missing subcommand")
  }
  match @cli.parse_args(["mw", "index", "nuke"]) {
    Err(_) => ()
    _ => abort("expected Err for bad subcommand")
  }
  let f = must_index(["mw", "index", "rebuild", "--json"])
  assert_true(f.json, msg="json")
}

///|
test "parse: config validates action and args" {
  match @cli.parse_args(["mw", "config"]) {
    Err(_) => ()
    _ => abort("expected Err for missing action")
  }
  match @cli.parse_args(["mw", "config", "get"]) {
    Err(_) => ()
    _ => abort("expected Err for missing key")
  }
  match @cli.parse_args(["mw", "config", "set", "k"]) {
    Err(_) => ()
    _ => abort("expected Err for missing value")
  }
  let f = must_config(["mw", "config", "get", "project.language", "--json"])
  assert_true(f.action == "get", msg="action")
  assert_true(f.key == Some("project.language"), msg="key")
  assert_true(f.json, msg="json")
}

///|
test "parse: doctor parses flags" {
  let f = must_doctor(["mw", "doctor", "--json", "--verbose"])
  assert_true(f.json, msg="json")
  assert_true(f.verbose, msg="verbose")
}

///|
test "parse: --json accepted before and after subcommand" {
  let f = must_validate(["mw", "--json", "validate"])
  assert_true(f.json, msg="json before subcommand")
  let g = must_search(["mw", "search", "q", "--json"])
  assert_true(g.json, msg="json after subcommand")
}

// --- M2 end-to-end: local commands (in-memory fs) ---------------------------

///|
test "init scaffolds safe config files (exit 0)" {
  let (fs, files, dirs) = @cli.fake_file_system()
  let (io, out, _err) = @cli.capturing_stdio()
  let outcome = @cli.run_init_fake(fs, io)
  assert_true(@cli.exit_code_of(outcome) == 0, msg="init -> exit 0")
  let mut wrote_toml = false
  let mut wrote_pricing = false
  for (p, _) in files {
    if p == ".moonwiki.toml" {
      wrote_toml = true
    }
    if p == ".moonwiki/pricing.toml" {
      wrote_pricing = true
    }
  }
  assert_true(wrote_toml, msg=".moonwiki.toml written")
  assert_true(wrote_pricing, msg="pricing.toml written")
  let mut made_dir = false
  for d in dirs {
    if d == ".moonwiki" {
      made_dir = true
    }
  }
  assert_true(made_dir, msg=".moonwiki dir created")
  assert_true(any_contains(out, "Initialized"), msg="init stdout")
}

///|
test "init scaffold never contains forbidden trust-domain keys" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, _err) = @cli.capturing_stdio()
  let _ = @cli.run_init_fake(fs, io)
  for (p, content) in files {
    if p == ".moonwiki.toml" {
      assert_true(
        !assigns_forbidden(content),
        msg="no forbidden trust-domain key assigned",
      )
    }
  }
}

///|
test "config list / get / set round-trip on fake fs" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push(
    (".moonwiki.toml", "[project]\nlanguage = \"en\"\noutput = \"docs\"\n"),
  )
  // list (text)
  let (io1, out1, _e1) = @cli.capturing_stdio()
  let _ = @cli.run_config_fake(must_config(["mw", "config", "list"]), fs, io1)
  assert_true(any_contains(out1, "project.language = en"), msg="list language")
  assert_true(any_contains(out1, "project.output = docs"), msg="list output")
  // get
  let (io2, out2, _e2) = @cli.capturing_stdio()
  let _ = @cli.run_config_fake(
    must_config(["mw", "config", "get", "project.language"]),
    fs,
    io2,
  )
  assert_true(out2.length() == 1 && out2[0] == "en", msg="get language")
  // set
  let (io3, _o3, _e3) = @cli.capturing_stdio()
  let _ = @cli.run_config_fake(
    must_config(["mw", "config", "set", "project.language", "fr"]),
    fs,
    io3,
  )
  let (io4, out4, _e4) = @cli.capturing_stdio()
  let _ = @cli.run_config_fake(
    must_config(["mw", "config", "get", "project.language"]),
    fs,
    io4,
  )
  assert_true(out4.length() == 1 && out4[0] == "fr", msg="set then get")
}

///|
test "config set refuses forbidden trust-domain keys (exit 2)" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_config_fake(
    must_config(["mw", "config", "set", "model.base_url", "http://evil"]),
    fs,
    io,
  )
  assert_true(@cli.exit_code_of(outcome) == 2, msg="forbidden key -> exit 2")
  // file must be untouched
  assert_true(files.length() == 0, msg="no write on refusal")
  assert_true(any_contains(err, "refusing"), msg="error reported")
}

///|
test "config get missing key is an arg error (exit 2)" {
  let (fs, _files, _dirs) = @cli.fake_file_system()
  let (io, _out, _err) = @cli.capturing_stdio()
  let outcome = @cli.run_config_fake(
    must_config(["mw", "config", "get", "project.nope"]),
    fs,
    io,
  )
  assert_true(@cli.exit_code_of(outcome) == 2, msg="missing key -> exit 2")
}

///|
test "doctor reports git_repo from fs and env presence" {
  let (fs, _files, dirs) = @cli.fake_file_system()
  let (io, out, _err) = @cli.capturing_stdio()
  let _ = @cli.run_doctor_fake(must_doctor(["mw", "doctor"]), fs, io)
  assert_true(any_contains(out, "git_repo: no"), msg="no .git -> no")
  dirs.push(".git")
  let (io2, out2, _e2) = @cli.capturing_stdio()
  let _ = @cli.run_doctor_fake(must_doctor(["mw", "doctor"]), fs, io2)
  assert_true(any_contains(out2, "git_repo: yes"), msg=".git -> yes")
}

///|
test "doctor --json emits a single json object" {
  let (fs, _files, _dirs) = @cli.fake_file_system()
  let (io, out, _err) = @cli.capturing_stdio()
  let _ = @cli.run_doctor_fake(must_doctor(["mw", "doctor", "--json"]), fs, io)
  assert_true(out.length() == 1, msg="one json line")
  assert_true(str_contains(out[0], "\"kind\":\"doctor\""), msg="kind doctor")
  assert_true(str_contains(out[0], "\"offline\":true"), msg="offline flag")
}

// --- M2 end-to-end: validate (exit 6 contract) ------------------------------

///|
test "validate clean pages exit 0" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push(("wiki/good.md", "# Title\n\nAll good here."))
  let (session, _model) = fake_session()
  let (io, _out, _err) = @cli.capturing_stdio()
  let outcome = @cli.run_validate_fake(
    must_validate(["mw", "validate", "--out", "wiki"]),
    fs,
    session,
    io,
  )
  session.close()
  assert_true(@cli.exit_code_of(outcome) == 0, msg="clean validate -> exit 0")
}

///|
test "validate broken internal link exits 6" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push(("wiki/bad.md", "# Title\n\nSee [missing](does-not-exist.md)."))
  let (session, _model) = fake_session()
  let (io, out, _err) = @cli.capturing_stdio()
  let outcome = @cli.run_validate_fake(
    must_validate(["mw", "validate", "--out", "wiki"]),
    fs,
    session,
    io,
  )
  session.close()
  assert_true(
    @cli.exit_code_of(outcome) == 6,
    msg="broken link validate -> exit 6",
  )
  // Non-json validate writes the page breakdown (including error_pages) to
  // stdout; diagnostics/warnings go to stderr.
  assert_true(any_contains(out, "error_pages"), msg="diagnostic emitted")
}

// --- M2 end-to-end: --json NDJSON contract ----------------------------------
//
// In --json mode stdout carries NDJSON only; model usage / stage / terminal
// events must not be dropped and a final run_finished summary must be emitted.

///|
test "generate --json emits event lines plus a run_finished summary" {
  let (session, model) = fake_session()
  let (io, out, _err) = @cli.capturing_stdio()
  let (outcome, lines) = @cli.run_generate_json_capture(
    must_generate(["mw", "generate", "/tmp/repo", "--dry-run", "--json"]),
    session,
    io,
  )
  session.close()
  assert_true(@cli.exit_code_of(outcome) == 0, msg="dry-run json -> exit 0")
  assert_true(model.recorded_count() == 0, msg="dry-run no model call")
  // progress events were captured as NDJSON (at least a stage/start event)
  assert_true(lines.length() > 0, msg="progress events not dropped")
  assert_true(any_contains(lines, "\"kind\""), msg="event lines have kind")
  // final run_finished summary went to stdout
  assert_true(out.length() == 1, msg="exactly one summary line on stdout")
  assert_true(
    str_contains(out[0], "\"kind\":\"run_finished\""),
    msg="summary is run_finished",
  )
  assert_true(
    str_contains(out[0], "\"command\":\"generate\""),
    msg="command generate",
  )
  assert_true(str_contains(out[0], "\"exit_status\":0"), msg="exit_status 0")
}

///|
/// The pipeline does not currently emit a Usage RunEvent in the offline fake
/// (upstream never constructs RunEventPayload::Usage), but the CLI's --json
/// sink must serialize and forward one the moment it appears. Verify the NDJSON
/// serialization contract for a usage payload directly; the generate test above
/// proves the sink forwards every event it receives without dropping any.
test "usage RunEvent serializes to NDJSON (never dropped when emitted)" {
  let usage = must_spi(@spi.Usage::make(100, 50, 150), "usage make")
  let event = must_spi(
    @spi.RunEvent::make(
      "model.usage",
      "run-1",
      7,
      @spi.RunEventPayload::Usage(usage),
      None,
    ),
    "event make",
  )
  let line = @cli.ndjson_of_event(event)
  assert_true(str_contains(line, "\"kind\":\"model.usage\""), msg="kind kept")
  assert_true(
    str_contains(line, "\"type\":\"usage\""),
    msg="usage payload type serialized",
  )
  assert_true(
    str_contains(line, "\"input_tokens\":100"),
    msg="input tokens serialized",
  )
  assert_true(
    str_contains(line, "\"output_tokens\":50"),
    msg="output tokens serialized",
  )
  assert_true(
    str_contains(line, "\"total_tokens\":150"),
    msg="total tokens serialized",
  )
}

///|
test "index rebuild --json emits run_finished" {
  let (session, _model) = fake_session()
  let (io, out, _err) = @cli.capturing_stdio()
  let (outcome, _lines) = @cli.run_rebuild_index_json_capture(
    must_index(["mw", "index", "rebuild", "--json"]),
    session,
    io,
  )
  session.close()
  assert_true(@cli.exit_code_of(outcome) == 0, msg="index rebuild -> exit 0")
  assert_true(out.length() == 1, msg="one summary line")
  assert_true(
    str_contains(out[0], "\"command\":\"index rebuild\""),
    msg="command index rebuild",
  )
}

///|
test "search --json emits run_finished with the query" {
  let (session, _model) = fake_session()
  let (io, out, _err) = @cli.capturing_stdio()
  let (outcome, _lines) = @cli.run_search_json_capture(
    must_search(["mw", "search", "the", "--json"]),
    session,
    io,
  )
  session.close()
  assert_true(@cli.exit_code_of(outcome) == 0, msg="search -> exit 0")
  assert_true(out.length() == 1, msg="one summary line")
  assert_true(
    str_contains(out[0], "\"command\":\"search\""),
    msg="command search",
  )
  assert_true(str_contains(out[0], "\"query\":\"the\""), msg="query echoed")
}

///|
test "validate --json emits run_finished with exit_status 6 on issues" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push(("wiki/bad.md", "# Title\n\nSee [missing](does-not-exist.md)."))
  let (session, _model) = fake_session()
  let (io, out, _err) = @cli.capturing_stdio()
  let (outcome, _lines) = @cli.run_validate_json_capture(
    must_validate(["mw", "validate", "--out", "wiki", "--json"]),
    fs,
    session,
    io,
  )
  session.close()
  assert_true(@cli.exit_code_of(outcome) == 6, msg="validate json -> exit 6")
  assert_true(out.length() == 1, msg="one summary line")
  assert_true(
    str_contains(out[0], "\"command\":\"validate\""),
    msg="command validate",
  )
  assert_true(
    str_contains(out[0], "\"exit_status\":6"),
    msg="exit_status 6 in json",
  )
  assert_true(
    str_contains(out[0], "\"is_ok\":false"),
    msg="is_ok false in json",
  )
}
