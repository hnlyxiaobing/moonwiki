///|
/// Budget ledger — per-run, non-singleton token / cost accounting.
///
/// Design rules (architecture redlines §Budget与状态):
///   * Every model / embedding attempt must call `reserve(worst_case)`
///     before invocation and `settle(actual)` or `cancel(reserve_id)`
///     afterwards. Cancellation and exceptions must release the reserved
///     amount; settling by accident counts as over-reservation but the
///     ledger will never report a negative committed total.
///   * The ledger has no global state and no clock — each `Session`
///     owns exactly one `BudgetLedger`.
///   * Reserves are identified by caller-supplied `String` ids so retries
///     can reuse or extend the same reservation; duplicate ids are rejected.
///
/// The ledger tracks these quantities:
///   * `committed_tokens` — settled (actual) tokens across all reserves.
///   * `committed_cost_cents` — settled (actual) cost cents.
///   * `pending_tokens` — reserved-but-not-yet-settled tokens.
///   * `unknown_attempts` / `unknown_reserved_tokens` /
///     `unknown_reserved_cost_cents` — attempts whose provider call failed or
///     was cancelled after the reserve was taken, so no usage could be
///     observed (ADR-019). `release_unknown(id)` still releases the pending
///     reserve (so `is_idle` and the cap check are unchanged) but records the
///     reserved amount as unknown spend instead of silently treating it as 0.
/// A reserve is accepted only when the new `committed + pending + reserve`
/// stays within both `max_tokens` and `max_cost_cents` (if the cap is > 0).

// ---------------------------------------------------------------------------
// Caps
// ---------------------------------------------------------------------------

///|
/// Hard caps for one ledger. A value of `0` means "no cap" for that
/// dimension.
#derive(Eq, Debug)
pub(all) struct BudgetCaps {
  max_tokens : Int64
  max_cost_cents : Int64
}

///|
pub fn BudgetCaps::make(
  max_tokens : Int64,
  max_cost_cents : Int64,
) -> BudgetCaps {
  BudgetCaps::{ max_tokens, max_cost_cents, }
}

///|
/// A ledger with no caps (only reserves of 0 tokens / 0 cents are still
/// accepted; negative values are always rejected).
pub fn BudgetCaps::unlimited() -> BudgetCaps {
  BudgetCaps::{ max_tokens: 0, max_cost_cents: 0, }
}

///|
pub fn BudgetCaps::max_tokens(self : BudgetCaps) -> Int64 {
  self.max_tokens
}

///|
pub fn BudgetCaps::max_cost_cents(self : BudgetCaps) -> Int64 {
  self.max_cost_cents
}

// ---------------------------------------------------------------------------
// Reserve
// ---------------------------------------------------------------------------

///|
/// A single outstanding (not-yet-settled-or-cancelled) reserve. An idempotent
/// handle; the caller must keep the id to settle or cancel later.
#derive(Eq, Debug)
pub(all) struct Reserve {
  id : String
  tokens : Int64
  cost_cents : Int64
}

///|
pub fn Reserve::make(
  id : String,
  tokens : Int64,
  cost_cents : Int64,
) -> Reserve {
  Reserve::{ id, tokens, cost_cents, }
}

///|
pub fn Reserve::id(self : Reserve) -> String {
  self.id
}

///|
pub fn Reserve::tokens(self : Reserve) -> Int64 {
  self.tokens
}

///|
pub fn Reserve::cost_cents(self : Reserve) -> Int64 {
  self.cost_cents
}

// ---------------------------------------------------------------------------
// Ledger
// ---------------------------------------------------------------------------

///|
/// Per-run token / cost ledger. All mutation goes through the Result-returning
/// methods so a caller can detect budget exhaustion or a missing reserve.
///
/// MoonBit record fields are immutable by default; mutable state lives in
/// `Array[...]` wrappers so `reserve` / `settle` / `cancel` can update
/// totals in place.
pub struct BudgetLedger {
  caps : BudgetCaps
  reserves : Array[Reserve]
  committed_tokens : Array[Int64]
  committed_cost_cents : Array[Int64]
  unknown_attempts : Array[Int64]
  unknown_reserved_tokens : Array[Int64]
  unknown_reserved_cost_cents : Array[Int64]
}

