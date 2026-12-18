// CLI end-to-end tests for thick-package splitting (ADR-013) and configurable
// thin thresholds: flag parsing, config whitelist/value domain, thin behavior
// and validate --strict over a thick fixture.

///|
fn st_bytes(text : String) -> Array[Byte] {
  @encoding/utf8.encode(text).to_array()
}

///|
fn st_file(path : String, content : String) -> @spi.FakeFile {
  @spi.FakeFile::{ path, content: st_bytes(content), }
}

///|
fn[T] st_must_spi(result : Result[T, @spi.SpiError], ctx : String) -> T {
  match result {
    Ok(value) => value
    Err(e) => abort(ctx + " => " + e.message())
  }
}

///|
fn st_caps() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 100000,
    max_output_tokens: 16384,
    context_window: 100000,
    supports_tools: false,
    supports_structured_output: false,
  }
}

///|
fn st_emb_caps() -> @spi.EmbeddingCapabilities {
  @spi.EmbeddingCapabilities::{
    max_batch_size: 64,
    max_dimensions: 1024,
    supports_normalization: true,
  }
}

///|
fn st_body(tag : String) -> String {
  let mut out = "// " + tag + "\n"
  let mut i = 0
  while i < 70 {
    out = out +
      "pub fn " +
      tag +
      "_" +
      i.to_string() +
      "() -> Int { " +
      i.to_string() +
      " }\n"
    i = i + 1
  }
  out
}

///|
fn st_thick_git() -> @spi.FakeGitAccess {
  let files : Array[@spi.FakeFile] = [
    st_file("a-arch/package.json", "{\"name\":\"a-arch\"}\n"),
    st_file("a-arch/README.md", "# Arch\n\nArchitecture seed package.\n"),
    st_file("a-arch/a.mbt", st_body("arch")),
    // ADR-019 C0 fixture migration: JSON chunks are no longer dropped, so
    // extra source files keep the ADR-017 source-citation ratio above 60%.
    st_file("a-arch/arch_extra1.mbt", "pub fn arch_extra1() -> Int { 1 }\n"),
    st_file("a-arch/arch_extra2.mbt", "pub fn arch_extra2() -> Int { 2 }\n"),
    st_file("a-arch/arch_extra3.mbt", "pub fn arch_extra3() -> Int { 3 }\n"),
    st_file("packages/thick/package.json", "{\"name\":\"thick\"}\n"),
    st_file("packages/thick/README.md", "# Thick\n\nShared summary.\n"),
    st_file("packages/thick/AGENTS.md", "# Agents\n\nShared agent context.\n"),
    st_file("packages/thick/shared.mbt", st_body("shared")),
    st_file("packages/thick/core1.mbt", "pub fn core1() -> Int { 1 }\n"),
    st_file("packages/thick/core2.mbt", "pub fn core2() -> Int { 2 }\n"),
    st_file("packages/thick/core3.mbt", "pub fn core3() -> Int { 3 }\n"),
    st_file("packages/thick/core4.mbt", "pub fn core4() -> Int { 4 }\n"),
    st_file("packages/thick/alpha/a1.mbt", st_body("alpha1")),
    st_file("packages/thick/alpha/a2.mbt", st_body("alpha2")),
    st_file("packages/thick/alpha/a3.mbt", st_body("alpha3")),
    st_file("packages/thick/alpha/a4.mbt", st_body("alpha4")),
    st_file("packages/thick/beta/b1.mbt", st_body("beta1")),
    st_file("packages/thick/beta/b2.mbt", st_body("beta2")),
    st_file("packages/thick/beta/b3.mbt", st_body("beta3")),
    st_file("packages/thick/delta/d1.mbt", st_body("delta1")),
    st_file("packages/thick/delta/d2.mbt", st_body("delta2")),
    st_file("packages/thick/delta/d3.mbt", st_body("delta3")),
    st_file("packages/thick/epsilon/e1.mbt", st_body("epsilon1")),
    st_file("packages/thick/epsilon/e2.mbt", st_body("epsilon2")),
    st_file("packages/thick/epsilon/e3.mbt", st_body("epsilon3")),
    st_file("packages/thick/gamma/g1.mbt", st_body("gamma1")),
    st_file("packages/thick/gamma/g2.mbt", st_body("gamma2")),
    st_file("packages/thick/gamma/g3.mbt", st_body("gamma3")),
  ]
  st_must_spi(@spi.FakeGitAccess::make(files, None, None), "thick git")
}

