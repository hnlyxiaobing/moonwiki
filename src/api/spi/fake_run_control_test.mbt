// Blackbox L0 tests for FakeCancellationToken and RecordingProgressSink
// (contract: api:spi@v1 §4.3 / §5.5 / §8.1). Offline.

///|
test "token starts uncancelled and cancel flips state" {
  let t = @spi.FakeCancellationToken::make()
  assert_true(!t.is_cancelled(), msg="not cancelled")
  t.cancel()
  assert_true(t.is_cancelled(), msg="cancelled after cancel")
}

///|
test "cancel is idempotent: callbacks fire only once" {
  let t = @spi.FakeCancellationToken::make()
  let fires : Array[Int32] = [0]
  let _ = t.on_cancel(fn(_ : Unit) { fires[0] = fires[0] + 1 })
  t.cancel()
  t.cancel()
  assert_true(fires[0] == 1, msg="fired exactly once")
}

///|
test "registered_count tracks on_cancel registrations" {
  let t = @spi.FakeCancellationToken::make()
  assert_true(t.registered_count() == 0, msg="none initially")
  let _ = t.on_cancel(fn(_ : Unit) { () })
  let _ = t.on_cancel(fn(_ : Unit) { () })
  assert_true(t.registered_count() == 2, msg="two registered")
}

///|
test "disposed callbacks do not fire on later cancel" {
  let t = @spi.FakeCancellationToken::make()
  let fires : Array[Int32] = [0]
  let reg = t.on_cancel(fn(_ : Unit) { fires[0] = fires[0] + 1 })
  reg.dispose()
  reg.dispose() // idempotent: second dispose is a no-op
  t.cancel()
  assert_true(fires[0] == 0, msg="disposed callback never fired")
}

///|
test "undisposed callback fires, disposed sibling does not" {
  let t = @spi.FakeCancellationToken::make()
  let a : Array[Int32] = [0]
  let b : Array[Int32] = [0]
  let _ = t.on_cancel(fn(_ : Unit) { a[0] = a[0] + 1 })
  let reg_b = t.on_cancel(fn(_ : Unit) { b[0] = b[0] + 1 })
  reg_b.dispose()
  t.cancel()
  assert_true(a[0] == 1, msg="a fired")
  assert_true(b[0] == 0, msg="b did not fire")
}

///|
test "sink records events in order" {
  let sink = @spi.RecordingProgressSink::make()
  let e0 = must(@spi.RunEvent::make("a", "r", 0, Text("x"), None), "e0")
  let e1 = must(@spi.RunEvent::make("b", "r", 1, Text("y"), None), "e1")
  match sink.emit(e0) {
    Ok(_) => assert_true(true, msg="emit0 ok")
    _ => assert_true(false, msg="emit0 failed")
  }
  match sink.emit(e1) {
    Ok(_) => assert_true(true, msg="emit1 ok")
    _ => assert_true(false, msg="emit1 failed")
  }
  assert_true(sink.event_count() == 2, msg="count")
  match sink.event_at(0) {
    Some(e) => assert_true(e.kind() == "a", msg="first kind")
    None => assert_true(false, msg="missing event 0")
  }
  match sink.event_at(5) {
    None => assert_true(true, msg="out of range is None")
    Some(_) => assert_true(false, msg="expected None")
  }
}

///|
test "sink with_failure propagates Err(Sink) and still records the event" {
  let sink = @spi.RecordingProgressSink::with_failure(1)
  let e0 = must(@spi.RunEvent::make("a", "r", 0, Text("x"), None), "e0")
  let e1 = must(@spi.RunEvent::make("b", "r", 1, Text("y"), None), "e1")
  let e2 = must(@spi.RunEvent::make("c", "r", 2, Text("z"), None), "e2")
  match sink.emit(e0) {
    Ok(_) => assert_true(true, msg="emit0 ok")
    _ => assert_true(false, msg="emit0 should succeed")
  }
  match sink.emit(e1) {
    Err(Sink(_)) => assert_true(true, msg="emit1 injected failure")
    _ => assert_true(false, msg="emit1 should fail")
  }
  match sink.emit(e2) {
    Ok(_) => assert_true(true, msg="emit2 ok after failure")
    _ => assert_true(false, msg="emit2 should succeed")
  }
  assert_true(sink.event_count() == 3, msg="all three recorded despite failure")
}
