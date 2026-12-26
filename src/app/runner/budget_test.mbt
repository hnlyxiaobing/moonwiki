///|
test "BudgetLedger starts idle with no caps" {
  let caps = @runner.BudgetCaps::unlimited()
  let ledger = @runner.BudgetLedger::make(caps)
  assert_true(ledger.is_idle(), msg="fresh ledger must be idle")
  assert_true(ledger.pending_count() == 0, msg="no reserves yet")
  assert_true(ledger.committed_tokens() == 0, msg="no committed tokens")
  assert_true(ledger.committed_cost_cents() == 0, msg="no committed cost")
}

///|
test "BudgetLedger accepts reserve within caps" {
  let caps = @runner.BudgetCaps::make(100, 50)
  let ledger = @runner.BudgetLedger::make(caps)
  match ledger.reserve("a", 30, 10) {
    Ok(r) => {
      assert_true(r.id() == "a", msg="reserve id")
      assert_true(r.tokens() == 30, msg="tokens")
      assert_true(r.cost_cents() == 10, msg="cost")
    }
    Err(e) => abort("expected Ok reserve, got " + e.message())
  }
  assert_true(ledger.pending_count() == 1, msg="one reserve pending")
  assert_true(ledger.pending_tokens() == 30, msg="pending tokens sum")
  assert_true(ledger.pending_cost_cents() == 10, msg="pending cost sum")
  assert_true(!ledger.is_idle(), msg="not idle while reserve is pending")
}

///|
test "BudgetLedger rejects reserve exceeding token cap" {
  let caps = @runner.BudgetCaps::make(100, 0)
  let ledger = @runner.BudgetLedger::make(caps)
  let _ = ledger.reserve("a", 80, 0)
  match ledger.reserve("b", 30, 0) {
    Ok(_) => abort("expected Err over cap")
    Err(e) => assert_true(e.kind() == "BudgetExceeded", msg="error kind")
  }
}

///|
test "BudgetLedger rejects reserve exceeding cost cap" {
  let caps = @runner.BudgetCaps::make(0, 50)
  let ledger = @runner.BudgetLedger::make(caps)
  let _ = ledger.reserve("a", 0, 30)
  match ledger.reserve("b", 0, 25) {
    Ok(_) => abort("expected Err over cap")
    Err(e) => assert_true(e.kind() == "BudgetExceeded", msg="error kind")
  }
}

///|
test "BudgetLedger rejects duplicate reserve ids" {
  let caps = @runner.BudgetCaps::unlimited()
  let ledger = @runner.BudgetLedger::make(caps)
  let _ = ledger.reserve("dup", 10, 5)
  match ledger.reserve("dup", 1, 1) {
    Ok(_) => abort("expected Err duplicate")
    Err(e) => assert_true(e.kind() == "ReserveNotFound", msg="error kind")
  }
}

///|
test "BudgetLedger rejects negative tokens" {
  let caps = @runner.BudgetCaps::unlimited()
  let ledger = @runner.BudgetLedger::make(caps)
  match ledger.reserve("bad", -1, 0) {
    Ok(_) => abort("expected Err negative")
    Err(e) => assert_true(e.kind() == "BudgetExceeded", msg="error kind")
  }
}

///|
test "BudgetLedger rejects empty id" {
  let caps = @runner.BudgetCaps::unlimited()
  let ledger = @runner.BudgetLedger::make(caps)
  match ledger.reserve("", 1, 1) {
    Ok(_) => abort("expected Err empty id")
    Err(e) => assert_true(e.kind() == "BudgetExceeded", msg="error kind")
  }
}

