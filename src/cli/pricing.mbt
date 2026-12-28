///|
pub(all) struct PricingLoad {
  present : Bool
  table : @session.PricingTable?
  warnings : Array[String]
}

///|
pub fn pricing_template() -> String {
  let mut out = "# MoonWiki user-maintained price table (product-spec §6.5).\n"
  out = out + "#\n"
  out = out +
    "# KEEP THIS FILE OUT OF VERSION CONTROL: it is user-maintained, not part of\n"
  out = out +
    "# the repository. MoonWiki ships no prices and does not guarantee accuracy.\n"
  out = out + "#\n"
  out = out + "# One block per model; prices are USD per one million tokens:\n"
  out = out + "#   [models.\"<model-name>\"]\n"
  out = out + "#   input_usd_per_million = 0.15\n"
  out = out + "#   output_usd_per_million = 0.60\n"
  out = out + "#\n"
  out = out + "# Add/update a model with:\n"
  out = out +
    "#   mw config pricing set <model> <input_usd_per_million> <output_usd_per_million>\n"
  out = out + "\n"
  out = out + "updated_at = \"\"\n"
  out
}

///|
fn pricing_parent_dir(path : String) -> String? {
  let mut last = -1
  let mut i = 0
  for c in path {
    if c == '/' {
      last = i
    }
    i = i + 1
  }
  if last <= 0 {
    None
  } else {
    Some(path[0:last].to_owned())
  }
}

///|
fn pricing_section_model(section : String) -> String? {
  let inner = pc_trim(section)
  if !inner.has_prefix("models.") {
    return None
  }
  let rest = pc_trim(inner[7:].to_owned())
  let n = rest.length()
  if n >= 2 &&
    (
      (rest.at(0) == '"' && rest.at(n - 1) == '"') ||
      (rest.at(0) == '\'' && rest.at(n - 1) == '\'')
    ) {
    Some(rest[1:n - 1].to_owned())
  } else {
    Some(rest)
  }
}

///|
priv struct PricingRows {
  updated_at : String
  names : Array[String]
  inputs : Array[Int64]
  outputs : Array[Int64]
}

///|
fn pricing_rows_new() -> PricingRows {
  PricingRows::{ updated_at: "", names: [], inputs: [], outputs: [], }
}

///|
fn pricing_parse_rows(text : String) -> (PricingRows, Array[String]) {
  let rows = pricing_rows_new()
  let warnings : Array[String] = []
  let events = match @session.parse_toml_events(text) {
    Ok(values) => values
    Err(message) => {
      warnings.push("invalid pricing TOML ignored (" + message + ")")
      return (rows, warnings)
    }
  }
  let mut section_model : String? = None
  let mut row_index : Int32 = -1
  let mut updated_at = ""
  let has_input : Array[Bool] = []
  let has_output : Array[Bool] = []
  for event in events {
    match event {
      @session.TomlTableViewItem(table) =>
        if table.array_table {
          section_model = None
          row_index = -1
        } else {
          match pricing_section_model(table.name) {
            Some(model) => {
              section_model = Some(model)
              rows.names.push(model)
              rows.inputs.push(0L)
              rows.outputs.push(0L)
              has_input.push(false)
              has_output.push(false)
              row_index = row_index + 1
            }
            None => {
              section_model = None
              row_index = -1
            }
          }
        }
      @session.TomlEntryViewItem(entry) => {
        let key = entry.key
        let value = match entry.kind {
          "array" => ""
          _ => entry.text
        }
        match section_model {
          None =>
            if entry.section.length() == 0 && key == "updated_at" {
              updated_at = value
            } else if entry.section.length() == 0 &&
              (key == "schema" || key == "version") {
              ()
            } else {
              warnings.push("unknown pricing key ignored: " + key)
            }
          Some(model) => {
            if row_index < 0 || row_index >= rows.names.length() {
              continue
            }
            if key == "input_usd_per_million" {
              match @session.parse_usd_micros(value) {
                Ok(micros) => {
                  rows.inputs[row_index] = micros
                  has_input[row_index] = true
                }
                Err(_) =>
                  warnings.push(
                    "invalid input_usd_per_million for model " +
                    model +
                    " (expected a non-negative decimal USD amount)",
                  )
              }
            } else if key == "output_usd_per_million" {
              match @session.parse_usd_micros(value) {
                Ok(micros) => {
                  rows.outputs[row_index] = micros
                  has_output[row_index] = true
                }
                Err(_) =>
                  warnings.push(
                    "invalid output_usd_per_million for model " +
                    model +
                    " (expected a non-negative decimal USD amount)",
                  )
              }
            } else {
              warnings.push(
                "unknown key ignored in price block for model " + model,
              )
            }
          }
        }
      }
    }
  }
  let complete_names : Array[String] = []
  let complete_inputs : Array[Int64] = []
  let complete_outputs : Array[Int64] = []
  let mut i = 0
  while i < rows.names.length() {
    if has_input[i] && has_output[i] {
      complete_names.push(rows.names[i])
      complete_inputs.push(rows.inputs[i])
      complete_outputs.push(rows.outputs[i])
    } else {
      warnings.push(
        "price block for model " +
        rows.names[i] +
        " ignored: both input_usd_per_million and output_usd_per_million are required",
      )
    }
    i = i + 1
  }
  let done = PricingRows::{
    updated_at,
    names: complete_names,
    inputs: complete_inputs,
    outputs: complete_outputs,
  }
  (done, warnings)
}

