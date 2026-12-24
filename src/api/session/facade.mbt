// Sync facade: generate / update / validate / search / rebuild_index
// (api:session@v2; generate/update/validate/search unchanged from v1).
//
// Each facade reuses the Session runtime (the held providers) instead of
// starting a runtime per call. It builds a fresh per-run cancellation token,
// links the caller's token to it (so caller cancel OR Session::close cancels
// the run), drives the use case, then clears the in-flight token. A closed
// Session is rejected before any provider is touched; an already-cancelled
// caller token short-circuits before any work starts.
//
// The per-call boilerplate is inlined (not shared through a helper) because
// MoonBit rejects an unused trait bound under `-d`: each bound is exercised
// directly by the `@usecases.*` call in the same function body. Bounds mirror
// app:usecases@v1 exactly (validate constrains nothing on G/M/E; search and
// rebuild_index only on G; generate/update on G + M).

///|
/// Attach the session's optional native page worker runner (ADR-029) to a
/// per-run Services bundle. Additive: no runner means the exact serial path.
fn[G, M, E, P] services_with_page_worker(
  self : Session[G, M, E],
  services : @usecases.Services[G, M, E, P],
) -> @usecases.Services[G, M, E, P] {
  let services = match self.page_worker[0] {
    Some(runner) => @usecases.Services::with_page_worker(services, runner)
    None => services
  }
  match self.reasoning_tracker[0] {
    Some(tracker) => services.with_reasoning_tracker(tracker)
    None => services
  }
}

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
  if rc.cancel.is_cancelled() {
    return Err(UseCase(@usecases.UseCaseError::Cancelled))
  }
  let run_token = @spi.FakeCancellationToken::make()
  self.run_token[0] = Some(run_token)
  let reg = rc.cancel.on_cancel(fn(_ : Unit) { run_token.cancel() })
  let services = @usecases.Services::with_sleeper(
    @usecases.Services::make(self.git, self.model, self.embedding, rc.progress),
    self.sleeper[0],
  )
  let services = services_with_session_cache(self, services)
  let services = services_with_page_worker(self, services)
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
  if rc.cancel.is_cancelled() {
    return Err(UseCase(@usecases.UseCaseError::Cancelled))
  }
  let run_token = @spi.FakeCancellationToken::make()
  self.run_token[0] = Some(run_token)
  let reg = rc.cancel.on_cancel(fn(_ : Unit) { run_token.cancel() })
  let services = @usecases.Services::with_sleeper(
    @usecases.Services::make(self.git, self.model, self.embedding, rc.progress),
    self.sleeper[0],
  )
  let services = services_with_session_cache(self, services)
  let services = services_with_page_worker(self, services)
  let result = @usecases.update(services, options, run_token)
  reg.dispose()
  self.run_token[0] = None
  match result {
    Ok(r) => Ok(r)
    Err(e) => Err(UseCase(e))
  }
}

///|
/// Validate generated wiki pages (markdown structure + internal links;
/// references only when a snapshot + evidence are supplied). Zero model, zero
/// network. Constrains only the progress sink + cancellation token, matching
/// app:usecases@v1.
pub fn[G, M, E, P : @spi.ProgressSink, C : @spi.CancellationToken] Session::validate(
  self : Session[G, M, E],
  options : @usecases.ValidateOptions,
  rc : RunControl[P, C],
) -> Result[@usecases.ValidateReport, SessionError] {
  if self.is_closed() {
    return Err(Closed("session is closed"))
  }
  if rc.cancel.is_cancelled() {
    return Err(UseCase(@usecases.UseCaseError::Cancelled))
  }
  let run_token = @spi.FakeCancellationToken::make()
  self.run_token[0] = Some(run_token)
  let reg = rc.cancel.on_cancel(fn(_ : Unit) { run_token.cancel() })
  let services = @usecases.Services::with_sleeper(
    @usecases.Services::make(self.git, self.model, self.embedding, rc.progress),
    self.sleeper[0],
  )
  let result = @usecases.validate(services, options, run_token)
  reg.dispose()
  self.run_token[0] = None
  match result {
    Ok(r) => Ok(r)
    Err(e) => Err(UseCase(e))
  }
}

