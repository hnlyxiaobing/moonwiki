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
pub(all) struct SessionConfig {
  model_name : String
  provider : String
  language : String
}

///|
pub fn SessionConfig::make(
  model_name : String,
  provider : String,
  language : String,
) -> SessionConfig {
  SessionConfig::{ model_name, provider, language, }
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
  }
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
