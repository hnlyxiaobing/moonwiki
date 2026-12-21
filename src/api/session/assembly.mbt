// Default assembly (api:session@v1): wire platform:git + platform:local + the
// spi fakes into a concrete Session.
//
// This is the single default assembly root (architecture §4.3). The default
// model / embedding providers are the offline spi fakes: they surface
// `ScriptExhausted` if a real model call is attempted without a scripted
// response, so a default Session runs `dry_run` generation and all
// zero-model operations (validate / search) without any network. Real provider
// adapters land in M2; a caller can always `Session::open` with custom
// providers instead.

///|
/// The concrete default Session type: platform:git `GitCliAccess` + the offline
/// spi fakes. Exported so downstream code (cli, eval) can name it.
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
/// Open the default Session (platform:git + spi fakes). The model / provider /
/// language are recorded in `SessionConfig` for downstream use; the default
/// model and embedding are offline fakes, so generation requires either
/// `dry_run` or a custom provider injected via `Session::open`.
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
/// Build a safe local `Source` at the assembly boundary: validate `subdir` with
/// platform:local's path normalizer (defense in depth, alongside spi's own
/// `RepoPath` check) before handing it to `spi.Source::make_local`. This is the
/// wiring point that connects platform:local onto the spi Source port.
pub fn make_local_source(
  workspace_root : String,
  subdir : String,
) -> Result[@spi.Source, SessionError] {
  // An empty subdir means "the whole repository" and is valid for
  // spi.Source::make_local; platform:local's normalizer targets output paths
  // and rejects empty, so only validate a non-empty subdir (defense in depth).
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
