// Sync facade: generate / update (api:session@v1).
//
// Each facade reuses the Session runtime (the held providers) instead of
// starting a runtime per call. It builds a fresh per-run cancellation token,
// links the caller's token to it (so caller cancel OR Session::close cancels
// the run), drives the use case, then clears the in-flight token. A closed
// Session is rejected before any provider is touched.
//
// The per-call boilerplate is inlined (not shared through a helper) because
// MoonBit rejects an unused trait bound under `-d`: each bound is exercised
// directly by the `@usecases.*` call in the same function body.

///|
/// Run a full cold-start wiki generation. Reuses the Session's providers;
/// `options.dry_run` returns the plan + coverage without a model call.
pub fn[
  G : @spi.GitAccess,
  M : @spi.ModelProvider,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
] Session::generate(
  self : Session[G, M, E],
  options : @usecases.GenerateOptions,
  rc : RunControl[P, C],
) -> Result[@usecases.GenerateReport, SessionError] {
  if self.is_closed() {
    return Err(Closed("session is closed"))
  }
  let run_token = @spi.FakeCancellationToken::make()
  self.run_token[0] = Some(run_token)
  let reg = rc.cancel.on_cancel(fn(_ : Unit) { run_token.cancel() })
  let services = @usecases.Services::make(
    self.git,
    self.model,
    self.embedding,
    rc.progress,
  )
  let result = @usecases.generate(services, options, run_token)
  reg.dispose()
  self.run_token[0] = None
  match result {
    Ok(r) => Ok(r)
    Err(e) => Err(UseCase(e))
  }
}

///|
/// Run an incremental update. Only pages invalidated by manifest / fingerprint
/// comparison are regenerated; `options.base.dry_run` short-circuits before any
/// model call.
pub fn[
  G : @spi.GitAccess,
  M : @spi.ModelProvider,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
] Session::update(
  self : Session[G, M, E],
  options : @usecases.UpdateOptions,
  rc : RunControl[P, C],
) -> Result[@usecases.UpdateReport, SessionError] {
  if self.is_closed() {
    return Err(Closed("session is closed"))
  }
  let run_token = @spi.FakeCancellationToken::make()
  self.run_token[0] = Some(run_token)
  let reg = rc.cancel.on_cancel(fn(_ : Unit) { run_token.cancel() })
  let services = @usecases.Services::make(
    self.git,
    self.model,
    self.embedding,
    rc.progress,
  )
  let result = @usecases.update(services, options, run_token)
  reg.dispose()
  self.run_token[0] = None
  match result {
    Ok(r) => Ok(r)
    Err(e) => Err(UseCase(e))
  }
}