///|
test "BudgetLedger settle commits actuals and drops reserve" {
  let caps = @runner.BudgetCaps::unlimited()
  let ledger = @runner.BudgetLedger::make(caps)
  let _ = ledger.reserve("a", 100, 50)
  match ledger.settle("a", 80, 40) {
    Ok(_) => ()
    Err(e) => abort("settle failed: " + e.message())
  }
  assert_true(ledger.pending_count() == 0, msg="reserve gone")
  assert_true(ledger.committed_tokens() == 80, msg="actual tokens committed")
  assert_true(ledger.committed_cost_cents() == 40, msg="actual cost committed")
  assert_true(ledger.is_idle(), msg="committed spend does not keep ledger busy")
}

///|
test "BudgetLedger settle with actuals over reserved is still allowed" {
  let caps = @runner.BudgetCaps::unlimited()
  let ledger = @runner.BudgetLedger::make(caps)
  let _ = ledger.reserve("a", 10, 10)
  match ledger.settle("a", 50, 50) {
    Ok(_) => ()
    Err(e) => abort("oversize settle failed: " + e.message())
  }
  assert_true(ledger.committed_tokens() == 50, msg="actuals honest")
}

///|
test "BudgetLedger settle unknown id returns ReserveNotFound" {
  let caps = @runner.BudgetCaps::unlimited()
  let ledger = @runner.BudgetLedger::make(caps)
  match ledger.settle("ghost", 0, 0) {
    Ok(_) => abort("expected Err ghost")
    Err(e) => assert_true(e.kind() == "ReserveNotFound", msg="error kind")
  }
}

///|
test "BudgetLedger settle negative actuals is rejected" {
  let caps = @runner.BudgetCaps::unlimited()
  let ledger = @runner.BudgetLedger::make(caps)
  let _ = ledger.reserve("a", 10, 0)
  match ledger.settle("a", -1, 0) {
    Ok(_) => abort("expected Err negative actual")
    Err(e) => assert_true(e.kind() == "ReserveNotFound", msg="error kind")
  }
  assert_true(ledger.pending_count() == 1, msg="reserve still present")
}

///|
test "BudgetLedger cancel releases reserve without committing" {
  let caps = @runner.BudgetCaps::unlimited()
  let ledger = @runner.BudgetLedger::make(caps)
  let _ = ledger.reserve("a", 100, 50)
  match ledger.cancel("a") {
    Ok(_) => ()
    Err(e) => abort("cancel failed: " + e.message())
  }
  assert_true(ledger.pending_count() == 0, msg="reserve released")
  assert_true(ledger.committed_tokens() == 0, msg="no committed tokens")
  assert_true(ledger.committed_cost_cents() == 0, msg="no committed cost")
  assert_true(ledger.is_idle(), msg="idle after cancel")
}

///|
test "BudgetLedger cancel unknown id returns ReserveNotFound" {
  let caps = @runner.BudgetCaps::unlimited()
  let ledger = @runner.BudgetLedger::make(caps)
  match ledger.cancel("ghost") {
    Ok(_) => abort("expected Err ghost")
    Err(e) => assert_true(e.kind() == "ReserveNotFound", msg="error kind")
  }
}

///|
test "BudgetLedger settle-after-cancel returns ReserveNotFound" {
  let caps = @runner.BudgetCaps::unlimited()
  let ledger = @runner.BudgetLedger::make(caps)
  let _ = ledger.reserve("a", 10, 0)
  let _ = ledger.cancel("a")
  match ledger.settle("a", 10, 0) {
    Ok(_) => abort("expected Err settle after cancel")
    Err(e) => assert_true(e.kind() == "ReserveNotFound", msg="error kind")
  }
}

///|
test "BudgetLedger multiple reserves count correctly" {
  let caps = @runner.BudgetCaps::make(1000, 1000)
  let ledger = @runner.BudgetLedger::make(caps)
  let _ = ledger.reserve("a", 100, 50)
  let _ = ledger.reserve("b", 200, 80)
  let _ = ledger.reserve("c", 50, 20)
  assert_true(ledger.pending_count() == 3, msg="three reserves")
  assert_true(ledger.pending_tokens() == 350, msg="sum of pending tokens")
  assert_true(ledger.pending_cost_cents() == 150, msg="sum of pending cost")
  let _ = ledger.settle("b", 180, 75)
  assert_true(ledger.pending_count() == 2, msg="two reserves after settle")
  assert_true(ledger.committed_tokens() == 180, msg="b tokens committed")
  assert_true(ledger.committed_cost_cents() == 75, msg="b cost committed")
}

