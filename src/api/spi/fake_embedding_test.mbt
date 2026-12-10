// Blackbox L0 tests for RecordingEmbeddingProvider and ReplayEmbeddingProvider
// (contract: api:spi@v1 §5.4). Offline; no real embedding API called.

///|
fn make_emb_item() -> @spi.EmbeddingItem {
  must(@spi.EmbeddingItem::make("hi"), "item")
}

///|
fn make_emb_batch(id : String) -> @spi.EmbeddingBatch {
  must(
    @spi.EmbeddingBatch::make(id, "emb-m", None, Some(8), [make_emb_item()]),
    "batch",
  )
}

///|
fn make_empty_batch() -> @spi.EmbeddingBatch {
  must(@spi.EmbeddingBatch::make("r", "emb-m", None, None, []), "empty batch")
}

///|
fn make_vector(dim : Int32) -> @spi.EmbeddingVector {
  let vals : Array[Double] = []
  let mut i = 0
  while i < dim {
    vals.push(1.0)
    i = i + 1
  }
  must(@spi.EmbeddingVector::make(vals, Some(dim)), "vector")
}

///|
fn make_emb_resp(
  request_id : String,
  vector_count : Int32,
) -> @spi.EmbeddingResponse {
  let vectors : Array[@spi.EmbeddingVector] = []
  let mut i = 0
  while i < vector_count {
    vectors.push(make_vector(8))
    i = i + 1
  }
  must(
    @spi.EmbeddingResponse::make(
      request_id,
      "emb-m",
      vectors,
      must(@spi.Usage::make(1, 0, 1), "usage"),
      false,
    ),
    "response",
  )
}

///|
test "embedding provider reports configured capabilities" {
  let p = @spi.RecordingEmbeddingProvider::make(make_embedding_caps(), [])
  assert_true(p.capabilities().max_batch_size == 64, msg="caps")
}

///|
test "recording provider drains the script and records each non-empty batch" {
  let p = @spi.RecordingEmbeddingProvider::make(make_embedding_caps(), [
    make_emb_resp("a", 1),
    make_emb_resp("b", 1),
  ])
  let token = make_token()
  let r1 = must(p.embed(make_emb_batch("x"), token), "e1")
  assert_true(r1.request_id() == "a", msg="first response")
  let r2 = must(p.embed(make_emb_batch("y"), token), "e2")
  assert_true(r2.request_id() == "b", msg="second response")
  assert_true(p.recorded_count() == 2, msg="two recorded")
  match p.embed(make_emb_batch("z"), token) {
    Err(ScriptExhausted(_)) => assert_true(true, msg="exhausted")
    _ => assert_true(false, msg="expected ScriptExhausted")
  }
}

///|
test "embed rejects an empty batch with EmptyBatch and does not record it" {
  let p = @spi.RecordingEmbeddingProvider::make(make_embedding_caps(), [])
  let token = make_token()
  match p.embed(make_empty_batch(), token) {
    Err(EmptyBatch) => assert_true(true, msg="empty batch rejected")
    _ => assert_true(false, msg="expected EmptyBatch")
  }
  assert_true(p.recorded_count() == 0, msg="empty batch not recorded")
}

///|
test "cancelled token short-circuits embed" {
  let p = @spi.RecordingEmbeddingProvider::make(make_embedding_caps(), [
    make_emb_resp("a", 1),
  ])
  let token = make_token()
  token.cancel()
  match p.embed(make_emb_batch("x"), token) {
    Err(Cancelled) => assert_true(true, msg="cancelled")
    _ => assert_true(false, msg="expected Cancelled")
  }
  assert_true(p.recorded_count() == 0, msg="nothing recorded when cancelled")
}

///|
test "replay matches by request_id and plays each entry once" {
  let p = @spi.ReplayEmbeddingProvider::make(make_embedding_caps())
  p.add("req-1", make_emb_resp("req-1", 1))
  let token = make_token()
  match p.embed(make_emb_batch("req-1"), token) {
    Ok(r) => assert_true(r.request_id() == "req-1", msg="matched")
    _ => assert_true(false, msg="expected Ok")
  }
  match p.embed(make_emb_batch("req-1"), token) {
    Err(ReplayConsumed(_)) => assert_true(true, msg="consumed")
    _ => assert_true(false, msg="expected ReplayConsumed")
  }
  match p.embed(make_emb_batch("nope"), token) {
    Err(ReplayMiss(k)) => assert_true(k == "nope", msg="miss echoes id")
    _ => assert_true(false, msg="expected ReplayMiss")
  }
}

///|
test "replay falls back to fingerprint and rejects empty batch" {
  let p = @spi.ReplayEmbeddingProvider::make(make_embedding_caps())
  let template = make_emb_batch("ignored")
  p.add(template.fingerprint(), make_emb_resp("fp", 1))
  let token = make_token()
  match p.embed(make_emb_batch("other-id"), token) {
    Ok(r) => assert_true(r.request_id() == "fp", msg="fingerprint match")
    _ => assert_true(false, msg="expected Ok")
  }
  match p.embed(make_empty_batch(), token) {
    Err(EmptyBatch) => assert_true(true, msg="replay also rejects empty batch")
    _ => assert_true(false, msg="expected EmptyBatch")
  }
}
