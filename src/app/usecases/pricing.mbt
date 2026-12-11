// Price-table domain logic (task-7, product-spec §6.5 / §10.2).
//
// MoonWiki never ships model prices: the user maintains a price table
// (\`.moonwiki/pricing.toml\`) and this module owns the pure semantics of that
// data. It performs no I/O and reads no environment: the entry layer parses the
// TOML / CLI strings into the DTOs here, and the api boundary exposes the thin
// helpers the cli calls.
//
// Money is represented as integer **micro-USD per million tokens** (1 USD =
// 1_000_000 micro-USD) so parsing and comparisons stay exact and deterministic:
// floating point is confined to the single \`price_per_1k\` conversion the frozen
// \`app:usecases GenerateOptions\` DTO requires.
//
// Trust domain (architecture §9.1): the price table is user-maintained; a price
// table or \`pricing\` key in the repository \`.moonwiki.toml\` is never accepted
// (the cli trust filter ignores + warns, and this module refuses an empty
// model/price row instead of guessing).

///|
/// Validate the model id and non-negative integer prices of one row.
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
/// Build a price table from already-validated rows. The table keeps the caller
/// order; a duplicate model row makes every lookup fail loudly (\`None\`) rather
/// than silently preferring one price.
pub fn make_pricing_table(
  source : String,
  updated_at : String,
  prices : Array[ModelPrice],
) -> PricingTable {
  PricingTable::{ source, updated_at, prices, }
}

///|
/// Find the price row for an exact model id. \`None\` when the caller supplied an
/// empty model (no implicit default model, product-spec §10.1) or when the
/// model is absent from the table.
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
/// Conservative worst-case ceiling price, in micro-USD per million tokens.
///
/// The frozen \`app:usecases GenerateOptions\` contract exposes a single
/// \`price_per_1k\` (used both for planning estimates and budget settlement), so
/// the input/output split from product-spec §6.5 is projected onto one number.
/// MoonWiki uses the **higher** of the two prices: a cost cap derived from it is
/// an upper bound (it can stop a run slightly early, never late), which is the
/// safe direction for a hard cap. This projection is documented as a known
/// approximation (input/output mix is not modelled by the frozen DTO).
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
/// Convert micro-USD per million tokens into USD per thousand tokens (the
/// frozen \`price_per_1k\` unit): \`micros_per_million / 1_000_000_000\`.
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
/// USD-per-1k price for one model under the conservative ceiling projection.
pub fn pricing_price_per_1k(table : PricingTable, model : String) -> Double? {
  match pricing_ceiling_micro_usd_per_million(table, model) {
    None => None
    Some(micros) => Some(price_per_1k_of_micro_usd_per_million(micros))
  }
}

///|
/// Model ids in table order (duplicates preserved; callers surface them).
pub fn pricing_model_names(table : PricingTable) -> Array[String] {
  let names : Array[String] = []
  for row in table.prices {
    names.push(row.model)
  }
  names
}

///|
/// Join strings with a comma (empty array -> empty string).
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
/// One-line log-safe provenance for a price table: source path, user-declared
/// update time and the model ids. No price value is a secret, but the provenance
/// is what the report/doctor contract asks for; it contains no credential.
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
/// Render micro-USD per million as a decimal USD string without floating point.
/// \`150000\` -> \`"0.15"\`; \`0\` -> \`"0"\`; \`1250000\` -> \`"1.25"\`.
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
  // Trim trailing zeros of the fixed-point fraction.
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
/// Parse a non-negative decimal USD amount into micro-USD. Accepts up to six
/// fractional digits (1 micro-USD precision); more precision is rejected rather
/// than silently truncated, because the price table is user-maintained data.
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
/// True when a decimal spelling \`".\`\` produced no digits at all.
fn digits_after_dot_are_empty(frac_digits : Int32, whole : Int64) -> Bool {
  frac_digits == 0 && whole == 0L
}
