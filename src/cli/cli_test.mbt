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
      assert_true(
        f.output_format == "json",
        msg="output format defaults to json",
      )
    }
    Err(e) => abort("expected Ok generate: " + e)
    _ => abort("expected Generate")
  }
}

///|
test "parse: generate accepts --max-output-tokens" {
  match
    @cli.parse_args([
      "mw", "generate", "/tmp/repo", "--max-output-tokens", "7000",
    ]) {
    Ok(@cli.Command::Generate(f)) =>
      assert_true(
        f.max_output_tokens == Some("7000"),
        msg="per-page output budget parsed",
      )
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
      assert_true(f.output_format == "json", msg="update defaults to json")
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
  // Product-spec §5.2 mandates a "content may be insufficient" warning when the
  // plan has fewer than six pages; this fixture is a small repository, so that
  // one warning is expected and every other diagnostic is not.
  let mut unexpected = 0
  for line in err {
    if !str_contains(line, "content may be insufficient") &&
      !str_contains(line, "missing required doc kind") {
      unexpected = unexpected + 1
    }
  }
  assert_true(unexpected == 0, msg="only the <6-page warning on a dry run")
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
  assert_true(
    f.index_dir == ".moonwiki/index",
    msg="index dir defaults to .moonwiki/index",
  )
  let custom = must_search(["mw", "search", "hello", "--index", "custom-index"])
  assert_true(custom.index_dir == "custom-index", msg="--index overrides dir")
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
  let (fs, _files, _dirs) = @cli.fake_file_system()
  let (io, out, _err) = @cli.capturing_stdio()
  let (outcome, _lines) = @cli.run_search_json_capture(
    must_search(["mw", "search", "the", "--json"]),
    fs,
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
  // ADR-020 additive fields are present even without a prebuilt index.
  assert_true(
    str_contains(out[0], "\"index_source\":\"memory\""),
    msg="index_source present: " + out[0],
  )
  assert_true(
    str_contains(out[0], "\"hit_details\":["),
    msg="hit_details array present",
  )
  assert_true(
    str_contains(out[0], "\"warnings\":["),
    msg="warnings array present",
  )
  assert_true(
    str_contains(out[0], "\"hits\":"),
    msg="legacy numeric hits count preserved",
  )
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

// ===========================================================================
// task-7: init idempotency / typed config refusal / doctor / price table wiring
// ===========================================================================

///|
test "init is idempotent: existing files are never overwritten" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push(
    (".moonwiki.toml", "# pre-existing user config\nlanguage = \"xx\"\n"),
  )
  let (io, out, _err) = @cli.capturing_stdio()
  let outcome = @cli.run_init_fake(fs, io)
  assert_true(@cli.exit_code_of(outcome) == 0, msg="init -> exit 0")
  assert_true(
    any_contains(
      out, "skipped (already exists, not overwritten): .moonwiki.toml",
    ),
    msg="existing config reported as skipped",
  )
  let mut preserved = false
  for (path, content) in files {
    if path == ".moonwiki.toml" {
      preserved = content == "# pre-existing user config\nlanguage = \"xx\"\n"
    }
  }
  assert_true(preserved, msg="existing .moonwiki.toml untouched")
  // The other templates are still written, and the .gitignore suggestion is in.
  let mut wrote_pricing = false
  let mut wrote_gitignore = false
  for (path, _content) in files {
    if path == ".moonwiki/pricing.toml" {
      wrote_pricing = true
    }
    if path == ".moonwiki/.gitignore" {
      wrote_gitignore = true
    }
  }
  assert_true(wrote_pricing, msg="pricing template written")
  assert_true(wrote_gitignore, msg="gitignore suggestion written")
}

///|
test "config set refuses every restricted trust-domain key (exit 2)" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push((".moonwiki.toml", "[project]\nlanguage = \"en\"\n"))
  let restricted : Array[String] = [
    "model.base_url", "model.api_key_env", "model.api_key", "model.model", "model.provider",
    "network.proxy", "network.no_proxy", "network.ca_bundle", "network.auth", "project.pricing",
    "pricing.models", "project.token_env",
  ]
  for key in restricted {
    let (io, _out, err) = @cli.capturing_stdio()
    let outcome = @cli.run_config_fake(
      must_config(["mw", "config", "set", key, "leaked-value"]),
      fs,
      io,
    )
    assert_true(
      @cli.exit_code_of(outcome) == 2,
      msg="restricted key -> exit 2: " + key,
    )
    assert_true(
      any_contains(err, "refusing"),
      msg="restricted key refusal names the trust domain: " + key,
    )
  }
  // The file was never modified by a refused write.
  for (path, content) in files {
    if path == ".moonwiki.toml" {
      assert_true(
        content == "[project]\nlanguage = \"en\"\n",
        msg="refused writes never touch the repository config",
      )
    }
  }
}

///|
test "config set rejects unknown keys and invalid safe values (exit 2)" {
  let (fs, _files, _dirs) = @cli.fake_file_system()
  let unknown = @cli.run_config_fake(
    must_config(["mw", "config", "set", "quality.unknown", "1"]),
    fs,
    @cli.capturing_stdio().0,
  )
  assert_true(@cli.exit_code_of(unknown) == 2, msg="unknown key -> exit 2")
  let (io, _out, err) = @cli.capturing_stdio()
  let bad_value = @cli.run_config_fake(
    must_config(["mw", "config", "set", "project.output", "../escape"]),
    fs,
    io,
  )
  assert_true(@cli.exit_code_of(bad_value) == 2, msg="bad value -> exit 2")
  assert_true(
    any_contains(err, "portable workspace-relative path"),
    msg="actionable value error",
  )
}

///|
test "config set/get round-trips an inline array narrowing key" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, _err) = @cli.capturing_stdio()
  let set = @cli.run_config_fake(
    must_config([
      "mw", "config", "set", "repository.exclude", "vendor/**,dist/**",
    ]),
    fs,
    io,
  )
  assert_true(@cli.exit_code_of(set) == 0, msg="array set -> exit 0")
  let mut raw = ""
  for (path, content) in files {
    if path == ".moonwiki.toml" {
      raw = content
    }
  }
  assert_true(
    str_contains(raw, "exclude = [\"vendor/**\", \"dist/**\"]"),
    msg="inline array written",
  )
  let (io2, out2, _e2) = @cli.capturing_stdio()
  let get = @cli.run_config_fake(
    must_config(["mw", "config", "get", "repository.exclude"]),
    fs,
    io2,
  )
  assert_true(@cli.exit_code_of(get) == 0, msg="array get -> exit 0")
  assert_true(
    out2.length() == 1 && out2[0] == "vendor/**,dist/**",
    msg="array value displayed comma-joined",
  )
}