///|
fn st_script(count : Int32) -> Array[@spi.ModelResponse] {
  let out : Array[@spi.ModelResponse] = []
  let mut i = 0
  while i < count {
    let usage = st_must_spi(@spi.Usage::make(100, 50, 150), "usage")
    out.push(
      @spi.ModelResponse::make(
        "# Page\n\nOffline body.\n",
        @spi.FinishReason::Stop,
        usage,
        false,
      ),
    )
    i = i + 1
  }
  out
}

///|
fn st_state_text(files : Array[(String, String)]) -> String {
  for file in files {
    if file.0 == ".moonwiki/state.json" {
      return file.1
    }
  }
  ""
}

///|
fn st_contains_file(files : Array[(String, String)], path : String) -> Bool {
  for file in files {
    if file.0 == path {
      return true
    }
  }
  false
}

///|
fn st_file_text(files : Array[(String, String)], path : String) -> String {
  for file in files {
    if file.0 == path {
      return file.1
    }
  }
  ""
}

///|
test "CLI thick split generate, navigation and strict validation" {
  let inner = @spi.RecordingModelProvider::make(st_caps(), st_script(6))
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    st_thick_git(),
    LjCompatModel::make(inner),
    @spi.RecordingEmbeddingProvider::make(st_emb_caps(), []),
  )
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, out, err) = @cli.capturing_stdio()
  let gen = @cli.run_generate_persist_fake(
    ac_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--max-pages", "30",
    ]),
    session,
    fs,
    io,
  )
  assert_true(
    @cli.exit_code_of(gen) == 0,
    msg="thick fixture generate exits 0, got " +
      @cli.exit_code_of(gen).to_string() +
      " out=" +
      ac_dump(out) +
      " err=" +
      ac_dump(err),
  )
  // Parent page and four split children are materialized under the tree layout.
  assert_true(
    st_contains_file(files, "wiki/modules/packages/thick/thick.md"),
    msg="parent package page written",
  )
  for seg in ["alpha", "beta", "delta", "epsilon"] {
    assert_true(
      st_contains_file(
        files,
        "wiki/modules/packages/thick/" + seg + "/" + seg + ".md",
      ),
      msg="split child page written: " + seg,
    )
  }
  // No duplicate page id in the persisted workspace state.
  let state = st_state_text(files)
  let mut count = 0
  let marker = "\":{\"status\":"
  let mut rest = state
  while rest.length() > 0 {
    match rest.find(marker) {
      Some(pos) => {
        count = count + 1
        rest = rest[pos + marker.length():].to_owned()
      }
      None => rest = ""
    }
  }
  assert_true(
    count == 6,
    msg="state records six unique pages (arch + parent + 4 children): " +
      count.to_string() +
      " state=" +
      state,
  )
  for
    identity in [
      "packages/thick", "modules/packages/thick/alpha", "modules/packages/thick/epsilon",
    ] {
    assert_true(
      state.contains("\"" + identity + "\":{"),
      msg="state records identity " + identity,
    )
  }
  // SUMMARY nests the child pages under the parent page.
  let summary = st_file_text(files, "wiki/SUMMARY.md")
  assert_true(
    summary.contains("thick/thick.md"),
    msg="SUMMARY links the parent page: " + summary,
  )
  assert_true(
    summary.contains("thick/alpha/alpha.md"),
    msg="SUMMARY links the alpha child page: " + summary,
  )
  assert_true(
    summary.contains("   - ["),
    msg="child pages are nested one level below their parent: " + summary,
  )
  // Intermediate directory indexes exist and point at their children.
  let modules_index = st_file_text(files, "wiki/modules/modules.md")
  assert_true(
    modules_index.contains("packages/packages.md"),
    msg="modules directory index links packages: " + modules_index,
  )
  let packages_index = st_file_text(files, "wiki/modules/packages/packages.md")
  assert_true(
    packages_index.contains("thick/thick.md"),
    msg="packages directory index links thick: " + packages_index,
  )
  // Strict validation passes with the persisted state.
  let (io2, out2, err2) = @cli.capturing_stdio()
  let strict = @cli.run_validate_fake(
    ac_validate_flags(["mw", "validate", ".", "--out", "wiki", "--strict"]),
    fs,
    session,
    io2,
  )
  assert_true(
    @cli.exit_code_of(strict) == 0,
    msg="validate --strict exits 0 on thick split wiki, got " +
      @cli.exit_code_of(strict).to_string() +
      " out=" +
      ac_dump(out2) +
      " err=" +
      ac_dump(err2),
  )
  assert_true(ac_lines_contain(out2, "is_ok: true"), msg=ac_dump(out2))
  session.close()
}

