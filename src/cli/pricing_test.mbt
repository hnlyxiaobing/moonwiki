// L0 tests for the user-maintained price table commands (task-7,
// product-spec §6.5 / §10.2). Blackbox: @cli.* + the in-memory FakeFileSystem;
// no network, no model, no real disk.

///|
fn pt_table_of(load : @cli.PricingLoad) -> @session.PricingTable {
  match load.table {
    Some(table) => table
    None => abort("expected a parsed pricing table")
  }
}

///|
fn pt_micros_of(table : @session.PricingTable, model : String) -> Int64 {
  match @session.pricing_find(table, model) {
    Some(row) => row.input_micro_usd_per_million
    None => abort("expected a price row for " + model)
  }
}

///|
test "parse_pricing_toml accepts the product-spec §6.5 schema" {
  let text = "updated_at = \"1780000000000\"\n" +
    "\n" +
    "[models.\"model-a\"]\n" +
    "input_usd_per_million = 0.15\n" +
    "output_usd_per_million = 0.60\n" +
    "\n" +
    "[models.\"model-b\"]\n" +
    "input_usd_per_million = 2\n" +
    "output_usd_per_million = 8\n"
  let load = @cli.parse_pricing_toml(".moonwiki/pricing.toml", text)
  assert_true(load.present, msg="present")
  assert_true(load.warnings.length() == 0, msg="clean parse")
  let table = pt_table_of(load)
  let names = @session.pricing_model_names(table)
  assert_true(names.length() == 2, msg="two models")
  assert_true(names[0] == "model-a", msg="order preserved")
  assert_true(names[1] == "model-b", msg="order preserved")
  assert_true(
    pt_micros_of(table, "model-a") == 150_000L,
    msg="0.15 USD/M parsed exactly",
  )
  let row = match @session.pricing_find(table, "model-a") {
    Some(r) => r
    None => abort("model-a row")
  }
  assert_true(
    row.output_micro_usd_per_million == 600_000L,
    msg="0.60 USD/M parsed exactly",
  )
  assert_true(
    table.updated_at == "1780000000000",
    msg="provenance update time kept",
  )
  let provenance = @session.pricing_provenance(table)
  assert_true(
    str_contains(provenance, ".moonwiki/pricing.toml"),
    msg="provenance source",
  )
  assert_true(
    str_contains(provenance, "1780000000000"),
    msg="provenance updated_at",
  )
}

///|
test "incomplete / invalid price rows are dropped with warnings" {
  let missing_output = "[models.\"m\"]\ninput_usd_per_million = 0.15\n"
  let load = @cli.parse_pricing_toml("p", missing_output)
  let table = pt_table_of(load)
  assert_true(
    @session.pricing_model_names(table).length() == 0,
    msg="incomplete row dropped",
  )
  assert_true(load.warnings.length() >= 1, msg="incomplete row warns")
  assert_true(
    @session.pricing_find(table, "m") == None,
    msg="incomplete row unusable",
  )
  let bad_amount = "[models.\"m\"]\ninput_usd_per_million = \"abc\"\noutput_usd_per_million = 1\n"
  let load2 = @cli.parse_pricing_toml("p", bad_amount)
  let table2 = pt_table_of(load2)
  assert_true(
    @session.pricing_model_names(table2).length() == 0,
    msg="invalid amount row dropped",
  )
  assert_true(load2.warnings.length() >= 1, msg="invalid amount warns")
  // Unknown keys are reported but never fail the whole table.
  let unknown_key = "[models.\"m\"]\ninput_usd_per_million = 1\noutput_usd_per_million = 1\ncolor = \"red\"\n"
  let load3 = @cli.parse_pricing_toml("p", unknown_key)
  assert_true(load3.warnings.length() >= 1, msg="unknown key warns")
  assert_true(
    @session.pricing_model_names(pt_table_of(load3)).length() == 1,
    msg="valid row still kept",
  )
}