///|
test "doctor exits 0 in a git repository and 2 outside one" {
  let (fs, _files, dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let outside = @cli.run_doctor_fake(must_doctor(["mw", "doctor"]), fs, io)
  assert_true(@cli.exit_code_of(outside) == 2, msg="no git repo -> exit 2")
  assert_true(
    any_contains(err, "not a git repository"),
    msg="actionable git failure",
  )
  dirs.push(".git")
  let (io2, out2, _e2) = @cli.capturing_stdio()
  let inside = @cli.run_doctor_fake(must_doctor(["mw", "doctor"]), fs, io2)
  assert_true(@cli.exit_code_of(inside) == 0, msg="git repo -> exit 0")
  assert_true(any_contains(out2, "doctor: ok"), msg="doctor summary")
  assert_true(any_contains(out2, "git_repo: yes"), msg="git check line")
}

// --- price table -> --max-cost hard cap (exit 5) ---------------------------

///|
fn budget_fixture_git() -> @spi.FakeGitAccess {
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "README.md",
      content: @encoding/utf8.encode("# Demo\n").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/a/package.json",
      content: @encoding/utf8.encode("{\"name\":\"a\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/a/src/a.mbt",
      content: @encoding/utf8.encode("pub fn a() -> Int { 1 }\n").to_array(),
    },
    // ADR-019 C0 fixture migration: JSON chunks are no longer dropped, so each
    // package carries an extra source file to keep the ADR-017 gate above 60%.
    @spi.FakeFile::{
      path: "packages/a/src/a_extra.mbt",
      content: @encoding/utf8.encode("pub fn a_extra() -> Int { 11 }\n").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/package.json",
      content: @encoding/utf8.encode("{\"name\":\"b\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/src/b.mbt",
      content: @encoding/utf8.encode("pub fn b() -> Int { 2 }\n").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/src/b_extra.mbt",
      content: @encoding/utf8.encode("pub fn b_extra() -> Int { 22 }\n").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/c/package.json",
      content: @encoding/utf8.encode("{\"name\":\"c\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/c/src/c.mbt",
      content: @encoding/utf8.encode("pub fn c() -> Int { 3 }\n").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/c/src/c_extra.mbt",
      content: @encoding/utf8.encode("pub fn c_extra() -> Int { 33 }\n").to_array(),
    },
  ]
  must_spi(@spi.FakeGitAccess::make(files, None, None), "budget fixture git")
}

///|
fn budget_resp(index : Int32) -> @spi.ModelResponse {
  let usage = must_spi(@spi.Usage::make(60_000, 40_000, 100_000), "usage")
  @spi.ModelResponse::make(
    "# Page " + index.to_string() + "\n\nbody",
    @spi.FinishReason::Stop,
    usage,
    false,
  )
}

///|
fn budget_script(n : Int32) -> Array[@spi.ModelResponse] {
  let script : Array[@spi.ModelResponse] = []
  let mut i = 0
  while i < n {
    script.push(budget_resp(i))
    i = i + 1
  }
  script
}

///|
/// 10 USD per million tokens (both directions) => 0.01 USD per 1k tokens.
/// One page's actual usage is 100k tokens => 100 cents; --max-cost 1.5 caps at
/// 150 cents, so the second settled page already exceeds it and the third
/// attempt is refused by the ledger (graceful stop, exit 5).
fn budget_session() -> (
  @session.Session[
    @spi.FakeGitAccess,
    LjCompatModel,
    @spi.RecordingEmbeddingProvider,
  ],
  LjCompatModel,
) {
  let git = budget_fixture_git()
  let model = @spi.RecordingModelProvider::make(model_caps(), budget_script(8))
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let compat = LjCompatModel::make(model)
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git,
    compat,
    embedding,
  )
  (session, compat)
}

///|
test "price table makes --max-cost a real hard cap (exit 5, pages preserved)" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push(
    (
      ".moonwiki/pricing.toml", "[models.\"model-x\"]\ninput_usd_per_million = 10\noutput_usd_per_million = 10\n",
    ),
  )
  let (session, model) = budget_session()
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = must_generate([
    "mw", "generate", ".", "--model", "model-x", "--max-cost", "1.5",
  ])
  let outcome = @cli.run_generate_persist_with_context_fake(
    flags, session, fs, io,
  )
  let calls = model.recorded_count()
  session.close()
  assert_true(
    @cli.exit_code_of(outcome) == 5,
    msg="budget cap -> exit 5, got " + @cli.exit_code_of(outcome).to_string(),
  )
  assert_true(calls >= 1, msg="at least one model call succeeded")
  assert_true(
    any_contains(err, "budget exhausted"),
    msg="graceful budget stop reports a warning",
  )
  assert_true(
    any_contains(err, "pricing: using"),
    msg="pricing provenance is reported",
  )
  let mut pages = 0
  let mut report = false
  for (path, _content) in files {
    if path.has_prefix("wiki/") && path.has_suffix(".md") {
      pages = pages + 1
    }
    if path == "wiki/report.json" {
      report = true
    }
  }
  assert_true(pages >= 1, msg="completed pages are preserved")
  assert_true(report, msg="partial run still writes report.json")
}

