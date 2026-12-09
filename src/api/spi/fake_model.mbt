///|
/// Offline `ModelProvider` test doubles (architecture §5.4 / L0 offline). No
/// real model API is ever called; responses come from an in-memory script.
///
/// `RecordingModelProvider` returns a queued script of responses one per call
/// and records every request it receives; an exhausted script is an explicit
/// `ScriptExhausted` error, never a fabricated empty success.
/// `ReplayModelProvider` matches an incoming request by `request_id` first,
/// then by the normalized `fingerprint()`, returning the stored response exactly
/// once; a miss is `ReplayMiss` and a second play of the same entry is
/// `ReplayConsumed`. Both check the cancellation token before doing any work.
///
/// As with `FakeGitAccess`, each operation is an inherent `pub fn` (direct
/// callable from external tests) plus a delegating `pub impl ModelProvider`.

// ---------------------------------------------------------------------------
// RecordingModelProvider
// ---------------------------------------------------------------------------

///|
/// A scripted, recording `ModelProvider`.
pub struct RecordingModelProvider {
  caps : ModelCapabilities
  scripted : Array[ModelResponse]
  cursor : Array[Int32]
  recorded : Array[ModelRequest]
}

///|
/// Build a provider with declared capabilities and a script of responses.
pub fn RecordingModelProvider::make(
  caps : ModelCapabilities,
  scripted : Array[ModelResponse],
) -> RecordingModelProvider {
  RecordingModelProvider::{ caps, scripted, cursor: [0], recorded: [], }
}

///|
/// Number of requests recorded so far (all calls, including cancelled/exhausted).
pub fn RecordingModelProvider::recorded_count(
  self : RecordingModelProvider,
) -> Int32 {
  self.recorded.length()
}

///|
/// Read-only view of recorded requests, in call order.
pub fn RecordingModelProvider::recorded_requests(
  self : RecordingModelProvider,
) -> ArrayView[ModelRequest] {
  self.recorded.clamped_view()
}

///|
/// Number of scripted responses not yet returned.
pub fn RecordingModelProvider::scripted_remaining(
  self : RecordingModelProvider,
) -> Int32 {
  let remaining = self.scripted.length() - self.cursor[0]
  if remaining < 0 {
    0
  } else {
    remaining
  }
}

///|
pub fn RecordingModelProvider::capabilities(
  self : RecordingModelProvider,
) -> ModelCapabilities {
  self.caps
}

///|
pub impl ModelProvider for RecordingModelProvider with fn capabilities(
  self : RecordingModelProvider,
) -> ModelCapabilities {
  RecordingModelProvider::capabilities(self)
}

///|
pub fn[T : CancellationToken] RecordingModelProvider::complete(
  self : RecordingModelProvider,
  request : ModelRequest,
  cancel : T,
) -> Result[ModelResponse, SpiError] {
  if cancel.is_cancelled() {
    return Err(Cancelled)
  }
  self.recorded.push(request)
  if self.cursor[0] >= self.scripted.length() {
    return Err(ScriptExhausted("no scripted model response remaining"))
  }
  let response = self.scripted[self.cursor[0]]
  self.cursor[0] = self.cursor[0] + 1
  Ok(response)
}

///|
pub impl ModelProvider for RecordingModelProvider with fn[T : CancellationToken] complete(
  self : RecordingModelProvider,
  request : ModelRequest,
  cancel : T,
) -> Result[ModelResponse, SpiError] {
  RecordingModelProvider::complete(self, request, cancel)
}

// ---------------------------------------------------------------------------
// ReplayModelProvider
// ---------------------------------------------------------------------------

///|
/// A request-keyed replay `ModelProvider`.
pub struct ReplayModelProvider {
  caps : ModelCapabilities
  keys : Array[String]
  responses : Array[ModelResponse]
  consumed : Array[Bool]
}

///|
/// Build an empty replay with declared capabilities.
pub fn ReplayModelProvider::make(
  caps : ModelCapabilities,
) -> ReplayModelProvider {
  ReplayModelProvider::{ caps, keys: [], responses: [], consumed: [], }
}

///|
/// Register a response under `key` (typically a `request_id` or a
/// `ModelRequest::fingerprint()`). Adding under an already-present key appends a
/// second entry; the first match wins on replay.
pub fn ReplayModelProvider::add(
  self : ReplayModelProvider,
  key : String,
  response : ModelResponse,
) -> Unit {
  self.keys.push(key)
  self.responses.push(response)
  self.consumed.push(false)
}

///|
/// Number of registered entries.
pub fn ReplayModelProvider::entry_count(self : ReplayModelProvider) -> Int32 {
  self.keys.length()
}

///|
pub fn ReplayModelProvider::capabilities(
  self : ReplayModelProvider,
) -> ModelCapabilities {
  self.caps
}

///|
pub impl ModelProvider for ReplayModelProvider with fn capabilities(
  self : ReplayModelProvider,
) -> ModelCapabilities {
  ReplayModelProvider::capabilities(self)
}

///|
pub fn[T : CancellationToken] ReplayModelProvider::complete(
  self : ReplayModelProvider,
  request : ModelRequest,
  cancel : T,
) -> Result[ModelResponse, SpiError] {
  if cancel.is_cancelled() {
    return Err(Cancelled)
  }
  let mut idx = find_index(self, request.request_id())
  if idx < 0 {
    idx = find_index(self, request.fingerprint())
  }
  if idx < 0 {
    return Err(ReplayMiss(request.request_id()))
  }
  if self.consumed[idx] {
    return Err(ReplayConsumed(request.request_id()))
  }
  self.consumed[idx] = true
  Ok(self.responses[idx])
}

///|
pub impl ModelProvider for ReplayModelProvider with fn[T : CancellationToken] complete(
  self : ReplayModelProvider,
  request : ModelRequest,
  cancel : T,
) -> Result[ModelResponse, SpiError] {
  ReplayModelProvider::complete(self, request, cancel)
}

///|
fn find_index(self : ReplayModelProvider, key : String) -> Int32 {
  let mut i = 0
  while i < self.keys.length() {
    if self.keys[i] == key {
      return i
    }
    i = i + 1
  }
  -1
}
