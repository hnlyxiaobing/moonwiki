///|
/// L0 guard for api:spi@v2 trait openness.
///
/// This file is a black-box test package: it only sees this package's public
/// `.mbti` surface, so every `impl` below is a *cross-package* implementation.
/// Under api:spi@v1 (plain `pub trait`) each of them failed to compile with
/// `[4145] Cannot implement trait ... because it is readonly`; api:spi@v2
/// declares the five SPI traits `pub(open)` so downstream adapters can
/// implement them. These tests lock that property in and keep the fake
/// implementations in the main package untouched.

///|
/// A minimal out-of-package `CancellationToken`.
struct LocalToken {
  state : Array[Bool]
  cancel_calls : Array[Int32]
}

///|
impl @spi.CancellationToken for LocalToken with fn is_cancelled(
  self : LocalToken,
) -> Bool {
  self.state[0]
}

///|
impl @spi.CancellationToken for LocalToken with fn on_cancel(
  self : LocalToken,
  callback : (Unit) -> Unit,
) -> @spi.CancelRegistration {
  ignore(self)
  ignore(callback)
  @spi.CancelRegistration::make(fn(_ : Unit) { () })
}

///|
impl @spi.CancellationToken for LocalToken with fn cancel(self : LocalToken) -> Unit {
  if self.state[0] {
    return
  }
  self.state[0] = true
  self.cancel_calls[0] = self.cancel_calls[0] + 1
}

///|
/// A minimal out-of-package `ProgressSink`.
struct LocalSink {
  seen : Array[String]
}

///|
impl @spi.ProgressSink for LocalSink with fn emit(
  self : LocalSink,
  event : @spi.RunEvent,
) -> Result[Unit, @spi.SpiError] {
  self.seen.push(event.kind())
  Ok(())
}

///|
/// A minimal out-of-package `ModelProvider`.
struct LocalModel {
  caps : @spi.ModelCapabilities
}

///|
impl @spi.ModelProvider for LocalModel with fn capabilities(self : LocalModel) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for LocalModel with fn[T : @spi.CancellationToken] complete(
  self : LocalModel,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  ignore(self)
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  match @spi.Usage::make(1, 2, 3) {
    Ok(usage) =>
      Ok(
        @spi.ModelResponse::make(
          "echo:" + request.request_id(),
          @spi.FinishReason::Stop,
          usage,
          false,
        ),
      )
    Err(e) => Err(e)
  }
}

///|
/// A minimal out-of-package `EmbeddingProvider`.
struct LocalEmbedding {
  caps : @spi.EmbeddingCapabilities
}

///|
impl @spi.EmbeddingProvider for LocalEmbedding with fn capabilities(
  self : LocalEmbedding,
) -> @spi.EmbeddingCapabilities {
  self.caps
}

///|
impl @spi.EmbeddingProvider for LocalEmbedding with fn[
  T : @spi.CancellationToken,
] embed(self : LocalEmbedding, batch : @spi.EmbeddingBatch, cancel : T) -> Result[
  @spi.EmbeddingResponse,
  @spi.SpiError,
] {
  ignore(self)
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  match @spi.Usage::make(1, 0, 1) {
    Ok(usage) =>
      @spi.EmbeddingResponse::make(
        batch.request_id(),
        batch.model(),
        [],
        usage,
        false,
      )
    Err(e) => Err(e)
  }
}

///|
/// A minimal out-of-package `GitAccess`.
struct LocalGit {
  snapshot_id : String
}

///|
impl @spi.GitAccess for LocalGit with fn[T : @spi.CancellationToken] prepare(
  self : LocalGit,
  source : @spi.Source,
  policy : @spi.InventoryPolicy,
  cancel : T,
) -> Result[@spi.SnapshotHandle, @spi.SpiError] {
  ignore(source)
  ignore(policy)
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  @spi.SnapshotHandle::make(self.snapshot_id)
}

///|
impl @spi.GitAccess for LocalGit with fn manifest(
  self : LocalGit,
  snapshot : @spi.SnapshotHandle,
) -> Result[@spi.ManifestStream, @spi.SpiError] {
  ignore(self)
  ignore(snapshot)
  Ok(
    @spi.ManifestStream::make(fn(
      _limit : Int32,
    ) -> Result[Array[@spi.FileMetadata], @spi.SpiError] {
      Ok([])
    }),
  )
}

