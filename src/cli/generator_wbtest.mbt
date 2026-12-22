// Whitebox tests for the ADR-033 Phase 3 CLI --generator flag, deterministic
// precheck relaxation and additive state/report fields.

///|
/// Build one fake git file fixture.
fn gw_file(path : String, content : String) -> @spi.FakeFile {
  @spi.FakeFile::{ path, content: @encoding/utf8.encode(content).to_array(), }
}

///|
/// Small three-package FakeGit fixture (plans overview + module pages).
fn gw_fixture_files() -> Array[@spi.FakeFile] {
  let files : Array[@spi.FakeFile] = [
    gw_file("moon.mod", "name = \"gw/fixture\"\nversion = \"0.1.0\"\n"),
    gw_file(
      "README.md", "# Gateway Fixture\n\nFixture documentation for deterministic CLI generation.\n",
    ),
  ]
  let mut i = 0
  while i < 3 {
    let pkg = ["alpha", "beta", "gamma"][i]
    files.push(
      gw_file(
        "packages/" + pkg + "/moon.pkg",
        "import {\n  \"moonbitlang/core/string\"\n}\n",
      ),
    )
    files.push(
      gw_file(
        "packages/" + pkg + "/lib.mbt",
        "///|\npub fn " +
        pkg +
        "_value(input : Int32) -> Int32 {\n  input + 1\n}\n",
      ),
    )
    files.push(
      gw_file(
        "packages/" + pkg + "/README.md",
        "# " + pkg + "\n\nPackage " + pkg + " documentation.\n",
      ),
    )
    i = i + 1
  }
  files
}

///|
/// Find one fake-fs file body by exact path.
fn gw_find_file(files : Array[(String, String)], path : String) -> String? {
  for (p, content) in files {
    if p == path {
      return Some(content)
    }
  }
  None
}

///|
/// Find one fake-fs file body whose path ends with `suffix`.
fn gw_find_suffix(files : Array[(String, String)], suffix : String) -> String? {
  for (p, content) in files {
    if p.has_suffix(suffix) {
      return Some(content)
    }
  }
  None
}

///|

///|
/// Remove every occurrence of `needle` from `text`.
fn gw_remove_all(text : String, needle : String) -> String {
  let parts : Array[String] = []
  for part in text.split(needle) {
    parts.push(part.to_owned())
  }
  parts.join("")
}

///|
test "CLI parses --generator for generate and update and rejects invalid values" {
  match parse_args(["mw", "generate", ".", "--generator", "hybrid"]) {
    Ok(Command::Generate(f)) =>
      assert_true(f.generator == "hybrid", msg=f.generator)
    _ => abort("expected generate command")
  }
  match parse_args(["mw", "generate", ".", "--generator", "deterministic"]) {
    Ok(Command::Generate(f)) =>
      assert_true(f.generator == "deterministic", msg=f.generator)
    _ => abort("expected generate command")
  }
  match parse_args(["mw", "update", ".", "--generator", "hybrid"]) {
    Ok(Command::Update(f)) =>
      assert_true(f.generator == "hybrid", msg=f.generator)
    _ => abort("expected update command")
  }
  // Default stays llm, and an explicit `--generator llm` is the kill switch.
  match parse_args(["mw", "generate", "."]) {
    Ok(Command::Generate(f)) =>
      assert_true(f.generator == "llm", msg=f.generator)
    _ => abort("expected generate command")
  }
  match parse_args(["mw", "generate", ".", "--generator", "llm"]) {
    Ok(Command::Generate(f)) =>
      assert_true(f.generator == "llm", msg=f.generator)
    _ => abort("expected generate command")
  }
  // Invalid generator is rejected at option build time (exit 2).
  match parse_args(["mw", "generate", ".", "--generator", "magic"]) {
    Ok(Command::Generate(f)) => {
      let source = match @spi.Source::make_local(".", "") {
        Ok(s) => s
        Err(_) => abort("local source")
      }
      match
        build_generate_options_for_source(
          f, "run", "1970-01-01T00:00:00Z", source,
        ) {
        Ok(_) => abort("invalid --generator must fail")
        Err(ArgError(message)) =>
          assert_true(
            message.contains("--generator must be llm, hybrid or deterministic"),
            msg=message,
          )
        Err(_) => abort("expected ArgError")
      }
    }
    _ => abort("expected generate command")
  }
}

