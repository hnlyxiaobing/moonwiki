///|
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