///|
fn pricing_table_of(
  source : String,
  rows : PricingRows,
) -> @session.PricingTable {
  let prices : Array[@session.ModelPrice] = []
  let mut i = 0
  while i < rows.names.length() {
    match
      @session.make_model_price(rows.names[i], rows.inputs[i], rows.outputs[i]) {
      Ok(price) => prices.push(price)
      Err(_) => ()
    }
    i = i + 1
  }
  @session.make_pricing_table(source, rows.updated_at, prices)
}

///|
pub fn parse_pricing_toml(path : String, text : String) -> PricingLoad {
  let (rows, warnings) = pricing_parse_rows(text)
  let table = pricing_table_of(path, rows)
  let names = @session.pricing_model_names(table)
  let mut i = 0
  while i < names.length() {
    let mut j = i + 1
    while j < names.length() {
      if names[i] == names[j] {
        warnings.push(
          "duplicate price block for model " +
          names[i] +
          "; --max-cost lookups for it will fail until one block is removed",
        )
      }
      j = j + 1
    }
    i = i + 1
  }
  PricingLoad::{ present: true, table: Some(table), warnings, }
}

///|
pub fn[FS : FileSystem] load_pricing_table(
  fs : FS,
  path : String,
) -> PricingLoad {
  match fs.read_file(path) {
    Ok(text) => parse_pricing_toml(path, text)
    Err(NotFound) => PricingLoad::{ present: false, table: None, warnings: [], }
    Err(_) =>
      PricingLoad::{
        present: true,
        table: None,
        warnings: [
          "could not read " +
          path +
          " (check permissions; --max-cost is refused until it is readable)",
        ],
      }
  }
}

///|
fn render_pricing_table(rows : PricingRows) -> String {
  let mut out = "# MoonWiki user-maintained price table (product-spec §6.5).\n" +
    "# Keep this file out of version control. Prices are USD per one million tokens.\n" +
    "\n" +
    "updated_at = " +
    json_string(rows.updated_at) +
    "\n"
  let mut i = 0
  while i < rows.names.length() {
    out = out +
      "\n[models." +
      json_string(rows.names[i]) +
      "]\ninput_usd_per_million = " +
      @session.format_micro_usd(rows.inputs[i]) +
      "\noutput_usd_per_million = " +
      @session.format_micro_usd(rows.outputs[i]) +
      "\n"
    i = i + 1
  }
  out
}

///|
pub fn validate_pricing_model_name(model : String) -> Result[Unit, String] {
  if model.length() == 0 {
    return Err("model name must not be empty")
  }
  for c in model {
    let code = c.to_int()
    if code == 34 || code == 92 || code < 32 {
      return Err(
        "model name must not contain quotes, backslashes or control characters",
      )
    }
  }
  Ok(())
}

