// Blackbox L0 tests for the api:spi public DTO surface and contract
// validations (contract: api:spi@v1). No IO, deterministic, offline.

///|
/// Unwrap a `Result` or fail the test with the error's message. Shared by every
/// test file in this package (same package namespace).
fn[T] must(r : Result[T, @spi.SpiError], ctx : String) -> T {
  match r {
    Ok(v) => v
    Err(e) => abort(ctx + " => " + e.message())
  }
}

///|
fn make_msg(content : String) -> @spi.Message {
  must(@spi.Message::make(User, content, None), "message")
}

///|
fn make_model_req(id : String) -> @spi.ModelRequest {
  must(
    @spi.ModelRequest::make(id, "model-x", None, None, None, None, None, [
      make_msg("hi"),
    ]),
    "model request",
  )
}

///|
fn make_model_resp(text : String) -> @spi.ModelResponse {
  let usage = must(@spi.Usage::make(2, 1, 3), "usage")
  @spi.ModelResponse::make(text, Stop, usage, false)
}

///|
fn make_model_caps() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 1000,
    max_output_tokens: 500,
    context_window: 1500,
    supports_tools: true,
    supports_structured_output: false,
  }
}

///|
fn make_embedding_caps() -> @spi.EmbeddingCapabilities {
  @spi.EmbeddingCapabilities::{
    max_batch_size: 64,
    max_dimensions: 1024,
    supports_normalization: true,
  }
}

///|
fn make_policy() -> @spi.InventoryPolicy {
  must(@spi.InventoryPolicy::make([], [], 100, 1_000_000), "policy")
}

///|
fn make_token() -> @spi.FakeCancellationToken {
  @spi.FakeCancellationToken::make()
}

///|
fn make_git_source() -> @spi.Source {
  must(
    @spi.Source::make_git("https://github.com/x/y.git", None, None, None, ""),
    "git source",
  )
}

///|
fn make_local_source() -> @spi.Source {
  must(@spi.Source::make_local("/tmp/repo", ""), "local source")
}

// ---------------------------------------------------------------------------
// Source
// ---------------------------------------------------------------------------

///|
test "Source rejects empty url" {
  match @spi.Source::make_git("", None, None, None, "") {
    Err(InvalidSource(_)) => assert_true(true, msg="empty url rejected")
    _ => assert_true(false, msg="expected InvalidSource")
  }
}

///|
test "Source rejects userinfo in url authority" {
  match
    @spi.Source::make_git("https://user:secret@host/x", None, None, None, "") {
    Err(InvalidSource(m)) =>
      assert_true(m.contains("userinfo"), msg="mentions userinfo")
    _ => assert_true(false, msg="expected InvalidSource")
  }
}

///|
test "Source rejects scheme-less userinfo before the host" {
  // For scheme-less urls the authority runs to the first '/' (or '?'/'#');
  // a ':' before the host stays inside the authority, so any '@' before the
  // path is userinfo and must be rejected.
  match @spi.Source::make_git("user@host/repo", None, None, None, "") {
    Err(InvalidSource(_)) =>
      assert_true(true, msg="scheme-less userinfo rejected")
    _ => assert_true(false, msg="expected InvalidSource")
  }
}

///|
test "Source rejects scheme-less userinfo with a colon before the at sign" {
  // `user:secret@host/repo`: the colon precedes '@' but both lie before the
  // first '/', so the authority still contains '@' and must be rejected.
  match @spi.Source::make_git("user:secret@host/repo", None, None, None, "") {
    Err(InvalidSource(m)) =>
      assert_true(m.contains("userinfo"), msg="mentions userinfo")
    _ => assert_true(false, msg="expected InvalidSource")
  }
}

///|
test "Source accepts a scheme-less url without userinfo" {
  // Regression guard: fixing the colon-in-authority scan must not over-reject
  // legitimate scheme-less host/path urls.
  let s = must(
    @spi.Source::make_git("github.com/x/y.git", None, None, None, ""),
    "scheme-less source",
  )
  assert_true(s.is_remote(), msg="is remote")
  assert_true(s.url() == Some("github.com/x/y.git"), msg="url preserved")
}