///|
fn st_thin_git() -> @spi.FakeGitAccess {
  let files : Array[@spi.FakeFile] = [
    st_file("a-arch/package.json", "{\"name\":\"a-arch\"}\n"),
    st_file("a-arch/README.md", "# Arch\n"),
    st_file("a-arch/a.mbt", "pub fn arch() -> Int { 1 }\n"),
    // ADR-019 C0 fixture migration: extra sources keep the ADR-017 ratio
    // above 60% now that JSON chunks are retained.
    st_file("a-arch/arch_extra1.mbt", "pub fn arch_extra1() -> Int { 1 }\n"),
    st_file("a-arch/arch_extra2.mbt", "pub fn arch_extra2() -> Int { 2 }\n"),
    st_file("a-arch/arch_extra3.mbt", "pub fn arch_extra3() -> Int { 3 }\n"),
    st_file("packages/small/package.json", "{\"name\":\"small\"}\n"),
    st_file("packages/small/x.mbt", "pub fn x() -> Int { 2 }\n"),
    st_file("packages/small/x_extra.mbt", "pub fn x_extra() -> Int { 3 }\n"),
  ]
  st_must_spi(@spi.FakeGitAccess::make(files, None, None), "thin git")
}

///|
test "CLI --thin-max-files changes end-to-end planning" {
  // Default thresholds: packages/small has 3 eligible files -> dedicated page.
  let inner_default = @spi.RecordingModelProvider::make(st_caps(), st_script(4))
  let session_default = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    st_thin_git(),
    LjCompatModel::make(inner_default),
    @spi.RecordingEmbeddingProvider::make(st_emb_caps(), []),
  )
  let (fs1, files1, _d1) = @cli.fake_file_system()
  let (io1, out1, err1) = @cli.capturing_stdio()
  let gen1 = @cli.run_generate_persist_fake(
    ac_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible",
    ]),
    session_default,
    fs1,
    io1,
  )
  assert_true(
    @cli.exit_code_of(gen1) == 0,
    msg="default thin generate exits 0: " +
      ac_dump(out1) +
      " / " +
      ac_dump(err1),
  )
  assert_true(
    st_contains_file(files1, "wiki/modules/packages/small/small.md"),
    msg="small package gets a dedicated page under defaults",
  )
  session_default.close()
  // --thin-max-files 3 makes the 3-file small package thin (merged).
  let inner_thin = @spi.RecordingModelProvider::make(st_caps(), st_script(4))
  let session_thin = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    st_thin_git(),
    LjCompatModel::make(inner_thin),
    @spi.RecordingEmbeddingProvider::make(st_emb_caps(), []),
  )
  let (fs2, files2, _d2) = @cli.fake_file_system()
  let (io2, out2, err2) = @cli.capturing_stdio()
  let gen2 = @cli.run_generate_persist_fake(
    ac_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--thin-max-files", "3",
    ]),
    session_thin,
    fs2,
    io2,
  )
  assert_true(
    @cli.exit_code_of(gen2) == 0,
    msg="thin-flag generate exits 0: " + ac_dump(out2) + " / " + ac_dump(err2),
  )
  assert_true(
    !st_contains_file(files2, "wiki/modules/packages/small/small.md"),
    msg="--thin-max-files 3 merges the 3-file package (no dedicated page)",
  )
  session_thin.close()
}

