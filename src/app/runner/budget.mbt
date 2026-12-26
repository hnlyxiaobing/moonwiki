///|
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

///|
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

///|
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
pub fn BudgetLedger::caps(self : BudgetLedger) -> BudgetCaps {
  self.caps
}

///|
pub fn BudgetLedger::committed_tokens(self : BudgetLedger) -> Int64 {
  self.committed_tokens[0]
}

///|
pub fn BudgetLedger::committed_cost_cents(self : BudgetLedger) -> Int64 {
  self.committed_cost_cents[0]
}

///|
pub fn BudgetLedger::unknown_attempts(self : BudgetLedger) -> Int64 {
  self.unknown_attempts[0]
}

///|
pub fn BudgetLedger::unknown_reserved_tokens(self : BudgetLedger) -> Int64 {
  self.unknown_reserved_tokens[0]
}

///|
pub fn BudgetLedger::unknown_reserved_cost_cents(self : BudgetLedger) -> Int64 {
  self.unknown_reserved_cost_cents[0]
}

///|
pub fn BudgetLedger::pending_tokens(self : BudgetLedger) -> Int64 {
  let mut total : Int64 = 0
  for r in self.reserves {
    total = total + r.tokens()
  }
  total
}

///|
pub fn BudgetLedger::pending_cost_cents(self : BudgetLedger) -> Int64 {
  let mut total : Int64 = 0
  for r in self.reserves {
    total = total + r.cost_cents()
  }
  total
}

///|
pub fn BudgetLedger::pending_count(self : BudgetLedger) -> Int32 {
  self.reserves.length()
}

///|
pub fn BudgetLedger::is_idle(self : BudgetLedger) -> Bool {
  self.reserves.length() == 0
}

///|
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
  for r in self.reserves {
    if r.id() == id {
      return Err(ReserveNotFound("duplicate reserve id: " + id))
    }
  }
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
