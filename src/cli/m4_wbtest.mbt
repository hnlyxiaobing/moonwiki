// Whitebox M4 CLI tests: in-package so read-only flag structs can be built.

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
  // The default fake has three files; a one-file limit must reject the run at
  // the inventory stage, before any model call.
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