///|
/// BM25 retrieval over the snapshot's chunk index. Rebuilds the index from the
/// current snapshot on every call; zero model, zero network. Constrains only
/// `G : GitAccess` (plus progress + cancellation), matching app:usecases@v1.
pub fn[
  G : @spi.GitAccess,
  M,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
] Session::search(
  self : Session[G, M, E],
  options : @usecases.SearchOptions,
  rc : RunControl[P, C],
) -> Result[@usecases.SearchReport, SessionError] {
  if self.is_closed() {
    return Err(Closed("session is closed"))
  }
  if rc.cancel.is_cancelled() {
    return Err(UseCase(@usecases.UseCaseError::Cancelled))
  }
  let run_token = @spi.FakeCancellationToken::make()
  self.run_token[0] = Some(run_token)
  let reg = rc.cancel.on_cancel(fn(_ : Unit) { run_token.cancel() })
  let services = @usecases.Services::with_sleeper(
    @usecases.Services::make(self.git, self.model, self.embedding, rc.progress),
    self.sleeper[0],
  )
  let result = @usecases.search(services, options, run_token)
  reg.dispose()
  self.run_token[0] = None
  match result {
    Ok(r) => Ok(r)
    Err(e) => Err(UseCase(e))
  }
}

///|
/// Rebuild the BM25 retrieval chunk index + manifest from the current
/// snapshot. Never calls the model and never advances the page-generation
/// publish state (architecture §6.3); zero network. Constrains only
/// `G : GitAccess` (plus progress + cancellation), matching app:usecases@v1.
pub fn[
  G : @spi.GitAccess,
  M,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
] Session::rebuild_index(
  self : Session[G, M, E],
  options : @usecases.IndexOptions,
  rc : RunControl[P, C],
) -> Result[@usecases.IndexReport, SessionError] {
  if self.is_closed() {
    return Err(Closed("session is closed"))
  }
  if rc.cancel.is_cancelled() {
    return Err(UseCase(@usecases.UseCaseError::Cancelled))
  }
  let run_token = @spi.FakeCancellationToken::make()
  self.run_token[0] = Some(run_token)
  let reg = rc.cancel.on_cancel(fn(_ : Unit) { run_token.cancel() })
  let services = @usecases.Services::with_sleeper(
    @usecases.Services::make(self.git, self.model, self.embedding, rc.progress),
    self.sleeper[0],
  )
  let services = services_with_session_cache(self, services)
  let result = @usecases.rebuild_index(services, options, run_token)
  reg.dispose()
  self.run_token[0] = None
  match result {
    Ok(r) => Ok(r)
    Err(e) => Err(UseCase(e))
  }
}

///|
/// Run an incremental update driven by persisted workspace-state provenance
/// (additive task-5). Only pages whose recorded dependency hashes or generation
/// fingerprint changed are regenerated; every other page is carried forward
/// untouched. Manual edits are preserved unless `options.force` is set.
pub fn[
  G : @spi.GitAccess,
  M : @spi.ModelProvider,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
] Session::update_incremental(
  self : Session[G, M, E],
  options : @usecases.IncrementalUpdateOptions,
  rc : RunControl[P, C],
) -> Result[@usecases.IncrementalUpdateReport, SessionError] {
  if self.is_closed() {
    return Err(Closed("session is closed"))
  }
  if rc.cancel.is_cancelled() {
    return Err(UseCase(@usecases.UseCaseError::Cancelled))
  }
  let run_token = @spi.FakeCancellationToken::make()
  self.run_token[0] = Some(run_token)
  let reg = rc.cancel.on_cancel(fn(_ : Unit) { run_token.cancel() })
  let services = @usecases.Services::with_sleeper(
    @usecases.Services::make(self.git, self.model, self.embedding, rc.progress),
    self.sleeper[0],
  )
  let services = services_with_session_cache(self, services)
  let services = services_with_page_worker(self, services)
  let result = @usecases.update_incremental(services, options, run_token)
  reg.dispose()
  self.run_token[0] = None
  match result {
    Ok(r) => Ok(r)
    Err(e) => Err(UseCase(e))
  }
}