///|
fn[FS : FileSystem] pricing_init(
  f : ConfigFlags,
  fs : FS,
  io : Stdio,
) -> CliOutcome {
  if fs.exists(f.pricing_path) {
    io.out(
      "price table already exists at " +
      f.pricing_path +
      " (not overwritten; use mw config pricing set to modify it)",
    )
    return Ok
  }
  match pricing_parent_dir(f.pricing_path) {
    Some(dir) =>
      match fs.mkdir_p(dir) {
        Err(e) => return fs_fail(e, io)
        Ok(_) => ()
      }
    None => ()
  }
  match fs.write_file(f.pricing_path, pricing_template()) {
    Err(e) => return fs_fail(e, io)
    Ok(_) => ()
  }
  io.out("initialized user price table at " + f.pricing_path)
  io.out(
    "add prices with: mw config pricing set <model> <input_usd_per_million> <output_usd_per_million>",
  )
  io.out(
    "note: the price table is user-maintained; keep it out of version control",
  )
  Ok
}

///|
fn[FS : FileSystem] pricing_set(
  f : ConfigFlags,
  fs : FS,
  io : Stdio,
) -> CliOutcome {
  let model = match f.pricing_model {
    Some(m) => m
    None =>
      return report_cli_outcome(
        ArgError("config pricing set requires a model name"),
        io,
      )
  }
  match validate_pricing_model_name(model) {
    Err(msg) => return report_cli_outcome(ArgError(msg), io)
    Ok(_) => ()
  }
  let input_raw = match f.pricing_input {
    Some(v) => v
    None =>
      return report_cli_outcome(
        ArgError("config pricing set requires an input price"),
        io,
      )
  }
  let output_raw = match f.pricing_output {
    Some(v) => v
    None =>
      return report_cli_outcome(
        ArgError("config pricing set requires an output price"),
        io,
      )
  }
  let input_micros = match @session.parse_usd_micros(input_raw) {
    Ok(m) => m
    Err(msg) =>
      return report_cli_outcome(
        ArgError("input_usd_per_million " + msg + " (USD per million tokens)"),
        io,
      )
  }
  let output_micros = match @session.parse_usd_micros(output_raw) {
    Ok(m) => m
    Err(msg) =>
      return report_cli_outcome(
        ArgError("output_usd_per_million " + msg + " (USD per million tokens)"),
        io,
      )
  }
  let existing = match fs.read_file(f.pricing_path) {
    Ok(text) => text
    Err(NotFound) => ""
    Err(e) => return fs_fail(e, io)
  }
  let rows = match pricing_existing_rows(existing) {
    Ok(r) => r
    Err(msg) => return report_cli_outcome(ArgError(msg), io)
  }
  let updated_at = @env.now().to_string()
  let next_rows = pricing_upsert_rows(rows, model, input_micros, output_micros)
  match pricing_parent_dir(f.pricing_path) {
    Some(dir) =>
      match fs.mkdir_p(dir) {
        Err(e) => return fs_fail(e, io)
        Ok(_) => ()
      }
    None => ()
  }
  let rendered = render_pricing_table({ ..next_rows, updated_at, })
  match fs.write_file(f.pricing_path, rendered) {
    Err(e) => return fs_fail(e, io)
    Ok(_) => ()
  }
  let input_usd = @session.format_micro_usd(input_micros)
  let output_usd = @session.format_micro_usd(output_micros)
  if f.json {
    io.out(
      json_object([
        ("kind", json_string("config")),
        ("action", json_string("pricing-set")),
        ("source", json_string(f.pricing_path)),
        ("model", json_string(model)),
        ("input_usd_per_million", json_string(input_usd)),
        ("output_usd_per_million", json_string(output_usd)),
        ("updated_at", json_string(updated_at)),
      ]),
    )
  } else {
    io.out("set model " + model + ": input_usd_per_million = " + input_usd)
    io.out("                    output_usd_per_million = " + output_usd)
    io.out("price table: " + f.pricing_path + " updated_at = " + updated_at)
  }
  Ok
}

///|
fn pricing_existing_rows(text : String) -> Result[PricingRows, String] {
  if text.length() == 0 {
    return Ok(pricing_rows_new())
  }
  let (rows, warnings) = pricing_parse_rows(text)
  if warnings.length() > 0 {
    return Err(
      "existing price table has problems (fix it or remove the file): " +
      warnings[0],
    )
  }
  Ok(rows)
}

