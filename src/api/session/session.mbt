// Session type + runtime lifecycle (api:session@v1, architecture §4.3 / §5.4).
//
// A Session explicitly owns its configuration and the three injected providers
// (git / model / embedding); the progress sink and cancellation token are
// per-run and arrive through RunControl. There is no global singleton: every
// Session carries its own closed flag and in-flight run token in shared array
// cells, so two Sessions never interfere and mutations survive the by-value
// self passing (same convention as the spi fakes / platform adapters).
//
// `close` is idempotent: it marks the Session closed and cancels the in-flight
// run token (if any). Starting an operation on a closed Session is rejected by
// every facade with `Err(Closed)`.

///|
/// The default model / provider / language configuration a Session is opened
/// with. Facades take per-call options that can override these; the stored
/// config is the assembly-time default.
///
/// Additive M2 extension (task-10): the trusted provider endpoint and the
/// credential *environment variable name* are recorded here so diagnostics and
/// the library caller can see the assembly-time choices without reading the
/// environment again. Neither field is a credential value: `token_env` holds a
/// variable NAME, and `base_url` is validated when the provider is built. Both
/// default to `None`, so the existing three-argument `SessionConfig::make` and
/// every existing caller are unchanged.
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
/// Record the trusted assembly choices additively (additive task-10 builder).
///
/// `base_url` is the trusted provider endpoint (or `None` for the offline
/// default assembly); `token_env` is the NAME of the credential environment
/// variable (or `None`). The credential value itself is never stored here.
pub fn SessionConfig::with_network(
  self : SessionConfig,
  base_url : String?,
  token_env : String?,
) -> SessionConfig {
  { ..self, base_url, token_env, }
}

///|
/// A live Session: holds config + providers + lifecycle state. Generic over the
/// concrete provider types so callers inject platform adapters or the spi
/// fakes; the facade methods carry the trait bounds.
pub struct Session[G, M, E] {
  config : SessionConfig
  git : G
  model : M
  embedding : E
  closed : Array[Bool]
  run_token : Array[@spi.FakeCancellationToken?]
  // Injected provider-retry backoff sleeper (additive, task-10). Defaults to a
  // no-op so offline L0 tests stay instant; the real assembly root installs
  // `platform/local`'s blocking sleep via `Session::with_sleeper`. Array cell so
  // the update survives MoonBit's by-value `self` passing, like `closed`.
  sleeper : Array[(Int64) -> Unit]
  // Optional model-response cache seam (architecture §7.3), installed by
  // `Session::with_model_cache` only for runs that did not pass `--no-cache`.
  // Defaults to None so existing sessions/tests make no cache/filesystem access.
  model_cache : Array[@usecases.ModelCacheHooks?]
  // Optional deterministic fact/compile cache seam (ADR-033 Phase 4),
  // installed by `Session::with_deterministic_cache` only for runs that did
  // not pass `--no-cache`. Defaults to None.
  deterministic_cache : Array[@usecases.DeterministicCacheHooks?]
  // Optional resolved-snapshot-commit lookup (ADR-031). The frozen
  // `api:spi@v2` GitAccess trait only exposes an opaque SnapshotHandle; the
  // default assembly installs a lookup over the concrete git adapter so local
  // Git repositories keep their resolved HEAD commit (and remote branch/tag /
  // default keep their resolved commit). Defaults to `None` for fake/test
  // sessions so existing behavior is byte-for-byte unchanged.
  snapshot_commit_resolver : Array[(@spi.SnapshotHandle) -> String?]
  // Optional native multi-process page worker runner (ADR-029), installed by
  // the real assembly root. Defaults to None so fake/test sessions keep the
  // serial path byte-identical.
  page_worker : Array[@usecases.PageWorkerRunner?]
  // Optional per-session reasoning token side channel (ADR-043). Shared by
  // every facade run attached to this Session; defaults to None so runs
  // without an installed tracker stay byte-identical.
  reasoning_tracker : Array[@usecases.ReasoningTracker?]
}

///|
/// Open a Session with injected providers and configuration. No global state is
/// touched and no network is initiated at open time.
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
/// Install the provider-retry backoff sleeper used by every facade run.
///
/// Additive (task-10): the default from `Session::open` is a no-op so offline
/// L0 tests are instant and deterministic; the real assembly root injects
/// `platform/local`'s blocking sleep. The sleeper only performs the delay the
/// pure `app:runner@v1` retry policy already computed — it decides nothing.
pub fn[G, M, E] Session::with_sleeper(
  self : Session[G, M, E],
  sleeper : (Int64) -> Unit,
) -> Session[G, M, E] {
  self.sleeper[0] = sleeper
  self
}

///|
/// Install the opt-in native multi-process page worker runner (ADR-029).
/// Additive and optional; without it `--concurrency 1` remains the default
/// serial path and higher values fall back to serial with a warning.
pub fn[G, M, E] Session::with_page_worker(
  self : Session[G, M, E],
  runner : @usecases.PageWorkerRunner,
) -> Session[G, M, E] {
  self.page_worker[0] = Some(runner)
  self
}

///|
/// Install the non-SPI `reasoning_tokens` side-channel tracker (ADR-043).
/// Additive: without a tracker, `model.attempt` KV text and reports are
/// unchanged.
pub fn[G, M, E] Session::with_reasoning_tracker(
  self : Session[G, M, E],
  tracker : @usecases.ReasoningTracker,
) -> Session[G, M, E] {
  self.reasoning_tracker[0] = Some(tracker)
  self
}

///|
/// `true` once `close` has been called. A closed Session rejects every new
/// operation.
pub fn[G, M, E] Session::is_closed(self : Session[G, M, E]) -> Bool {
  self.closed[0]
}

///|
/// Close the Session: stop accepting new work and cancel any in-flight run.
/// Idempotent: a second call is a no-op.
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
/// The configuration this Session was opened with.
pub fn[G, M, E] Session::config(self : Session[G, M, E]) -> SessionConfig {
  self.config
}
