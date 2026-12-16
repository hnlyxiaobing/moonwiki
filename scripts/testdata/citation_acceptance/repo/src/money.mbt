// Money helpers for the Ledger demo: integer cents only.

///|
pub fn cents(amount : Int) -> Int {
  amount * 100
}

///|
pub fn add_cents(a : Int, b : Int) -> Int {
  a + b
}

///|
fn pad2(value : Int) -> String {
  if value < 10 {
    "0" + value.to_string()
  } else {
    value.to_string()
  }
}

///|
pub fn format_cents(value : Int) -> String {
  let sign = if value < 0 { "-" } else { "" }
  let abs_value = if value < 0 { -value } else { value }
  sign + (abs_value / 100).to_string() + "." + pad2(abs_value % 100)
}