///|
test "deterministic generator relaxes model precheck while hybrid still requires model config" {
  let source = match @spi.Source::make_local(".", "") {
    Ok(s) => s
    Err(_) => abort("local source")
  }
  // Empty model/provider flags: deterministic builds honest options.
  match parse_args(["mw", "generate", ".", "--generator", "deterministic"]) {
    Ok(Command::Generate(f)) => {
      let f = { ..f, model: "", provider: "", token_env: "", base_url: "", }
      match
        build_generate_options_for_source(
          f, "run", "1970-01-01T00:00:00Z", source,
        ) {
        Ok(opts) => {
          assert_true(
            opts.generator is @session.GeneratorMode::Deterministic,
            msg="generator option set",
          )
          assert_true(opts.model_name == "deterministic", msg=opts.model_name)
          assert_true(opts.provider == "deterministic", msg=opts.provider)
        }
        Err(_) => abort("deterministic options build must not require a model")
      }
    }
    _ => abort("expected generate command")
  }
  // Hybrid keeps the existing trusted model precheck (no implicit model).
  match parse_args(["mw", "generate", ".", "--generator", "hybrid"]) {
    Ok(Command::Generate(f)) => {
      let f = { ..f, model: "", provider: "openai-compatible", base_url: "", }
      match model_of_generate_flags(f) {
        Ok(_) => abort("hybrid with empty model must fail precheck")
        Err(ArgError(message)) =>
          assert_true(message.contains("--model is required"), msg=message)
        Err(_) => abort("expected ArgError")
      }
    }
    _ => abort("expected generate command")
  }
}

///|
test "deterministic CLI generate persists report and state with generator fields and zero model calls" {
  let flags = match
    parse_args([
      "mw", "generate", ".", "--generator", "deterministic", "--out", "wiki",
    ]) {
    Ok(Command::Generate(f)) => f
    _ => abort("expected generate command")
  }
  let flags = {
    ..flags,
    model: "",
    provider: "",
    token_env: "",
    base_url: "",
    cfg_max_files: 1000,
    cfg_max_size_bytes: 10_000_000,
  }
  let git = match @spi.FakeGitAccess::make(gw_fixture_files(), None, None) {
    Ok(g) => g
    Err(e) => abort("fake git: " + e.message())
  }
  let model = @spi.RecordingModelProvider::make(
    @spi.ModelCapabilities::{
      max_input_tokens: 100000,
      max_output_tokens: 10000,
      context_window: 100000,
      supports_tools: false,
      supports_structured_output: false,
    },
    [],
  )
  let session = @session.Session::open(
    @session.SessionConfig::make("deterministic", "deterministic", "en"),
    git,
    model,
    @session.make_offline_embedding(),
  )
  let (fs, files, _dirs) = fake_file_system()
  let (io, _out, _err) = capturing_stdio()
  let outcome = run_generate_persist_fake(flags, session, fs, io)
  close_session(session)
  assert_true(exit_code_of(outcome) == 0, msg="deterministic generate success")
  assert_true(model.recorded_count() == 0, msg="zero model calls")
  let report_json = match gw_find_file(files, "wiki/report.json") {
    Some(text) => text
    None => abort("report.json missing")
  }
  assert_true(
    report_json.contains("\"generator\":\"deterministic\""),
    msg=report_json[:400].to_owned(),
  )
  assert_true(
    report_json.contains("\"slot_schema_version\":1"),
    msg="slot schema version recorded",
  )
  let state_json = match gw_find_suffix(files, "/state.json") {
    Some(text) => text
    None => abort("state.json missing")
  }
  assert_true(
    state_json.contains("\"generator\":\"deterministic\""),
    msg=state_json[:400].to_owned(),
  )
  assert_true(
    state_json.contains("\"slot_schema_version\":1"),
    msg="state slot schema version",
  )
  // State parses back through the strict decoder.
  match @session.parse_workspace_state(state_json) {
    Ok(state) =>
      assert_true(
        state.generator == Some("deterministic") &&
        state.slot_schema_version == Some(1),
        msg="state fields decoded",
      )
    Err(e) => abort("state parse failed: " + e.message())
  }
  // Legacy llm state has neither additive field and still decodes.
  let legacy_state = gw_remove_all(
    gw_remove_all(state_json, ",\"generator\":\"deterministic\""),
    ",\"slot_schema_version\":1",
  )
  assert_true(
    !legacy_state.contains("\"generator\":") &&
    !legacy_state.contains("\"slot_schema_version\":"),
    msg="legacy state fixture has no generator fields",
  )
  match @session.parse_workspace_state(legacy_state) {
    Ok(state) =>
      assert_true(
        state.generator == None && state.slot_schema_version == None,
        msg="absent generator fields decode as None",
      )
    Err(e) => abort("legacy state parse failed: " + e.message())
  }
}