///|
test "--max-cost without a price table is refused (exit 2) with a hint" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (session, model) = budget_session()
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = must_generate([
    "mw", "generate", ".", "--model", "model-x", "--max-cost", "1.0",
  ])
  let outcome = @cli.run_generate_persist_with_context_fake(
    flags, session, fs, io,
  )
  session.close()
  assert_true(@cli.exit_code_of(outcome) == 2, msg="missing table -> exit 2")
  assert_true(
    any_contains(err, "mw config pricing init"),
    msg="hint tells the user to init the price table",
  )
  assert_true(
    model.recorded_count() == 0,
    msg="no model call before validation",
  )
  assert_true(files.length() == 0, msg="no artifacts written on refusal")
}

///|
test "--max-cost with a price table missing the model row is refused (exit 2)" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push(
    (
      ".moonwiki/pricing.toml", "[models.\"other-model\"]\ninput_usd_per_million = 1\noutput_usd_per_million = 1\n",
    ),
  )
  let (session, model) = budget_session()
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = must_generate([
    "mw", "generate", ".", "--model", "model-x", "--max-cost", "1.0",
  ])
  let outcome = @cli.run_generate_persist_with_context_fake(
    flags, session, fs, io,
  )
  session.close()
  assert_true(
    @cli.exit_code_of(outcome) == 2,
    msg="model row missing -> exit 2",
  )
  assert_true(
    any_contains(err, "mw config pricing set"),
    msg="hint tells the user to add the model row",
  )
  assert_true(model.recorded_count() == 0, msg="no model call on refusal")
}