///|
/// Build a new ledger with the supplied hard caps and zero committed /
/// pending / unknown state.
pub fn BudgetLedger::make(caps : BudgetCaps) -> BudgetLedger {
  BudgetLedger::{
    caps,
    reserves: [],
    committed_tokens: [0],
    committed_cost_cents: [0],
    unknown_attempts: [0],
    unknown_reserved_tokens: [0],
    unknown_reserved_cost_cents: [0],
  }
}

///|
/// Current caps (read-only).
pub fn BudgetLedger::caps(self : BudgetLedger) -> BudgetCaps {
  self.caps
}

///|
/// Total tokens settled so far.
pub fn BudgetLedger::committed_tokens(self : BudgetLedger) -> Int64 {
  self.committed_tokens[0]
}

///|
/// Total cost cents settled so far.
pub fn BudgetLedger::committed_cost_cents(self : BudgetLedger) -> Int64 {
  self.committed_cost_cents[0]
}

///|
/// Number of attempts whose usage was unknown (failed/cancelled provider
/// calls released through `release_unknown`; ADR-019).
pub fn BudgetLedger::unknown_attempts(self : BudgetLedger) -> Int64 {
  self.unknown_attempts[0]
}

///|
/// Total reserved tokens of unknown-usage attempts (released, not committed).
pub fn BudgetLedger::unknown_reserved_tokens(self : BudgetLedger) -> Int64 {
  self.unknown_reserved_tokens[0]
}

///|
/// Total reserved cost cents of unknown-usage attempts (released, not
/// committed).
pub fn BudgetLedger::unknown_reserved_cost_cents(self : BudgetLedger) -> Int64 {
  self.unknown_reserved_cost_cents[0]
}

///|
/// Pending (reserved but not yet settled / cancelled) token total.
pub fn BudgetLedger::pending_tokens(self : BudgetLedger) -> Int64 {
  let mut total : Int64 = 0
  for r in self.reserves {
    total = total + r.tokens()
  }
  total
}

///|
/// Pending (reserved but not yet settled / cancelled) cost-cent total.
pub fn BudgetLedger::pending_cost_cents(self : BudgetLedger) -> Int64 {
  let mut total : Int64 = 0
  for r in self.reserves {
    total = total + r.cost_cents()
  }
  total
}

///|
/// Number of live reserves.
pub fn BudgetLedger::pending_count(self : BudgetLedger) -> Int32 {
  self.reserves.length()
}

///|
/// True when there are no live (pending) reserves.
///
/// [ICR] app:runner@v1 `BudgetLedger::is_idle` 契约过严裁决：旧实现额外要求
/// `committed_tokens == 0 && committed_cost_cents == 0`，与契约文档「无 pending
/// 预留」不符，导致任何真实结算过花费（committed > 0）的运行在 publish
/// `commit_state` 被误判为「账本不空闲」而失败。裁决后的语义只检查
/// `pending_count() == 0`：committed 花费是已结算的历史事实，不代表账本仍在
/// 使用中。状态提交前「不得有在途预算」的守卫因此仍然成立。
pub fn BudgetLedger::is_idle(self : BudgetLedger) -> Bool {
  self.reserves.length() == 0
}

///|
/// Remove the reserve at index `idx` using swap-and-pop (preserves
/// everything except order, which we don't care about).
fn remove_reserve_at(self : BudgetLedger, idx : Int32) -> Unit {
  let last = self.reserves.length() - 1
  if idx != last {
    let tmp = self.reserves[idx]
    self.reserves[idx] = self.reserves[last]
    self.reserves[last] = tmp
  }
  let _ = self.reserves.pop()
  ()
}

