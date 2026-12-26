///|
pub(all) struct SessionConfig {
  model_name : String
  provider : String
  language : String
  base_url : String?
  token_env : String?
}

///|
pub fn SessionConfig::make(
  model_name : String,
  provider : String,
  language : String,
) -> SessionConfig {
  SessionConfig::{
    model_name,
    provider,
    language,
    base_url: None,
    token_env: None,
  }
}

///|
pub fn SessionConfig::with_network(
  self : SessionConfig,
  base_url : String?,
  token_env : String?,
) -> SessionConfig {
  { ..self, base_url, token_env, }
}

///|
pub struct Session[G, M, E] {
  config : SessionConfig
  git : G
  model : M
  embedding : E
  closed : Array[Bool]
  run_token : Array[@spi.FakeCancellationToken?]
  sleeper : Array[(Int64) -> Unit]
  model_cache : Array[@usecases.ModelCacheHooks?]
  deterministic_cache : Array[@usecases.DeterministicCacheHooks?]
  snapshot_commit_resolver : Array[(@spi.SnapshotHandle) -> String?]
  page_worker : Array[@usecases.PageWorkerRunner?]
  reasoning_tracker : Array[@usecases.ReasoningTracker?]
}

///|
pub fn[G, M, E] Session::open(
  config : SessionConfig,
  git : G,
  model : M,
  embedding : E,
) -> Session[G, M, E] {
  Session::{
    config,
    git,
    model,
    embedding,
    closed: [false],
    run_token: [None],
    sleeper: [fn(_delay_ms : Int64) { () }],
    model_cache: [None],
    deterministic_cache: [None],
    snapshot_commit_resolver: [fn(_handle : @spi.SnapshotHandle) { None }],
    page_worker: [None],
    reasoning_tracker: [None],
  }
}

///|
pub fn[G, M, E] Session::with_sleeper(
  self : Session[G, M, E],
  sleeper : (Int64) -> Unit,
) -> Session[G, M, E] {
  self.sleeper[0] = sleeper
  self
}

///|
pub fn[G, M, E] Session::with_page_worker(
  self : Session[G, M, E],
  runner : @usecases.PageWorkerRunner,
) -> Session[G, M, E] {
  self.page_worker[0] = Some(runner)
  self
}

///|
pub fn[G, M, E] Session::with_reasoning_tracker(
  self : Session[G, M, E],
  tracker : @usecases.ReasoningTracker,
) -> Session[G, M, E] {
  self.reasoning_tracker[0] = Some(tracker)
  self
}

///|
pub fn[G, M, E] Session::is_closed(self : Session[G, M, E]) -> Bool {
  self.closed[0]
}

///|
pub fn[G, M, E] Session::close(self : Session[G, M, E]) -> Unit {
  if self.closed[0] {
    return
  }
  self.closed[0] = true
  match self.run_token[0] {
    Some(t) => t.cancel()
    None => ()
  }
}

///|
pub fn[G, M, E] Session::config(self : Session[G, M, E]) -> SessionConfig {
  self.config
}
