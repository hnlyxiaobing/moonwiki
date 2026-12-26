///|
pub type DefaultSession = Session[
  @git.GitCliAccess,
  @spi.RecordingModelProvider,
  @spi.RecordingEmbeddingProvider,
]

///|
fn default_model_caps() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 1000,
    max_output_tokens: 500,
    context_window: 1500,
    supports_tools: true,
    supports_structured_output: false,
  }
}

///|
fn default_emb_caps() -> @spi.EmbeddingCapabilities {
  @spi.EmbeddingCapabilities::{
    max_batch_size: 64,
    max_dimensions: 1024,
    supports_normalization: true,
  }
}

///|
pub fn Session::open_default(
  model_name : String,
  provider : String,
  language : String,
) -> DefaultSession {
  let git = @git.GitCliAccess::system()
  let model = @spi.RecordingModelProvider::make(default_model_caps(), [])
  let embedding = @spi.RecordingEmbeddingProvider::make(default_emb_caps(), [])
  let session = Session::open(
    SessionConfig::make(model_name, provider, language),
    git,
    model,
    embedding,
  )
  session.with_git_cli_snapshot_metadata(git)
}

///|
pub fn make_local_source(
  workspace_root : String,
  subdir : String,
) -> Result[@spi.Source, SessionError] {
  let norm = if subdir.length() == 0 {
    ""
  } else {
    match @local.normalize(subdir) {
      Ok(s) => s
      Err(e) => return Err(InvalidInput("unsafe subdir: " + e.message()))
    }
  }
  match @spi.Source::make_local(workspace_root, norm) {
    Ok(s) => Ok(s)
    Err(e) => Err(InvalidInput(e.message()))
  }
}