///|
impl @spi.GitAccess for LocalGit with fn read(
  self : LocalGit,
  snapshot : @spi.SnapshotHandle,
  path : String,
  byte_limit : Int32,
) -> Result[@spi.ReadOutput, @spi.SpiError] {
  ignore(self)
  ignore(snapshot)
  ignore(path)
  ignore(byte_limit)
  Ok(@spi.ReadOutput::make([], false))
}

///|
impl @spi.GitAccess for LocalGit with fn compare(
  self : LocalGit,
  previous : @spi.SnapshotHandle,
  current : @spi.SnapshotHandle,
) -> Result[@spi.ChangeCandidates?, @spi.SpiError] {
  ignore(self)
  ignore(previous)
  ignore(current)
  Ok(None)
}

///|
impl @spi.GitAccess for LocalGit with fn churn(
  self : LocalGit,
  snapshot : @spi.SnapshotHandle,
  window : String,
) -> Result[@spi.ChurnData?, @spi.SpiError] {
  ignore(self)
  ignore(snapshot)
  ignore(window)
  Ok(None)
}

// ---------------------------------------------------------------------------
// Trait-bound helpers: `impl` is not promoted to an inherent method, so every
// call goes through the public trait bound (`@spi.<Trait>::<method>`).
// ---------------------------------------------------------------------------

///|
fn[T : @spi.CancellationToken] token_is_cancelled(token : T) -> Bool {
  token.is_cancelled()
}

///|
fn[T : @spi.CancellationToken] token_cancel(token : T) -> Unit {
  token.cancel()
}

///|
fn[S : @spi.ProgressSink] sink_emit(
  sink : S,
  event : @spi.RunEvent,
) -> Result[Unit, @spi.SpiError] {
  sink.emit(event)
}

///|
fn[M : @spi.ModelProvider] model_capabilities(
  provider : M,
) -> @spi.ModelCapabilities {
  provider.capabilities()
}

///|
fn[M : @spi.ModelProvider, T : @spi.CancellationToken] model_complete(
  provider : M,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  provider.complete(request, cancel)
}

///|
fn[E : @spi.EmbeddingProvider] embedding_capabilities(
  provider : E,
) -> @spi.EmbeddingCapabilities {
  provider.capabilities()
}

///|
fn[E : @spi.EmbeddingProvider, T : @spi.CancellationToken] embedding_embed(
  provider : E,
  batch : @spi.EmbeddingBatch,
  cancel : T,
) -> Result[@spi.EmbeddingResponse, @spi.SpiError] {
  provider.embed(batch, cancel)
}

///|
fn[G : @spi.GitAccess, T : @spi.CancellationToken] git_prepare(
  provider : G,
  source : @spi.Source,
  policy : @spi.InventoryPolicy,
  cancel : T,
) -> Result[@spi.SnapshotHandle, @spi.SpiError] {
  provider.prepare(source, policy, cancel)
}

///|
fn[G : @spi.GitAccess] git_manifest(
  provider : G,
  snapshot : @spi.SnapshotHandle,
) -> Result[@spi.ManifestStream, @spi.SpiError] {
  provider.manifest(snapshot)
}

///|
fn[G : @spi.GitAccess] git_read(
  provider : G,
  snapshot : @spi.SnapshotHandle,
  path : String,
  byte_limit : Int32,
) -> Result[@spi.ReadOutput, @spi.SpiError] {
  provider.read(snapshot, path, byte_limit)
}

///|
fn[G : @spi.GitAccess] git_compare(
  provider : G,
  previous : @spi.SnapshotHandle,
  current : @spi.SnapshotHandle,
) -> Result[@spi.ChangeCandidates?, @spi.SpiError] {
  provider.compare(previous, current)
}

///|
fn[G : @spi.GitAccess] git_churn(
  provider : G,
  snapshot : @spi.SnapshotHandle,
  window : String,
) -> Result[@spi.ChurnData?, @spi.SpiError] {
  provider.churn(snapshot, window)
}

// ---------------------------------------------------------------------------
// L0 cases
// ---------------------------------------------------------------------------

///|
test "api:spi@v2 CancellationToken is implementable out of package" {
  let token = LocalToken::{ state: [false], cancel_calls: [0], }
  assert_false(token_is_cancelled(token))
  token_cancel(token)
  assert_true(token_is_cancelled(token))
  token_cancel(token)
  assert_true(token.cancel_calls[0] == 1)
}