///|
test "Source valid git url builds a remote source" {
  let s = make_git_source()
  assert_true(s.is_remote(), msg="is_remote")
  assert_true(!s.is_local(), msg="not local")
  assert_true(s.url() == Some("https://github.com/x/y.git"), msg="url")
}

///|
test "Source rejects empty local path" {
  match @spi.Source::make_local("", "") {
    Err(InvalidSource(_)) => assert_true(true, msg="empty path rejected")
    _ => assert_true(false, msg="expected InvalidSource")
  }
}

///|
test "Source valid local path builds a local source" {
  let s = make_local_source()
  assert_true(s.is_local(), msg="is_local")
  assert_true(!s.is_remote(), msg="not remote")
}

///|
test "Source rejects invalid subdir via core/model RepoPath" {
  match
    @spi.Source::make_git(
      "https://github.com/x/y.git",
      None,
      None,
      None,
      "/abs",
    ) {
    Err(InvalidSource(_)) => assert_true(true, msg="absolute subdir rejected")
    _ => assert_true(false, msg="expected InvalidSource")
  }
  match
    @spi.Source::make_git(
      "https://github.com/x/y.git",
      None,
      None,
      None,
      "a/../b",
    ) {
    Err(InvalidSource(_)) => assert_true(true, msg="dotdot subdir rejected")
    _ => assert_true(false, msg="expected InvalidSource")
  }
}

///|
test "Source accepts a valid subdir" {
  let s = must(
    @spi.Source::make_git("https://github.com/x/y.git", None, None, None, "pkg"),
    "subdir",
  )
  assert_true(s.subdir() == "pkg", msg="subdir stored")
}

// ---------------------------------------------------------------------------
// InventoryPolicy / SnapshotHandle / RunEvent / Message / Usage
// ---------------------------------------------------------------------------

///|
test "InventoryPolicy rejects negative caps" {
  match @spi.InventoryPolicy::make([], [], -1, 100) {
    Err(InvalidPolicy(_)) => assert_true(true, msg="negative max_files")
    _ => assert_true(false, msg="expected InvalidPolicy")
  }
  match @spi.InventoryPolicy::make([], [], 1, -1) {
    Err(InvalidPolicy(_)) => assert_true(true, msg="negative max_bytes")
    _ => assert_true(false, msg="expected InvalidPolicy")
  }
}

///|
test "InventoryPolicy accessors and deterministic policy_hash" {
  let p = make_policy()
  assert_true(p.max_files() == 100, msg="max_files")
  assert_true(p.max_bytes() == 1_000_000, msg="max_bytes")
  let p2 = must(@spi.InventoryPolicy::make([], [], 100, 1_000_000), "policy2")
  assert_true(p.policy_hash() == p2.policy_hash(), msg="deterministic hash")
}

///|
test "SnapshotHandle rejects empty id" {
  match @spi.SnapshotHandle::make("") {
    Err(InvalidArgument(_)) => assert_true(true, msg="empty id rejected")
    _ => assert_true(false, msg="expected InvalidArgument")
  }
  let h = must(@spi.SnapshotHandle::make("s1"), "handle")
  assert_true(h.snapshot_id() == "s1", msg="id stored")
}

///|
test "RunEvent validation" {
  match @spi.RunEvent::make("", "r", 0, Text("x"), None) {
    Err(InvalidArgument(_)) => assert_true(true, msg="empty kind")
    _ => assert_true(false, msg="expected InvalidArgument")
  }
  match @spi.RunEvent::make("k", "", 0, Text("x"), None) {
    Err(InvalidArgument(_)) => assert_true(true, msg="empty run_id")
    _ => assert_true(false, msg="expected InvalidArgument")
  }
  match @spi.RunEvent::make("k", "r", -1, Text("x"), None) {
    Err(InvalidArgument(_)) => assert_true(true, msg="negative sequence")
    _ => assert_true(false, msg="expected InvalidArgument")
  }
  let e = must(@spi.RunEvent::make("k", "r", 3, Text("x"), None), "event")
  assert_true(e.sequence() == 3, msg="sequence stored")
}

///|
test "Message rejects empty content" {
  match @spi.Message::make(User, "", None) {
    Err(InvalidArgument(_)) => assert_true(true, msg="empty content")
    _ => assert_true(false, msg="expected InvalidArgument")
  }
}

