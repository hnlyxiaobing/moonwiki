///|
fn m4_caps() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 1000,
    max_output_tokens: 500,
    context_window: 1500,
    supports_tools: true,
    supports_structured_output: false,
  }
}

///|
fn m4_emb_caps() -> @spi.EmbeddingCapabilities {
  @spi.EmbeddingCapabilities::{
    max_batch_size: 64,
    max_dimensions: 1024,
    supports_normalization: true,
  }
}

///|
test "M4 exit 4: repository-limit rejection maps to the limits exit code" {
  let git = match @spi.FakeGitAccess::default() {
    Ok(g) => g
    Err(_) => abort("fake git")
  }
  let model = @spi.RecordingModelProvider::make(m4_caps(), [])
  let embedding = @spi.RecordingEmbeddingProvider::make(m4_emb_caps(), [])
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git,
    model,
    embedding,
  )
  let (fs, files, _dirs) = fake_file_system()
  let (io, _out, _err) = capturing_stdio()
  let flags = GenerateFlags::{
    ..dry_generate_flags("."),
    dry_run: false,
    cfg_max_files: 1,
  }
  let outcome = run_generate_persist_fake(flags, session, fs, io)
  assert_true(
    exit_code_of(outcome) == 4,
    msg="file-count overflow is exit 4, got " +
      exit_code_of(outcome).to_string(),
  )
  let mut state_published = false
  for (path, _content) in files {
    if path == ".moonwiki/state.json" {
      state_published = true
    }
  }
  assert_true(!state_published, msg="a rejected run publishes no state")
}

///|
test "whitebox: negative --max-output-tokens is an arg error (exit 2)" {
  let git = match @spi.FakeGitAccess::default() {
    Ok(g) => g
    Err(_) => abort("fake git")
  }
  let model = @spi.RecordingModelProvider::make(m4_caps(), [])
  let embedding = @spi.RecordingEmbeddingProvider::make(m4_emb_caps(), [])
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git,
    model,
    embedding,
  )
  let (fs, files, _dirs) = fake_file_system()
  let (io, _out, err) = capturing_stdio()
  let flags = GenerateFlags::{
    ..dry_generate_flags("."),
    max_output_tokens: Some("-1"),
  }
  let outcome = run_generate_persist_fake(flags, session, fs, io)
  assert_true(
    exit_code_of(outcome) == 2,
    msg="negative max_output_tokens is exit 2, got " +
      exit_code_of(outcome).to_string(),
  )
  let mut named = false
  for line in err {
    if line.contains("--max-output-tokens") {
      named = true
    }
  }
  assert_true(named, msg="diagnostic names the flag")
  assert_true(files.length() == 0, msg="a rejected value writes nothing")
  session.close()
}

///|
fn m4_gate_bps(f : GenerateFlags) -> Result[Int32, CliOutcome] {
  match build_generate_options(f, "run-gate", "2026-01-01T00:00:00Z") {
    Ok(opts) => Ok(opts.min_source_citation_ratio_bps)
    Err(c) => Err(c)
  }
}

///|
test "whitebox: ADR-017 --min-source-citation-ratio plumbing and precedence" {
  let base = dry_generate_flags("/tmp/repo")
  match m4_gate_bps(base) {
    Ok(bps) => assert_eq(bps, 6_000)
    Err(_) => abort("default gate options rejected")
  }
  match m4_gate_bps({ ..base, min_source_citation_ratio: Some("0.8"), }) {
    Ok(bps) => assert_eq(bps, 8_000)
    Err(_) => abort("0.8 gate options rejected")
  }
  match m4_gate_bps({ ..base, min_source_citation_ratio: Some("0"), }) {
    Ok(bps) => assert_eq(bps, 0)
    Err(_) => abort("0 gate options rejected")
  }
  match m4_gate_bps({ ..base, cfg_min_source_citation_ratio: Some("0.9"), }) {
    Ok(bps) => assert_eq(bps, 9_000)
    Err(_) => abort("config gate options rejected")
  }
  match
    m4_gate_bps({
      ..base,
      min_source_citation_ratio: Some("0"),
      cfg_min_source_citation_ratio: Some("0.9"),
    }) {
    Ok(bps) => assert_eq(bps, 0)
    Err(_) => abort("CLI precedence options rejected")
  }
  for bad in ["1.5", "-0.1", "abc", ""] {
    match m4_gate_bps({ ..base, min_source_citation_ratio: Some(bad), }) {
      Err(c) =>
        assert_true(
          exit_code_of(c) == 2,
          msg="invalid ratio '" + bad + "' is exit 2",
        )
      Ok(_) => abort("invalid ratio accepted: " + bad)
    }
  }
}

///|
fn m4_thin_thresholds(f : GenerateFlags) -> Result[(Int32, Int64), CliOutcome] {
  match build_generate_options(f, "run-thin", "2026-01-01T00:00:00Z") {
    Ok(opts) => Ok((opts.thin_max_files, opts.thin_max_bytes))
    Err(c) => Err(c)
  }
}

///|
test "whitebox: ADR-013 thin thresholds plumbing and precedence" {
  let base = dry_generate_flags("/tmp/repo")
  match m4_thin_thresholds(base) {
    Ok(pair) => {
      assert_eq(pair.0, 0)
      assert_eq(pair.1, 0L)
    }
    Err(_) => abort("default thin options rejected")
  }
  match
    m4_thin_thresholds({
      ..base,
      thin_max_files: Some("3"),
      thin_max_bytes: Some("8192"),
    }) {
    Ok(pair) => {
      assert_eq(pair.0, 3)
      assert_eq(pair.1, 8192L)
    }
    Err(_) => abort("explicit thin options rejected")
  }
  match
    m4_thin_thresholds({
      ..base,
      cfg_thin_max_files: Some(2),
      cfg_thin_max_bytes: Some(16384L),
    }) {
    Ok(pair) => {
      assert_eq(pair.0, 2)
      assert_eq(pair.1, 16384L)
    }
    Err(_) => abort("config thin options rejected")
  }
  match
    m4_thin_thresholds({
      ..base,
      thin_max_files: Some("5"),
      thin_max_bytes: Some("32768"),
      cfg_thin_max_files: Some(2),
      cfg_thin_max_bytes: Some(16384L),
    }) {
    Ok(pair) => {
      assert_eq(pair.0, 5)
      assert_eq(pair.1, 32768L)
    }
    Err(_) => abort("CLI precedence thin options rejected")
  }
  for bad in ["9", "-1", "abc", ""] {
    match m4_thin_thresholds({ ..base, thin_max_files: Some(bad), }) {
      Err(c) =>
        assert_true(
          exit_code_of(c) == 2,
          msg="invalid thin_max_files '" + bad + "' is exit 2",
        )
      Ok(_) => abort("invalid thin_max_files accepted: " + bad)
    }
  }
  for bad in ["4095", "65537", "0", "abc", ""] {
    match m4_thin_thresholds({ ..base, thin_max_bytes: Some(bad), }) {
      Err(c) =>
        assert_true(
          exit_code_of(c) == 2,
          msg="invalid thin_max_bytes '" + bad + "' is exit 2",
        )
      Ok(_) => abort("invalid thin_max_bytes accepted: " + bad)
    }
  }
}