///|
test "api:spi@v2 ProgressSink is implementable out of package" {
  let sink = LocalSink::{ seen: [], }
  let event = match
    @spi.RunEvent::make(
      "stage",
      "run-1",
      0,
      @spi.RunEventPayload::Stage("scan"),
      None,
    ) {
    Ok(e) => e
    Err(e) => abort("fixture event: " + e.message())
  }
  match sink_emit(sink, event) {
    Ok(_) => ()
    Err(e) => abort("fixture emit: " + e.message())
  }
  assert_true(sink.seen.length() == 1)
  assert_true(sink.seen[0] == "stage")
}

///|
test "api:spi@v2 ModelProvider is implementable out of package" {
  let provider = LocalModel::{
    caps: @spi.ModelCapabilities::{
      max_input_tokens: 8,
      max_output_tokens: 4,
      context_window: 16,
      supports_tools: false,
      supports_structured_output: false,
    },
  }
  let message = match @spi.Message::make(@spi.MessageRole::User, "hi", None) {
    Ok(m) => m
    Err(e) => abort("fixture message: " + e.message())
  }
  let request = match
    @spi.ModelRequest::make("r1", "m", None, None, None, None, None, [message]) {
    Ok(r) => r
    Err(e) => abort("fixture request: " + e.message())
  }
  let token = LocalToken::{ state: [false], cancel_calls: [0], }
  match model_complete(provider, request, token) {
    Ok(response) => assert_true(response.text() == "echo:r1")
    Err(e) => abort("fixture complete: " + e.message())
  }
  assert_true(model_capabilities(provider).max_output_tokens == 4)
}

///|
test "api:spi@v2 EmbeddingProvider is implementable out of package" {
  let provider = LocalEmbedding::{
    caps: @spi.EmbeddingCapabilities::{
      max_batch_size: 1,
      max_dimensions: 2,
      supports_normalization: false,
    },
  }
  let item = match @spi.EmbeddingItem::make("text") {
    Ok(i) => i
    Err(e) => abort("fixture item: " + e.message())
  }
  let batch = match @spi.EmbeddingBatch::make("b1", "e", None, None, [item]) {
    Ok(b) => b
    Err(e) => abort("fixture batch: " + e.message())
  }
  let token = LocalToken::{ state: [false], cancel_calls: [0], }
  match embedding_embed(provider, batch, token) {
    Ok(response) =>
      assert_true(
        response.request_id() == "b1" && response.vectors().length() == 0,
      )
    Err(e) => abort("fixture embed: " + e.message())
  }
  assert_true(embedding_capabilities(provider).max_dimensions == 2)
}

///|
test "api:spi@v2 GitAccess is implementable out of package" {
  let provider = LocalGit::{ snapshot_id: "snap-1", }
  let source = match @spi.Source::make_local("repo", "") {
    Ok(s) => s
    Err(e) => abort("fixture source: " + e.message())
  }
  let policy = match @spi.InventoryPolicy::make([], [], 1, 1) {
    Ok(p) => p
    Err(e) => abort("fixture policy: " + e.message())
  }
  let token = LocalToken::{ state: [false], cancel_calls: [0], }
  let snapshot = match git_prepare(provider, source, policy, token) {
    Ok(h) => h
    Err(e) => abort("fixture prepare: " + e.message())
  }
  assert_true(snapshot.snapshot_id() == "snap-1")
  match git_manifest(provider, snapshot) {
    Ok(stream) =>
      match stream.next_batch(1) {
        Ok(batch) => assert_true(batch.length() == 0)
        Err(e) => abort("fixture manifest: " + e.message())
      }
    Err(e) => abort("fixture manifest: " + e.message())
  }
  match git_read(provider, snapshot, "a.mbt", 4) {
    Ok(out) => assert_true(out.byte_length() == 0)
    Err(e) => abort("fixture read: " + e.message())
  }
  match git_compare(provider, snapshot, snapshot) {
    Ok(Some(_)) => abort("fixture compare: expected None")
    Ok(None) => ()
    Err(e) => abort("fixture compare: " + e.message())
  }
  match git_churn(provider, snapshot, "1d") {
    Ok(Some(_)) => abort("fixture churn: expected None")
    Ok(None) => ()
    Err(e) => abort("fixture churn: " + e.message())
  }
}