///|
test "BudgetLedger is_idle only tracks pending reserves (ICR fix)" {
  let caps = @runner.BudgetCaps::unlimited()
  let ledger = @runner.BudgetLedger::make(caps)
  let _ = ledger.reserve("a", 10, 0)
  assert_true(!ledger.is_idle(), msg="pending reserve keeps ledger busy")
  let _ = ledger.settle("a", 8, 0)
  assert_true(ledger.committed_tokens() == 8L, msg="actuals still accounted")
  assert_true(
    ledger.is_idle(),
    msg="settled spend is idle: no pending reserves",
  )
  let _ = ledger.reserve("b", 5, 0)
  assert_true(!ledger.is_idle(), msg="pending reserve after settle is busy")
}

///|
test "BudgetLedger release_unknown records unknown usage and still releases pending" {
  let caps = @runner.BudgetCaps::unlimited()
  let ledger = @runner.BudgetLedger::make(caps)
  let _ = must_reserve(ledger, "attempt-1", 100, 25)
  let _ = must_reserve(ledger, "attempt-2", 40, 10)
  assert_eq(ledger.pending_count(), 2)
  match ledger.release_unknown("attempt-1") {
    Ok(_) => ()
    Err(e) => abort("release_unknown failed: " + e.message())
  }
  assert_eq(ledger.pending_count(), 1)
  assert_true(ledger.unknown_attempts() == 1L, msg="one unknown attempt")
  assert_true(
    ledger.unknown_reserved_tokens() == 100L,
    msg="reserved tokens recorded as unknown",
  )
  assert_true(
    ledger.unknown_reserved_cost_cents() == 25L,
    msg="reserved cost recorded as unknown",
  )
  let _ = ledger.settle("attempt-2", 30, 8)
  assert_true(ledger.committed_tokens() == 30L, msg="success committed")
  assert_true(ledger.committed_cost_cents() == 8L, msg="success cost committed")
  assert_true(ledger.unknown_attempts() == 1L, msg="unknown unchanged")
  assert_true(ledger.is_idle(), msg="no pending reserves leaked")
  assert_true(ledger.pending_tokens() == 0L, msg="pending tokens released")
  match ledger.release_unknown("ghost") {
    Err(_) => ()
    Ok(_) => abort("unknown id must be rejected")
  }
  assert_true(
    ledger.unknown_attempts() == 1L,
    msg="failed release has no effect",
  )
}

///|
test "BudgetLedger unknown reserve release does not alter cap checks" {
  let caps = @runner.BudgetCaps::make(100L, 0L)
  let ledger = @runner.BudgetLedger::make(caps)
  let _ = must_reserve(ledger, "a", 100, 0)
  match ledger.release_unknown("a") {
    Ok(_) => ()
    Err(e) => abort("release_unknown failed: " + e.message())
  }
  assert_true(ledger.is_idle(), msg="released")
  assert_true(ledger.unknown_reserved_tokens() == 100L, msg="recorded unknown")
  let _ = must_reserve(ledger, "b", 100, 0)
  match ledger.reserve("c", 1, 0) {
    Err(_) => ()
    Ok(_) => abort("cap must still reject over-limit reserve")
  }
}

///|
fn must_reserve(
  ledger : @runner.BudgetLedger,
  id : String,
  tokens : Int64,
  cost_cents : Int64,
) -> @runner.Reserve {
  match ledger.reserve(id, tokens, cost_cents) {
    Ok(value) => value
    Err(e) => abort("reserve fixture failed: " + e.message())
  }
}
