// Blackbox L0 tests for the task-7 price-table domain (app:usecases@v1).
// Pure: no I/O, no model, no network. Prices are integer micro-USD per million
// tokens so every assertion is exact; the only Double is the per-1k projection
// the frozen GenerateOptions DTO requires (checked with a tolerance).

///|
fn pricing_micros(text : String) -> Int64 {
  match @usecases.parse_usd_micros(text) {
    Ok(v) => v
    Err(e) => abort("expected a USD amount for '" + text + "': " + e)
  }
}

///|
test "parse_usd_micros is exact and rejects malformed amounts" {
  assert_true(pricing_micros("0") == 0L, msg="zero")
  assert_true(pricing_micros("2") == 2_000_000L, msg="integer dollars")
  assert_true(pricing_micros("0.15") == 150_000L, msg="two decimals")
  assert_true(pricing_micros("1.25") == 1_250_000L, msg="mixed decimals")
  assert_true(pricing_micros("0.000001") == 1L, msg="micro precision")
  assert_true(pricing_micros(".5") == 500_000L, msg="leading dot accepted")
  // More than 6 decimal places is rejected (no silent truncation).
  match @usecases.parse_usd_micros("1.2345678") {
    Err(_) => ()
    Ok(_) => abort("7 decimal places must be rejected")
  }
  match @usecases.parse_usd_micros("abc") {
    Err(_) => ()
    Ok(_) => abort("non-numeric amount must be rejected")
  }
  match @usecases.parse_usd_micros("") {
    Err(_) => ()
    Ok(_) => abort("empty amount must be rejected")
  }
  match @usecases.parse_usd_micros(".") {
    Err(_) => ()
    Ok(_) => abort("bare dot must be rejected")
  }
}

///|
test "format_micro_usd round-trips the documented decimal spelling" {
  assert_true(@usecases.format_micro_usd(0L) == "0", msg="zero")
  assert_true(@usecases.format_micro_usd(150_000L) == "0.15", msg="0.15")
  assert_true(@usecases.format_micro_usd(1_250_000L) == "1.25", msg="1.25")
  assert_true(@usecases.format_micro_usd(1L) == "0.000001", msg="one micro")
  assert_true(@usecases.format_micro_usd(1_000_000L) == "1", msg="one dollar")
  // Round-trip through the parser for a few values.
  let values : Array[Int64] = [0L, 1L, 150_000L, 1_250_000L, 9_990_000L]
  for value in values {
    let text = @usecases.format_micro_usd(value)
    assert_true(
      pricing_micros(text) == value,
      msg="round-trip " + value.to_string(),
    )
  }
}

///|
test "make_model_price validates the model id and non-negative prices" {
  match @usecases.make_model_price("m", 100L, 200L) {
    Ok(price) => {
      assert_true(price.model == "m", msg="model kept")
      assert_true(price.input_micro_usd_per_million == 100L, msg="input kept")
      assert_true(price.output_micro_usd_per_million == 200L, msg="output kept")
    }
    Err(e) => abort("valid row rejected: " + e)
  }
  match @usecases.make_model_price("", 1L, 1L) {
    Err(_) => ()
    Ok(_) => abort("empty model must be rejected")
  }
  match @usecases.make_model_price("m", -1L, 1L) {
    Err(_) => ()
    Ok(_) => abort("negative input price must be rejected")
  }
  match @usecases.make_model_price("m", 1L, -1L) {
    Err(_) => ()
    Ok(_) => abort("negative output price must be rejected")
  }
}

///|
fn pricing_row(
  model : String,
  input : Int64,
  output : Int64,
) -> @usecases.ModelPrice {
  match @usecases.make_model_price(model, input, output) {
    Ok(p) => p
    Err(e) => abort("row: " + e)
  }
}

///|
test "pricing lookup uses the conservative ceiling and refuses ambiguity" {
  let table = @usecases.make_pricing_table(
    ".moonwiki/pricing.toml",
    "1780000000000",
    [
      pricing_row("cheap", 150_000L, 600_000L),
      pricing_row("out-only", 0L, 10_000_000L),
      pricing_row("in-only", 30_000_000L, 0L),
    ],
  )
  // Ceiling = max(input, output): safe upper bound for a single-price DTO.
  let cheap = @usecases.pricing_find(table, "cheap")
  match cheap {
    Some(row) =>
      assert_true(row.input_micro_usd_per_million == 150_000L, msg="input row")
    None => abort("cheap row must be found")
  }
  let cheap_price = match @usecases.pricing_price_per_1k(table, "cheap") {
    Some(p) => p
    None => abort("cheap price missing")
  }
  assert_true(
    cheap_price > 0.00059 && cheap_price < 0.00061,
    msg="ceiling 0.0006 USD/1k, got " + cheap_price.to_string(),
  )
  match @usecases.pricing_price_per_1k(table, "out-only") {
    Some(p) =>
      assert_true(
        p > 0.0099 && p < 0.0101,
        msg="output-only ceiling 0.01 USD/1k",
      )
    None => abort("out-only price missing")
  }
  match @usecases.pricing_price_per_1k(table, "in-only") {
    Some(p) =>
      assert_true(
        p > 0.0299 && p < 0.0301,
        msg="input-only ceiling 0.03 USD/1k",
      )
    None => abort("in-only price missing")
  }
  // No implicit default model; absent model is None.
  assert_true(@usecases.pricing_find(table, "") == None, msg="empty model")
  assert_true(
    @usecases.pricing_price_per_1k(table, "nope") == None,
    msg="absent model",
  )
  // Duplicate rows make the lookup ambiguous -> None (never a guessed price).
  let dup = @usecases.make_pricing_table("p", "", [
    pricing_row("m", 1L, 1L),
    pricing_row("m", 2L, 2L),
  ])
  assert_true(@usecases.pricing_find(dup, "m") == None, msg="duplicate -> None")
  assert_true(
    @usecases.pricing_price_per_1k(dup, "m") == None,
    msg="duplicate price -> None",
  )
}

///|
test "pricing_provenance names the source, update time and models" {
  let table = @usecases.make_pricing_table(
    ".moonwiki/pricing.toml",
    "1780000000000",
    [pricing_row("m1", 1L, 2L), pricing_row("m2", 3L, 4L)],
  )
  let provenance = @usecases.pricing_provenance(table)
  assert_true(
    provenance.contains(".moonwiki/pricing.toml"),
    msg="provenance carries source",
  )
  assert_true(
    provenance.contains("1780000000000"),
    msg="provenance carries update time",
  )
  assert_true(provenance.contains("m1"), msg="provenance lists models")
  assert_true(provenance.contains("m2"), msg="provenance lists models")
  let names = @usecases.pricing_model_names(table)
  assert_true(names.length() == 2, msg="two model names")
  // Unspecified update time is reported as such, never dropped.
  let no_time = @usecases.make_pricing_table("p", "", [])
  assert_true(
    @usecases.pricing_provenance(no_time).contains("unspecified"),
    msg="unspecified update time",
  )
}

///|
test "price_per_1k conversion is the documented micro-USD projection" {
  assert_true(
    @usecases.price_per_1k_of_micro_usd_per_million(0L) == 0.0,
    msg="zero price",
  )
  let p = @usecases.price_per_1k_of_micro_usd_per_million(10_000_000L)
  assert_true(p > 0.0099 && p < 0.0101, msg="10 USD/M -> 0.01 USD/1k")
  let q = @usecases.price_per_1k_of_micro_usd_per_million(1_000_000L)
  assert_true(q > 0.00099 && q < 0.00101, msg="1 USD/M -> 0.001 USD/1k")
}