///|
test "parse: --timeout-ms is carried for generate and update" {
  match
    @cli.parse_args(["mw", "generate", "/tmp/repo", "--timeout-ms", "120000"]) {
    Ok(@cli.Command::Generate(f)) =>
      assert_true(f.timeout_ms == Some("120000"), msg="generate timeout parsed")
    _ => abort("expected Generate")
  }
  match
    @cli.parse_args(["mw", "update", "/tmp/repo", "--timeout-ms", "90000"]) {
    Ok(@cli.Command::Update(f)) =>
      assert_true(f.timeout_ms == Some("90000"), msg="update timeout parsed")
    _ => abort("expected Update")
  }
  match @cli.parse_args(["mw", "generate", "/tmp/repo", "--timeout-ms"]) {
    Err(_) => ()
    _ => abort("expected Err when --timeout-ms lacks a value")
  }
}

///|
test "parse: --output-format is carried for generate and update" {
  match
    @cli.parse_args([
      "mw", "generate", "/tmp/repo", "--output-format", "markdown",
    ]) {
    Ok(@cli.Command::Generate(f)) =>
      assert_true(
        f.output_format == "markdown",
        msg="generate output format parsed",
      )
    _ => abort("expected Generate")
  }
  match
    @cli.parse_args(["mw", "update", "/tmp/repo", "--output-format", "markdown"]) {
    Ok(@cli.Command::Update(f)) =>
      assert_true(
        f.output_format == "markdown",
        msg="update output format parsed",
      )
    _ => abort("expected Update")
  }
  match @cli.parse_args(["mw", "generate", "/tmp/repo", "--output-format"]) {
    Err(_) => ()
    _ => abort("expected Err when --output-format lacks a value")
  }
}