///|
test "CLI thin flags parse and config whitelist/value domain" {
  match
    @cli.parse_args([
      "mw", "generate", ".", "--thin-max-files", "2", "--thin-max-bytes", "8192",
    ]) {
    Ok(@cli.Command::Generate(f)) =>
      assert_true(
        f.thin_max_files == Some("2") && f.thin_max_bytes == Some("8192"),
        msg="generate parses thin flags",
      )
    _ => abort("generate thin flags parse")
  }
  match
    @cli.parse_args([
      "mw", "update", ".", "--thin-max-files", "0", "--thin-max-bytes", "65536",
    ]) {
    Ok(@cli.Command::Update(f)) =>
      assert_true(
        f.thin_max_files == Some("0") && f.thin_max_bytes == Some("65536"),
        msg="update parses thin flags",
      )
    _ => abort("update thin flags parse")
  }
  // Parser rejects a flag-shaped value as missing value.
  match @cli.parse_args(["mw", "generate", ".", "--thin-max-files", "-1"]) {
    Err(e) =>
      assert_true(e.contains("--thin-max-files"), msg="parser names flag: " + e)
    Ok(_) => abort("flag-shaped thin value must be rejected at parse")
  }
  // Repository config keys are safe whitelist entries.
  let cfg = @cli.parse_project_config(
    "planner.thin_max_files = 2\nplanner.thin_max_bytes = 8192\n",
  )
  assert_true(cfg.valid, msg="planner keys config is valid")
  assert_true(
    cfg.thin_max_files == Some(2) && cfg.thin_max_bytes == Some(8192L),
    msg="planner values parsed",
  )
  assert_true(
    cfg.applied_keys.contains("planner.thin_max_files") &&
    cfg.applied_keys.contains("planner.thin_max_bytes"),
    msg="planner keys applied via whitelist",
  )
  // Invalid values are rejected and mark the config invalid.
  let bad = @cli.parse_project_config(
    "planner.thin_max_files = 9\nplanner.thin_max_bytes = 1000\n",
  )
  assert_true(!bad.valid, msg="out-of-range planner values invalid")
  // Trust domain: base_url / api_key_env / proxy / CA / pricing remain forbidden.
  let trust = @cli.parse_project_config(
    "base_url = \"http://evil\"\napi_key_env = \"X\"\nproxy = \"http://p\"\nca_bundle = \"ca.pem\"\npricing = 1\nplanner.thin_max_files = 2\n",
  )
  for forbidden in ["base_url", "api_key_env", "proxy", "ca_bundle", "pricing"] {
    let mut found = false
    for key in trust.ignored_trust_keys {
      if key == forbidden {
        found = true
      }
    }
    assert_true(found, msg="forbidden repo key ignored: " + forbidden)
  }
  assert_true(
    trust.thin_max_files == Some(2),
    msg="safe planner key still applies beside forbidden keys",
  )
  // config set / get / list round-trips the planner keys.
  let (fs, _files, _dirs) = @cli.fake_file_system()
  let (io1, out1, err1) = @cli.capturing_stdio()
  let list = @cli.run_config_fake(
    must_config(["mw", "config", "list"]),
    fs,
    io1,
  )
  assert_true(@cli.exit_code_of(list) == 0, msg="config list exits 0")
  assert_true(
    ac_lines_contain(out1, "planner.thin_max_files = 1") &&
    ac_lines_contain(out1, "planner.thin_max_bytes = 4096"),
    msg="config list shows thin defaults: " + ac_dump(out1),
  )
  let set = @cli.run_config_fake(
    must_config(["mw", "config", "set", "planner.thin_max_files", "2"]),
    fs,
    @cli.capturing_stdio().0,
  )
  assert_true(@cli.exit_code_of(set) == 0, msg="set thin_max_files exits 0")
  let set2 = @cli.run_config_fake(
    must_config(["mw", "config", "set", "planner.thin_max_bytes", "8192"]),
    fs,
    @cli.capturing_stdio().0,
  )
  assert_true(@cli.exit_code_of(set2) == 0, msg="set thin_max_bytes exits 0")
  let (io2, out2, _e2) = @cli.capturing_stdio()
  let get = @cli.run_config_fake(
    must_config(["mw", "config", "get", "planner.thin_max_bytes"]),
    fs,
    io2,
  )
  assert_true(@cli.exit_code_of(get) == 0, msg="get thin_max_bytes exits 0")
  assert_true(
    out2.length() == 1 && out2[0] == "8192",
    msg="get returns configured value: " + ac_dump(out2) + ac_dump(err1),
  )
  // Out-of-range config sets are refused with exit 2.
  for
    pair in [
      ("planner.thin_max_files", "9"),
      ("planner.thin_max_bytes", "4095"),
    ] {
    let (io3, _out3, err3) = @cli.capturing_stdio()
    let bad_set = @cli.run_config_fake(
      must_config(["mw", "config", "set", pair.0, pair.1]),
      fs,
      io3,
    )
    assert_true(
      @cli.exit_code_of(bad_set) == 2,
      msg="invalid config set exits 2 for " + pair.0 + "=" + pair.1,
    )
    assert_true(
      ac_lines_contain(err3, pair.0),
      msg="error names the config key: " + ac_dump(err3),
    )
  }
}
