///|
pub fn make_model_price(
  model : String,
  input_micro_usd_per_million : Int64,
  output_micro_usd_per_million : Int64,
) -> Result[ModelPrice, String] {
  if model.length() == 0 {
    return Err("price row has an empty model name")
  }
  if input_micro_usd_per_million < 0L {
    return Err("input_usd_per_million must be >= 0 for model " + model)
  }
  if output_micro_usd_per_million < 0L {
    return Err("output_usd_per_million must be >= 0 for model " + model)
  }
  Ok(ModelPrice::{
    model,
    input_micro_usd_per_million,
    output_micro_usd_per_million,
  })
}

///|
pub fn make_pricing_table(
  source : String,
  updated_at : String,
  prices : Array[ModelPrice],
) -> PricingTable {
  PricingTable::{ source, updated_at, prices, }
}

///|
pub fn pricing_find(table : PricingTable, model : String) -> ModelPrice? {
  if model.length() == 0 {
    return None
  }
  let mut found : ModelPrice? = None
  let mut matches = 0
  for row in table.prices {
    if row.model == model {
      matches = matches + 1
      if matches == 1 {
        found = Some(row)
      }
    }
  }
  if matches > 1 {
    None
  } else {
    found
  }
}

///|
pub fn pricing_ceiling_micro_usd_per_million(
  table : PricingTable,
  model : String,
) -> Int64? {
  match pricing_find(table, model) {
    None => None
    Some(row) =>
      if row.input_micro_usd_per_million > row.output_micro_usd_per_million {
        Some(row.input_micro_usd_per_million)
      } else {
        Some(row.output_micro_usd_per_million)
      }
  }
}

///|
pub fn price_per_1k_of_micro_usd_per_million(
  micro_usd_per_million : Int64,
) -> Double {
  if micro_usd_per_million <= 0L {
    0.0
  } else {
    micro_usd_per_million.to_double() / 1_000_000_000.0
  }
}

///|
pub fn pricing_price_per_1k(table : PricingTable, model : String) -> Double? {
  match pricing_ceiling_micro_usd_per_million(table, model) {
    None => None
    Some(micros) => Some(price_per_1k_of_micro_usd_per_million(micros))
  }
}

///|
pub fn pricing_model_names(table : PricingTable) -> Array[String] {
  let names : Array[String] = []
  for row in table.prices {
    names.push(row.model)
  }
  names
}

///|
fn join_comma(items : Array[String]) -> String {
  let mut out = ""
  let mut first = true
  for item in items {
    if !first {
      out = out + ","
    }
    first = false
    out = out + item
  }
  out
}

///|
pub fn pricing_provenance(table : PricingTable) -> String {
  let updated = if table.updated_at.length() == 0 {
    "unspecified"
  } else {
    table.updated_at
  }
  "pricing table: source=" +
  table.source +
  " updated_at=" +
  updated +
  " models=" +
  join_comma(pricing_model_names(table))
}

///|
pub fn format_micro_usd(micros : Int64) -> String {
  if micros <= 0L {
    return "0"
  }
  let whole = micros / 1_000_000L
  let frac = micros % 1_000_000L
  if frac == 0L {
    return whole.to_string()
  }
  let mut digits = frac.to_string()
  while digits.length() < 6 {
    digits = "0" + digits
  }
  let mut end = digits.length()
  while end > 0 && digits.at(end - 1) == '0' {
    end = end - 1
  }
  let kept = digits[0:end].to_owned()
  if kept.length() == 0 {
    whole.to_string()
  } else {
    whole.to_string() + "." + kept
  }
}

///|
pub fn parse_usd_micros(text : String) -> Result[Int64, String] {
  if text.length() == 0 {
    return Err("expected a USD amount")
  }
  let mut whole : Int64 = 0L
  let mut frac : Int64 = 0L
  let mut frac_digits = 0
  let mut seen_dot = false
  for c in text {
    if c == '.' && !seen_dot {
      seen_dot = true
    } else if c >= '0' && c <= '9' {
      let digit = (c.to_int() - '0'.to_int()).to_int64()
      if seen_dot {
        if frac_digits >= 6 {
          return Err(
            "expected a USD amount with at most 6 decimal places, got " + text,
          )
        }
        frac = frac * 10L + digit
        frac_digits = frac_digits + 1
      } else {
        whole = whole * 10L + digit
      }
    } else {
      return Err("expected a USD amount, got " + text)
    }
  }
  if text.at(0) == '.' && digits_after_dot_are_empty(frac_digits, whole) {
    return Err("expected a USD amount, got " + text)
  }
  let mut scale : Int64 = 1L
  let mut i = frac_digits
  while i < 6 {
    scale = scale * 10L
    i = i + 1
  }
  Ok(whole * 1_000_000L + frac * scale)
}

///|
fn digits_after_dot_are_empty(frac_digits : Int32, whole : Int64) -> Bool {
  frac_digits == 0 && whole == 0L
}
