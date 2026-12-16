// Demo entry point for the Ledger fixture.

///|
fn main {
  let ledger = Ledger::make()
  ledger.put("coffee", cents(350))
  ledger.put("tea", cents(250))
  let subtotal = add_cents(cents(350), cents(250))
  let total = add(subtotal, double(cents(50)))
  println(render(ledger))
  println("expected total: " + format_cents(total))
}