///|
test "Usage rejects negative counts" {
  match @spi.Usage::make(-1, 0, 0) {
    Err(InvalidArgument(_)) => assert_true(true, msg="negative input")
    _ => assert_true(false, msg="expected InvalidArgument")
  }
}

///|
test "role and finish reason to_string" {
  assert_true(@spi.MessageRole::User.to_string() == "user", msg="user")
  assert_true(
    @spi.MessageRole::Assistant.to_string() == "assistant",
    msg="assistant",
  )
  assert_true(@spi.FinishReason::Stop.to_string() == "stop", msg="stop")
  assert_true(
    @spi.FinishReason::Other("x").to_string() == "other:x",
    msg="other",
  )
}

// ---------------------------------------------------------------------------
// ModelRequest / ModelResponse
// ---------------------------------------------------------------------------

///|
test "ModelRequest validates request_id / model / messages" {
  match
    @spi.ModelRequest::make("", "m", None, None, None, None, None, [
      make_msg("x"),
    ]) {
    Err(InvalidArgument(_)) => assert_true(true, msg="empty request_id")
    _ => assert_true(false, msg="expected InvalidArgument")
  }
  match
    @spi.ModelRequest::make("r", "", None, None, None, None, None, [
      make_msg("x"),
    ]) {
    Err(InvalidArgument(_)) => assert_true(true, msg="empty model")
    _ => assert_true(false, msg="expected InvalidArgument")
  }
  match @spi.ModelRequest::make("r", "m", None, None, None, None, None, []) {
    Err(InvalidArgument(_)) => assert_true(true, msg="empty messages")
    _ => assert_true(false, msg="expected InvalidArgument")
  }
}

///|
test "ModelRequest rejects out-of-range temperature and negative max_output_tokens" {
  match
    @spi.ModelRequest::make("r", "m", None, None, None, Some(3.0), None, [
      make_msg("x"),
    ]) {
    Err(InvalidArgument(_)) => assert_true(true, msg="temp > 2")
    _ => assert_true(false, msg="expected InvalidArgument")
  }
  match
    @spi.ModelRequest::make("r", "m", None, None, None, None, Some(-1), [
      make_msg("x"),
    ]) {
    Err(InvalidArgument(_)) => assert_true(true, msg="negative max_output")
    _ => assert_true(false, msg="expected InvalidArgument")
  }
}

///|
test "ModelRequest fingerprint excludes request_id but includes messages" {
  let r1 = make_model_req("a")
  let r2 = make_model_req("b")
  assert_true(
    r1.fingerprint() == r2.fingerprint(),
    msg="same fp despite request_id",
  )
  let r3 = must(
    @spi.ModelRequest::make("c", "model-x", None, None, None, None, None, [
      make_msg("bye"),
    ]),
    "req3",
  )
  assert_true(r1.fingerprint() != r3.fingerprint(), msg="diff fp on content")
}

///|
test "ModelResponse carries usage and finish reason" {
  let resp = make_model_resp("hi")
  assert_true(resp.text() == "hi", msg="text")
  assert_true(resp.finish_reason() == Stop, msg="finish")
  assert_true(resp.usage().total_tokens() == 3, msg="usage present")
  assert_true(!resp.usage_estimated(), msg="not estimated")
}

// ---------------------------------------------------------------------------
// Embedding DTOs
// ---------------------------------------------------------------------------

///|
test "EmbeddingItem trims and rejects empty" {
  let item = must(@spi.EmbeddingItem::make("  hi  "), "item")
  assert_true(item.content() == "hi", msg="trimmed")
  match @spi.EmbeddingItem::make("   ") {
    Err(InvalidArgument(_)) => assert_true(true, msg="whitespace rejected")
    _ => assert_true(false, msg="expected InvalidArgument")
  }
}

///|
test "EmbeddingBatch validates ids and dimensions" {
  match @spi.EmbeddingBatch::make("", "m", None, None, []) {
    Err(InvalidArgument(_)) => assert_true(true, msg="empty request_id")
    _ => assert_true(false, msg="expected InvalidArgument")
  }
  match @spi.EmbeddingBatch::make("r", "m", None, Some(0), []) {
    Err(InvalidArgument(_)) => assert_true(true, msg="dimensions < 1")
    _ => assert_true(false, msg="expected InvalidArgument")
  }
  let b = must(@spi.EmbeddingBatch::make("r", "m", None, Some(8), []), "batch")
  assert_true(b.item_count() == 0, msg="empty batch allowed at construction")
}