///|
test "pricing template uses the product-spec usd_per_million schema" {
  let template = @cli.pricing_template()
  assert_true(
    str_contains(template, "input_usd_per_million"),
    msg="input schema key",
  )
  assert_true(
    str_contains(template, "output_usd_per_million"),
    msg="output schema key",
  )
  assert_true(
    str_contains(template, "[models."),
    msg="models section documented",
  )
  assert_true(str_contains(template, "updated_at"), msg="provenance documented")
  assert_true(
    !str_contains(template, "cents_per_1k"),
    msg="legacy cents_per_1k schema removed",
  )
}

///|
test "config pricing init scaffolds the table and is idempotent" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, out, _err) = @cli.capturing_stdio()
  let outcome = @cli.run_config_pricing_fake(
    must_config(["mw", "config", "pricing", "init"]),
    fs,
    io,
  )
  assert_true(@cli.exit_code_of(outcome) == 0, msg="init -> exit 0")
  let mut found = false
  let mut content = ""
  for (path, text) in files {
    if path == ".moonwiki/pricing.toml" {
      found = true
      content = text
    }
  }
  assert_true(found, msg="pricing.toml written")
  assert_true(
    str_contains(content, "input_usd_per_million"),
    msg="template carries the spec schema",
  )
  assert_true(
    any_contains(out, "initialized user price table"),
    msg="init stdout",
  )
  // Second init never overwrites and says so explicitly.
  let (io2, out2, _err2) = @cli.capturing_stdio()
  let second = @cli.run_config_pricing_fake(
    must_config(["mw", "config", "pricing", "init"]),
    fs,
    io2,
  )
  assert_true(@cli.exit_code_of(second) == 0, msg="idempotent init -> exit 0")
  assert_true(
    any_contains(out2, "not overwritten"),
    msg="existing table reported as skipped",
  )
  let mut unchanged = false
  for (path, text) in files {
    if path == ".moonwiki/pricing.toml" {
      unchanged = text == content
    }
  }
  assert_true(unchanged, msg="existing table content unchanged")
}

///|
test "config pricing set writes, replaces and keeps the table usable" {
  let (fs, _files, _dirs) = @cli.fake_file_system()
  let (io, _out, _err) = @cli.capturing_stdio()
  let _ = @cli.run_config_pricing_fake(
    must_config(["mw", "config", "pricing", "init"]),
    fs,
    io,
  )
  // Add a new model.
  let (io1, out1, _e1) = @cli.capturing_stdio()
  let set1 = @cli.run_config_pricing_fake(
    must_config(["mw", "config", "pricing", "set", "model-a", "0.15", "0.60"]),
    fs,
    io1,
  )
  assert_true(@cli.exit_code_of(set1) == 0, msg="set -> exit 0")
  assert_true(
    any_contains(out1, "input_usd_per_million = 0.15"),
    msg="set reports the canonical schema",
  )
  let load1 = @cli.load_pricing_table_fake(fs, ".moonwiki/pricing.toml")
  assert_true(
    pt_micros_of(pt_table_of(load1), "model-a") == 150_000L,
    msg="price persisted exactly",
  )
  // Replace the same model: exactly one row remains.
  let (io2, _out2, _e2) = @cli.capturing_stdio()
  let set2 = @cli.run_config_pricing_fake(
    must_config(["mw", "config", "pricing", "set", "model-a", "1", "2"]),
    fs,
    io2,
  )
  assert_true(@cli.exit_code_of(set2) == 0, msg="replace -> exit 0")
  let load2 = @cli.load_pricing_table_fake(fs, ".moonwiki/pricing.toml")
  let table2 = pt_table_of(load2)
  assert_true(
    @session.pricing_model_names(table2).length() == 1,
    msg="replace keeps one row",
  )
  assert_true(
    pt_micros_of(table2, "model-a") == 1_000_000L,
    msg="replaced value persisted",
  )
  // Add a second model; list shows both.
  let (io3, _out3, _e3) = @cli.capturing_stdio()
  let _ = @cli.run_config_pricing_fake(
    must_config(["mw", "config", "pricing", "set", "model-b", "0.5", "0.5"]),
    fs,
    io3,
  )
  let (io4, out4, _e4) = @cli.capturing_stdio()
  let list = @cli.run_config_pricing_fake(
    must_config(["mw", "config", "pricing", "list"]),
    fs,
    io4,
  )
  assert_true(@cli.exit_code_of(list) == 0, msg="list -> exit 0")
  assert_true(any_contains(out4, "model-a"), msg="list names model-a")
  assert_true(any_contains(out4, "model-b"), msg="list names model-b")
  assert_true(
    any_contains(out4, "source: .moonwiki/pricing.toml"),
    msg="list reports provenance source",
  )
  assert_true(any_contains(out4, "updated_at: "), msg="list reports updated_at")
}