///|
/// Reserves `tokens` / `cost_cents` under `id`.
///
/// `id` must be unique among live reserves; negative values are rejected;
/// the new `committed + pending + reserve` must fit under both caps (a
/// cap of 0 means "no cap"). On success returns the `Reserve` handle.
/// On failure the ledger state is unchanged.
pub fn BudgetLedger::reserve(
  self : BudgetLedger,
  id : String,
  tokens : Int64,
  cost_cents : Int64,
) -> Result[Reserve, RunnerError] {
  if id.length() == 0 {
    return Err(BudgetExceeded("reserve id is empty"))
  }
  if tokens < 0 {
    return Err(BudgetExceeded("reserve tokens must be >= 0"))
  }
  if cost_cents < 0 {
    return Err(BudgetExceeded("reserve cost_cents must be >= 0"))
  }
  // Duplicate id check.
  for r in self.reserves {
    if r.id() == id {
      return Err(ReserveNotFound("duplicate reserve id: " + id))
    }
  }
  // Compute new pending totals after adding this reserve.
  let new_pending_tok = self.pending_tokens() + tokens
  let new_pending_cost = self.pending_cost_cents() + cost_cents
  let total_tok = self.committed_tokens[0] + new_pending_tok
  let total_cost = self.committed_cost_cents[0] + new_pending_cost
  if self.caps.max_tokens() > 0 && total_tok > self.caps.max_tokens() {
    return Err(
      BudgetExceeded(
        "token cap exceeded: " +
        total_tok.to_string() +
        " > " +
        self.caps.max_tokens().to_string(),
      ),
    )
  }
  if self.caps.max_cost_cents() > 0 {
    if total_cost > self.caps.max_cost_cents() {
      return Err(
        BudgetExceeded(
          "cost cap exceeded: " +
          total_cost.to_string() +
          " > " +
          self.caps.max_cost_cents().to_string(),
        ),
      )
    }
  }
  let reserve = Reserve::make(id, tokens, cost_cents)
  self.reserves.push(reserve)
  Ok(reserve)
}

///|
/// Settle a reserve by its id. The settled `actual_tokens` / `actual_cost`
/// replace the reserved values in the ledger (committed totals increase
/// by the actuals; pending totals drop by the reserved amounts).
///
/// `actual` values must be >= 0; they may be less than or greater than
/// the reserved values (both are accounted for honestly). The reserve id
/// must still be live.
pub fn BudgetLedger::settle(
  self : BudgetLedger,
  id : String,
  actual_tokens : Int64,
  actual_cost_cents : Int64,
) -> Result[Unit, RunnerError] {
  if actual_tokens < 0 {
    return Err(ReserveNotFound("actual_tokens must be >= 0"))
  }
  if actual_cost_cents < 0 {
    return Err(ReserveNotFound("actual_cost_cents must be >= 0"))
  }
  let mut idx : Int32 = -1
  let mut i = 0
  while i < self.reserves.length() {
    if self.reserves[i].id() == id {
      idx = i
      break
    }
    i = i + 1
  }
  if idx < 0 {
    return Err(ReserveNotFound("reserve not found: " + id))
  }
  remove_reserve_at(self, idx)
  self.committed_tokens[0] = self.committed_tokens[0] + actual_tokens
  self.committed_cost_cents[0] = self.committed_cost_cents[0] +
    actual_cost_cents
  Ok(())
}

///|
/// Release a live reserve whose attempt started but produced no observable
/// usage (provider error or cancellation; ADR-019).
///
/// The pending reserve is removed exactly like `cancel` (so `is_idle`, the
/// pending counters and the cap口径 do not change), but the attempt is
/// recorded instead of silently treated as zero: `unknown_attempts` increases
/// by 1 and the reserve's tokens/cost are accumulated into
/// `unknown_reserved_tokens` / `unknown_reserved_cost_cents`.
pub fn BudgetLedger::release_unknown(
  self : BudgetLedger,
  id : String,
) -> Result[Unit, RunnerError] {
  let mut idx : Int32 = -1
  let mut i = 0
  while i < self.reserves.length() {
    if self.reserves[i].id() == id {
      idx = i
      break
    }
    i = i + 1
  }
  if idx < 0 {
    return Err(ReserveNotFound("reserve not found: " + id))
  }
  let reserved = self.reserves[idx]
  remove_reserve_at(self, idx)
  self.unknown_attempts[0] = self.unknown_attempts[0] + 1L
  self.unknown_reserved_tokens[0] = self.unknown_reserved_tokens[0] +
    reserved.tokens()
  self.unknown_reserved_cost_cents[0] = self.unknown_reserved_cost_cents[0] +
    reserved.cost_cents()
  Ok(())
}

///|
/// Cancel a live reserve by id. Releases the reserved tokens / cost from
/// the pending totals without committing anything. Returns
/// `ReserveNotFound` when the id is absent.
pub fn BudgetLedger::cancel(
  self : BudgetLedger,
  id : String,
) -> Result[Unit, RunnerError] {
  let mut idx : Int32 = -1
  let mut i = 0
  while i < self.reserves.length() {
    if self.reserves[i].id() == id {
      idx = i
      break
    }
    i = i + 1
  }
  if idx < 0 {
    return Err(ReserveNotFound("reserve not found: " + id))
  }
  remove_reserve_at(self, idx)
  Ok(())
}