///|
test "EmbeddingBatch fingerprint is deterministic and content-sensitive" {
  let b1 = must(
    @spi.EmbeddingBatch::make("r", "m", None, Some(8), [
      must(@spi.EmbeddingItem::make("a"), "i"),
    ]),
    "b1",
  )
  let b2 = must(
    @spi.EmbeddingBatch::make("r2", "m", None, Some(8), [
      must(@spi.EmbeddingItem::make("a"), "i"),
    ]),
    "b2",
  )
  assert_true(b1.fingerprint() == b2.fingerprint(), msg="request_id excluded")
  let b3 = must(
    @spi.EmbeddingBatch::make("r", "m", None, Some(8), [
      must(@spi.EmbeddingItem::make("b"), "i"),
    ]),
    "b3",
  )
  assert_true(b1.fingerprint() != b3.fingerprint(), msg="content changes fp")
}

///|
test "EmbeddingVector rejects dimension mismatch" {
  match @spi.EmbeddingVector::make([1.0, 2.0], Some(3)) {
    Err(DimensionMismatch(_)) => assert_true(true, msg="mismatch rejected")
    _ => assert_true(false, msg="expected DimensionMismatch")
  }
  let v = must(@spi.EmbeddingVector::make([1.0, 2.0], Some(2)), "vector")
  assert_true(v.dimension() == Some(2), msg="dimension stored")
}

///|
test "EmbeddingResponse rejects inconsistent known dimensions and empty ids" {
  let v1 = must(@spi.EmbeddingVector::make([1.0, 2.0], Some(2)), "v1")
  let v2 = must(@spi.EmbeddingVector::make([1.0, 2.0, 3.0], Some(3)), "v2")
  match
    @spi.EmbeddingResponse::make(
      "r",
      "m",
      [v1, v2],
      must(@spi.Usage::make(1, 0, 1), "u"),
      false,
    ) {
    Err(DimensionMismatch(_)) =>
      assert_true(true, msg="inconsistent dims rejected")
    _ => assert_true(false, msg="expected DimensionMismatch")
  }
  match
    @spi.EmbeddingResponse::make(
      "",
      "m",
      [],
      must(@spi.Usage::make(0, 0, 0), "u"),
      false,
    ) {
    Err(InvalidArgument(_)) => assert_true(true, msg="empty request_id")
    _ => assert_true(false, msg="expected InvalidArgument")
  }
}

// ---------------------------------------------------------------------------
// SpiError message coverage + ManifestStream negative limit
// ---------------------------------------------------------------------------

///|
test "SpiError::message covers every variant with a non-empty string" {
  let cases : Array[@spi.SpiError] = [
    Cancelled,
    InvalidSource("s"),
    InvalidPolicy("p"),
    InvalidArgument("a"),
    PathNotFound("p"),
    SnapshotNotFound("h"),
    Provider("e"),
    ReplayMiss("k"),
    ReplayConsumed("k"),
    ScriptExhausted("s"),
    DimensionMismatch("d"),
    EmptyBatch,
    Sink("s"),
  ]
  let mut i = 0
  while i < cases.length() {
    assert_true(cases[i].message().length() > 0, msg="non-empty message")
    i = i + 1
  }
}

///|
test "ManifestStream rejects negative batch limit" {
  let stream = @spi.ManifestStream::make(fn(_ : Int32) { Ok([]) })
  match stream.next_batch(-1) {
    Err(InvalidArgument(_)) => assert_true(true, msg="negative limit rejected")
    _ => assert_true(false, msg="expected InvalidArgument")
  }
}

///|
test "ManifestStream empty batch signals exhaustion" {
  let stream = @spi.ManifestStream::make(fn(_ : Int32) { Ok([]) })
  match stream.next_batch(5) {
    Ok(batch) => assert_true(batch.length() == 0, msg="empty = exhausted")
    _ => assert_true(false, msg="expected Ok empty")
  }
}
