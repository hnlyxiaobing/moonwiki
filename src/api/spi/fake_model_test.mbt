// Blackbox L0 tests for RecordingModelProvider and ReplayModelProvider
// (contract: api:spi@v1 §5.4). Offline; no real model API called.

///|
test "model provider reports configured capabilities" {
  let p = @spi.RecordingModelProvider::make(make_model_caps(), [])
  assert_true(p.capabilities().context_window == 1500, msg="caps")
}

///|
test "recording provider drains the script and records every call" {
  let p = @spi.RecordingModelProvider::make(make_model_caps(), [
    make_model_resp("a"),
    make_model_resp("b"),
  ])
  let token = make_token()
  let r1 = must(p.complete(make_model_req("x"), token), "c1")
  assert_true(r1.text() == "a", msg="first response")
  let r2 = must(p.complete(make_model_req("y"), token), "c2")
  assert_true(r2.text() == "b", msg="second response")
  assert_true(p.recorded_count() == 2, msg="two recorded")
  assert_true(p.scripted_remaining() == 0, msg="none remaining")
  // Exhausted script is an explicit error, not a fabricated empty success.
  match p.complete(make_model_req("z"), token) {
    Err(ScriptExhausted(_)) => assert_true(true, msg="exhausted")
    _ => assert_true(false, msg="expected ScriptExhausted")
  }
  assert_true(p.recorded_count() == 3, msg="exhausted call still recorded")
}

///|
test "cancelled token short-circuits complete and is not recorded" {
  let p = @spi.RecordingModelProvider::make(make_model_caps(), [
    make_model_resp("a"),
  ])
  let token = make_token()
  token.cancel()
  match p.complete(make_model_req("x"), token) {
    Err(Cancelled) => assert_true(true, msg="cancelled")
    _ => assert_true(false, msg="expected Cancelled")
  }
  assert_true(p.recorded_count() == 0, msg="nothing recorded when cancelled")
}

///|
test "replay matches by request_id and plays each entry once" {
  let p = @spi.ReplayModelProvider::make(make_model_caps())
  p.add("req-1", make_model_resp("hello"))
  let token = make_token()
  match p.complete(make_model_req("req-1"), token) {
    Ok(r) => assert_true(r.text() == "hello", msg="matched response")
    _ => assert_true(false, msg="expected Ok")
  }
  match p.complete(make_model_req("req-1"), token) {
    Err(ReplayConsumed(_)) => assert_true(true, msg="second play consumed")
    _ => assert_true(false, msg="expected ReplayConsumed")
  }
  match p.complete(make_model_req("req-unknown"), token) {
    Err(ReplayMiss(k)) =>
      assert_true(k == "req-unknown", msg="miss echoes request_id")
    _ => assert_true(false, msg="expected ReplayMiss")
  }
}

///|
test "replay falls back to normalized fingerprint when request_id differs" {
  let p = @spi.ReplayModelProvider::make(make_model_caps())
  let template = make_model_req("ignored-id")
  p.add(template.fingerprint(), make_model_resp("fp-ok"))
  let token = make_token()
  let other = make_model_req("different-id") // same model + messages => same fingerprint
  match p.complete(other, token) {
    Ok(r) => assert_true(r.text() == "fp-ok", msg="fingerprint match")
    _ => assert_true(false, msg="expected Ok")
  }
  assert_true(p.entry_count() == 1, msg="one entry")
}