///|
test "config pricing set refuses invalid prices / model names (exit 2)" {
  let (fs, _files, _dirs) = @cli.fake_file_system()
  let cases : Array[Array[String]] = [
    ["mw", "config", "pricing", "set", "m", "abc", "1"],
    ["mw", "config", "pricing", "set", "m", "1", "abc"],
    ["mw", "config", "pricing", "set", "bad\"name", "1", "1"],
    ["mw", "config", "pricing", "set", "m", "1.1234567", "1"],
    ["mw", "config", "pricing", "set", "m", "1e3", "1"],
  ]
  // A negative amount starts with '-' and is a lexical arg error (exit 2) at
  // the parser, so it can never reach the price parser.
  match @cli.parse_args(["mw", "config", "pricing", "set", "m", "-1", "1"]) {
    Err(_) => ()
    Ok(_) => abort("negative price is a lexical arg error")
  }
  for args in cases {
    let (io, _out, _err) = @cli.capturing_stdio()
    let outcome = @cli.run_config_pricing_fake(must_config(args), fs, io)
    assert_true(
      @cli.exit_code_of(outcome) == 2,
      msg="invalid pricing set -> exit 2: " + args[5],
    )
  }
  // Parsing rejects a set without the three positionals.
  match @cli.parse_args(["mw", "config", "pricing", "set", "m", "1"]) {
    Err(_) => ()
    Ok(_) => abort("pricing set without output price must be a parse error")
  }
  match @cli.parse_args(["mw", "config", "pricing", "nuke"]) {
    Err(_) => ()
    Ok(_) => abort("unknown pricing subcommand must be a parse error")
  }
}

///|
test "config pricing list without a table is an actionable error (exit 2)" {
  let (fs, _files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_config_pricing_fake(
    must_config(["mw", "config", "pricing", "list"]),
    fs,
    io,
  )
  assert_true(@cli.exit_code_of(outcome) == 2, msg="absent table -> exit 2")
  assert_true(
    pc_err_contains(err, "pricing init"),
    msg="error points at config pricing init",
  )
  // run_config dispatches the pricing action the same way.
  let (io2, _out2, _err2) = @cli.capturing_stdio()
  let via_config = @cli.run_config_fake(
    must_config(["mw", "config", "pricing", "list"]),
    fs,
    io2,
  )
  assert_true(@cli.exit_code_of(via_config) == 2, msg="run_config dispatch")
}

///|
test "config pricing init supports an explicit --pricing-path" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, _err) = @cli.capturing_stdio()
  let flags = must_config([
    "mw", "config", "pricing", "init", "--pricing-path", ".moonwiki/custom-pricing.toml",
  ])
  let outcome = @cli.run_config_pricing_fake(flags, fs, io)
  assert_true(@cli.exit_code_of(outcome) == 0, msg="custom path init")
  let mut found = false
  for (path, _text) in files {
    if path == ".moonwiki/custom-pricing.toml" {
      found = true
    }
  }
  assert_true(found, msg="custom path written")
}