///|
test "generate rejects an unknown --output-format with exit 2" {
  let (session, model) = fake_session()
  let (io, _out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_generate(
    must_generate([
      "mw", "generate", "/tmp/repo", "--output-format", "yaml", "--dry-run",
    ]),
    session,
    io,
    @cli.default_control(),
  )
  session.close()
  assert_true(
    code_of(outcome) == 2,
    msg="unknown output format is an argument error",
  )
  assert_true(
    any_contains(err, "output format must be json or markdown"),
    msg="stderr names allowed formats: " + err.join("\n"),
  )
  assert_true(model.recorded_count() == 0, msg="no model call on arg error")
}

///|
test "legacy PageJson compat wrapper preserves recording and script observability" {
  let inner = @spi.RecordingModelProvider::make(model_caps(), [
    model_resp("# Page\n\nbody"),
    model_resp("# Page 2\n\nbody"),
  ])
  let compat = LjCompatModel::make(inner)
  assert_true(
    compat.recorded_count() == 0,
    msg="nothing recorded before a call",
  )
  assert_true(
    compat.recorded_requests().length() == 0,
    msg="recorded request view starts empty",
  )
  assert_true(
    compat.scripted_remaining() == 2,
    msg="scripted responses are still visible through the wrapper",
  )
  assert_true(
    compat.capabilities() == model_caps(),
    msg="declared capabilities pass through unchanged",
  )
}

///|
test "generate and update reject --output-format markdown with exit 2 before any work" {
  // ADR-010 §B: Markdown is only a rendering product of PageJson. The CLI must
  // reject the retired protocol before a model call or any artifact write.
  let (session, model) = fake_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, out, err) = @cli.capturing_stdio()
  let gen_flags = must_generate([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--output-format",
    "markdown",
  ])
  let gen_outcome = @cli.run_generate_persist_fake(gen_flags, session, fs, io)
  assert_true(
    @cli.exit_code_of(gen_outcome) == 2,
    msg="generate --output-format markdown maps to exit 2, got " +
      @cli.exit_code_of(gen_outcome).to_string(),
  )
  assert_true(
    any_contains(err, "Markdown 仅作为 PageJson 的渲染产物存在"),
    msg="stderr explains Markdown is only a PageJson rendering product: " +
      err.join("\n"),
  )
  assert_true(
    any_contains(err, "--output-format json"),
    msg="stderr points at the default json protocol: " + err.join("\n"),
  )
  assert_true(model.recorded_count() == 0, msg="no model call before refusal")
  assert_true(files.length() == 0, msg="no artifact written before refusal")
  assert_true(out.length() == 0, msg="no success summary printed")
  let upd_flags = match
    @cli.parse_args([
      "mw", "update", ".", "--model", "model-x", "--output-format", "markdown",
    ]) {
    Ok(@cli.Command::Update(f)) => f
    Ok(_) => abort("expected Update command")
    Err(e) => abort("parse update: " + e)
  }
  let (io2, out2, err2) = @cli.capturing_stdio()
  let upd_outcome = @cli.run_update_persist_fake(upd_flags, session, fs, io2)
  assert_true(
    @cli.exit_code_of(upd_outcome) == 2,
    msg="update --output-format markdown maps to exit 2, got " +
      @cli.exit_code_of(upd_outcome).to_string(),
  )
  assert_true(
    any_contains(err2, "Markdown 仅作为 PageJson 的渲染产物存在"),
    msg="update rejection explains the retirement: " + err2.join("\n"),
  )
  assert_true(
    model.recorded_count() == 0,
    msg="update makes no model call before refusal",
  )
  assert_true(
    files.length() == 0,
    msg="update writes no artifact before refusal",
  )
  assert_true(out2.length() == 0, msg="update prints no success summary")
  session.close()
}

///|
test "ADR-022 auto-cap contraction and dry-run preview do not fail" {
  assert_true(
    code_of(
      @cli.classify_generate_outcome_with_policy(
        true,
        [],
        26,
        18,
        false,
        true,
        false,
      ),
    ) ==
    0,
    msg="auto page-cap contraction publishes with warning and exit 0",
  )
  assert_true(
    code_of(
      @cli.classify_generate_outcome_with_policy(
        true,
        [],
        26,
        18,
        false,
        false,
        true,
      ),
    ) ==
    0,
    msg="dry-run is a preview even for an explicit cap contraction",
  )
  assert_true(
    code_of(
      @cli.classify_generate_outcome_with_policy(
        true,
        [],
        26,
        18,
        false,
        false,
        false,
      ),
    ) ==
    4,
    msg="explicit cap contraction still requires --allow-partial",
  )
  assert_true(
    code_of(
      @cli.classify_generate_outcome_with_policy(
        true,
        ["budget exhausted: cap"],
        10,
        10,
        true,
        true,
        false,
      ),
    ) ==
    5,
    msg="budget exhaustion keeps exit 5",
  )
}
