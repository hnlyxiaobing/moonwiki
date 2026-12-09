///|
/// Offline `EmbeddingProvider` test doubles (architecture §5.4 / L0 offline).
/// No real embedding API is called; responses come from an in-memory script.
///
/// Mirrors the model fakes: `RecordingEmbeddingProvider` drains a script and
/// records every batch; `ReplayEmbeddingProvider` matches a batch by
/// `request_id` then `fingerprint()` and plays each entry once. Both reject an
/// empty batch with `EmptyBatch` (the contract requires an explicit error, not
/// a silent empty success) and honour the cancellation token. Vector dimension
/// consistency is enforced by `EmbeddingVector::make` / `EmbeddingResponse::make`
/// when fixtures are built, not re-validated here.
///
/// Each operation is an inherent `pub fn` plus a delegating `pub impl
/// EmbeddingProvider`, so external tests can call `provider.embed(...)` directly
/// and the fake still satisfies the `T : EmbeddingProvider` bound.

// ---------------------------------------------------------------------------
// RecordingEmbeddingProvider
// ---------------------------------------------------------------------------

///|
/// A scripted, recording `EmbeddingProvider`.
pub struct RecordingEmbeddingProvider {
  caps : EmbeddingCapabilities
  scripted : Array[EmbeddingResponse]
  cursor : Array[Int32]
  recorded : Array[EmbeddingBatch]
}

///|
/// Build a provider with declared capabilities and a script of responses.
pub fn RecordingEmbeddingProvider::make(
  caps : EmbeddingCapabilities,
  scripted : Array[EmbeddingResponse],
) -> RecordingEmbeddingProvider {
  RecordingEmbeddingProvider::{ caps, scripted, cursor: [0], recorded: [], }
}

///|
/// Number of batches recorded so far (all calls, including cancelled/empty).
pub fn RecordingEmbeddingProvider::recorded_count(
  self : RecordingEmbeddingProvider,
) -> Int32 {
  self.recorded.length()
}

///|
/// Read-only view of recorded batches, in call order.
pub fn RecordingEmbeddingProvider::recorded_batches(
  self : RecordingEmbeddingProvider,
) -> ArrayView[EmbeddingBatch] {
  self.recorded.clamped_view()
}

///|
/// Number of scripted responses not yet returned.
pub fn RecordingEmbeddingProvider::scripted_remaining(
  self : RecordingEmbeddingProvider,
) -> Int32 {
  let remaining = self.scripted.length() - self.cursor[0]
  if remaining < 0 {
    0
  } else {
    remaining
  }
}

///|
pub fn RecordingEmbeddingProvider::capabilities(
  self : RecordingEmbeddingProvider,
) -> EmbeddingCapabilities {
  self.caps
}

///|
pub impl EmbeddingProvider for RecordingEmbeddingProvider with fn capabilities(
  self : RecordingEmbeddingProvider,
) -> EmbeddingCapabilities {
  RecordingEmbeddingProvider::capabilities(self)
}

///|
pub fn[T : CancellationToken] RecordingEmbeddingProvider::embed(
  self : RecordingEmbeddingProvider,
  batch : EmbeddingBatch,
  cancel : T,
) -> Result[EmbeddingResponse, SpiError] {
  if cancel.is_cancelled() {
    return Err(Cancelled)
  }
  if batch.item_count() == 0 {
    return Err(EmptyBatch)
  }
  self.recorded.push(batch)
  if self.cursor[0] >= self.scripted.length() {
    return Err(ScriptExhausted("no scripted embedding response remaining"))
  }
  let response = self.scripted[self.cursor[0]]
  self.cursor[0] = self.cursor[0] + 1
  Ok(response)
}

///|
pub impl EmbeddingProvider for RecordingEmbeddingProvider with fn[
  T : CancellationToken,
] embed(self : RecordingEmbeddingProvider, batch : EmbeddingBatch, cancel : T) -> Result[
  EmbeddingResponse,
  SpiError,
] {
  RecordingEmbeddingProvider::embed(self, batch, cancel)
}

// ---------------------------------------------------------------------------
// ReplayEmbeddingProvider
// ---------------------------------------------------------------------------

///|
/// A batch-keyed replay `EmbeddingProvider`.
pub struct ReplayEmbeddingProvider {
  caps : EmbeddingCapabilities
  keys : Array[String]
  responses : Array[EmbeddingResponse]
  consumed : Array[Bool]
}

///|
/// Build an empty replay with declared capabilities.
pub fn ReplayEmbeddingProvider::make(
  caps : EmbeddingCapabilities,
) -> ReplayEmbeddingProvider {
  ReplayEmbeddingProvider::{ caps, keys: [], responses: [], consumed: [], }
}

///|
/// Register a response under `key` (typically a `request_id` or an
/// `EmbeddingBatch::fingerprint()`).
pub fn ReplayEmbeddingProvider::add(
  self : ReplayEmbeddingProvider,
  key : String,
  response : EmbeddingResponse,
) -> Unit {
  self.keys.push(key)
  self.responses.push(response)
  self.consumed.push(false)
}

///|
/// Number of registered entries.
pub fn ReplayEmbeddingProvider::entry_count(
  self : ReplayEmbeddingProvider,
) -> Int32 {
  self.keys.length()
}

///|
pub fn ReplayEmbeddingProvider::capabilities(
  self : ReplayEmbeddingProvider,
) -> EmbeddingCapabilities {
  self.caps
}

///|
pub impl EmbeddingProvider for ReplayEmbeddingProvider with fn capabilities(
  self : ReplayEmbeddingProvider,
) -> EmbeddingCapabilities {
  ReplayEmbeddingProvider::capabilities(self)
}

///|
pub fn[T : CancellationToken] ReplayEmbeddingProvider::embed(
  self : ReplayEmbeddingProvider,
  batch : EmbeddingBatch,
  cancel : T,
) -> Result[EmbeddingResponse, SpiError] {
  if cancel.is_cancelled() {
    return Err(Cancelled)
  }
  if batch.item_count() == 0 {
    return Err(EmptyBatch)
  }
  let mut idx = find_embedding_index(self, batch.request_id())
  if idx < 0 {
    idx = find_embedding_index(self, batch.fingerprint())
  }
  if idx < 0 {
    return Err(ReplayMiss(batch.request_id()))
  }
  if self.consumed[idx] {
    return Err(ReplayConsumed(batch.request_id()))
  }
  self.consumed[idx] = true
  Ok(self.responses[idx])
}

///|
pub impl EmbeddingProvider for ReplayEmbeddingProvider with fn[
  T : CancellationToken,
] embed(self : ReplayEmbeddingProvider, batch : EmbeddingBatch, cancel : T) -> Result[
  EmbeddingResponse,
  SpiError,
] {
  ReplayEmbeddingProvider::embed(self, batch, cancel)
}

///|
fn find_embedding_index(self : ReplayEmbeddingProvider, key : String) -> Int32 {
  let mut i = 0
  while i < self.keys.length() {
    if self.keys[i] == key {
      return i
    }
    i = i + 1
  }
  -1
}
