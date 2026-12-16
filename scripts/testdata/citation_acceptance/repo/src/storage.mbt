// In-memory entry storage for the Ledger demo.

///|
pub struct Ledger {
  entries : Array[(String, Int)]
}

///|
pub fn Ledger::make() -> Ledger {
  Ledger::{ entries: [] }
}

///|
pub fn Ledger::put(self : Ledger, label : String, cents : Int) -> Unit {
  self.entries.push((label, cents))
}

///|
pub fn Ledger::count(self : Ledger) -> Int {
  self.entries.length()
}

///|
pub fn Ledger::total(self : Ledger) -> Int {
  let mut sum = 0
  for (_label, amount) in self.entries {
    sum = sum + amount
  }
  sum
}