///|
fn pricing_upsert_rows(
  rows : PricingRows,
  model : String,
  input_micros : Int64,
  output_micros : Int64,
) -> PricingRows {
  let names : Array[String] = []
  let inputs : Array[Int64] = []
  let outputs : Array[Int64] = []
  let mut replaced = false
  let mut i = 0
  while i < rows.names.length() {
    if rows.names[i] == model {
      if replaced {
        i = i + 1
        continue
      }
      replaced = true
      names.push(model)
      inputs.push(input_micros)
      outputs.push(output_micros)
    } else {
      names.push(rows.names[i])
      inputs.push(rows.inputs[i])
      outputs.push(rows.outputs[i])
    }
    i = i + 1
  }
  if !replaced {
    names.push(model)
    inputs.push(input_micros)
    outputs.push(output_micros)
  }
  PricingRows::{ updated_at: rows.updated_at, names, inputs, outputs, }
}

///|
fn[FS : FileSystem] pricing_list(
  f : ConfigFlags,
  fs : FS,
  io : Stdio,
) -> CliOutcome {
  let load = load_pricing_table(fs, f.pricing_path)
  for warning in load.warnings {
    io.err("warning: pricing: " + warning)
  }
  if !load.present {
    return report_cli_outcome(
      ArgError(
        "no price table at " +
        f.pricing_path +
        "; run mw config pricing init first",
      ),
      io,
    )
  }
  let table = match load.table {
    Some(t) => t
    None =>
      return report_cli_outcome(
        ArgError("price table at " + f.pricing_path + " could not be parsed"),
        io,
      )
  }
  let models = @session.pricing_model_names(table)
  if f.json {
    let model_entries : Array[String] = []
    for name in models {
      match @session.pricing_find(table, name) {
        Some(row) =>
          model_entries.push(
            json_object([
              ("model", json_string(row.model)),
              (
                "input_usd_per_million",
                json_string(
                  @session.format_micro_usd(row.input_micro_usd_per_million),
                ),
              ),
              (
                "output_usd_per_million",
                json_string(
                  @session.format_micro_usd(row.output_micro_usd_per_million),
                ),
              ),
            ]),
          )
        None => ()
      }
    }
    io.out(
      json_object([
        ("kind", json_string("config")),
        ("action", json_string("pricing-list")),
        ("source", json_string(table.source)),
        ("updated_at", json_string(table.updated_at)),
        ("models", "[" + join_array_strings(model_entries) + "]"),
      ]),
    )
  } else {
    io.out("source: " + table.source)
    let updated = if table.updated_at.length() == 0 {
      "unspecified"
    } else {
      table.updated_at
    }
    io.out("updated_at: " + updated)
    if models.length() == 0 {
      io.out(
        "models: (none) add one with mw config pricing set <model> <input_usd_per_million> <output_usd_per_million>",
      )
    } else {
      for name in models {
        match @session.pricing_find(table, name) {
          Some(row) =>
            io.out(
              "model " +
              row.model +
              ": input_usd_per_million = " +
              @session.format_micro_usd(row.input_micro_usd_per_million) +
              ", output_usd_per_million = " +
              @session.format_micro_usd(row.output_micro_usd_per_million),
            )
          None => ()
        }
      }
    }
  }
  Ok
}

///|
fn join_array_strings(items : Array[String]) -> String {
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
fn report_cli_outcome(c : CliOutcome, io : Stdio) -> CliOutcome {
  match c {
    ArgError(message) => io.err("error: " + message)
    _ => ()
  }
  c
}

///|
pub fn[FS : FileSystem] run_config_pricing(
  f : ConfigFlags,
  fs : FS,
  io : Stdio,
) -> CliOutcome {
  if f.pricing_action == "init" {
    pricing_init(f, fs, io)
  } else if f.pricing_action == "set" {
    pricing_set(f, fs, io)
  } else if f.pricing_action == "list" {
    pricing_list(f, fs, io)
  } else {
    report_cli_outcome(
      ArgError("unknown config pricing subcommand: " + f.pricing_action),
      io,
    )
  }
}
