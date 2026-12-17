// User-maintained price table: parsing, scaffolding and mutation (task-7,
// product-spec §6.5 / §10.2).
//
// The table is a SEPARATE user-maintained file (.moonwiki/pricing.toml by
// default). It is not the untrusted repository .moonwiki.toml: a pricing key in
// the repository config is always ignored (see project_config.mbt). This module
// never ships or guesses a price: an absent table / model is a deterministic
// error, and the CLI tells the user to run "mw config pricing init".
//
// Schema (product-spec §6.5, the user-visible spelling):
//
//   updated_at = "1780000000000"            # optional provenance (epoch ms)
//   [models."<model-name>"]
//   input_usd_per_million = 0.15
//   output_usd_per_million = 0.60
//
// Internally prices are integer micro-USD per million tokens (exact); the CLI
// prints them back as USD so the documented schema stays authoritative.
//
// All I/O goes through the injected FileSystem trait; no network, no model call.

///|
/// Result of loading the user price table.
pub(all) struct PricingLoad {
  /// True when a price-table file exists at the requested path.
  present : Bool
  /// Parsed table (None when absent / unreadable).
  table : @session.PricingTable?
  warnings : Array[String]
}

///|
/// The documented price-table template (product-spec §6.5 schema). Safe to
/// commit? NO -- the header says the file is user-maintained and should be kept
/// out of version control (mw init adds it to the .gitignore suggestion).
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
/// The parent directory of a forward-slash relative path (None for a top-level
/// file).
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
/// The model name of a [models."<name>"] header, or None for any other section.
fn pricing_section_model(line : String) -> String? {
  let n = line.length()
  if n < 2 || line.at(0) != '[' || line.at(n - 1) != ']' {
    return None
  }
  let inner = pc_trim(line[1:n - 1].to_owned())
  if !inner.has_prefix("models.") {
    return None
  }
  let rest = pc_trim(inner[7:].to_owned())
  Some(pc_strip_quotes(rest))
}

///|
/// Parsed rows of a price table (order preserved). Prices are micro-USD per
/// million tokens; a row is only kept when both prices are present and valid.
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
/// Parse the price-table text into rows. The parser accepts the documented
/// subset (section headers, key = scalar, comments); malformed lines produce a
/// warning (line number only, never the content) and are skipped.
fn pricing_parse_rows(text : String) -> (PricingRows, Array[String]) {
  let rows = pricing_rows_new()
  let warnings : Array[String] = []
  let mut section_model : String? = None
  let mut row_index : Int32 = -1
  let mut updated_at = ""
  let has_input : Array[Bool] = []
  let has_output : Array[Bool] = []
  let mut line_no = 0
  for raw in text.split("\n") {
    line_no = line_no + 1
    let line = pc_trim(pc_strip_comment(raw.to_owned()))
    if line.length() == 0 {
      continue
    }
    let header = line.length() >= 2 &&
      line.at(0) == '[' &&
      line.at(line.length() - 1) == ']'
    if header {
      match pricing_section_model(line) {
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
      continue
    }
    let pos = match pc_find_eq(line) {
      Some(p) => p
      None => -1
    }
    if pos < 0 {
      warnings.push(
        "invalid pricing line " +
        line_no.to_string() +
        " ignored (expected [models.\"name\"] or key = value)",
      )
      continue
    }
    let raw_key = pc_trim(line[0:pos].to_owned())
    let key = pc_strip_quotes(raw_key)
    let value = pc_value(line[pos + 1:].to_owned())
    match section_model {
      None =>
        if key == "updated_at" {
          updated_at = value
        } else if key == "schema" || key == "version" {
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
          warnings.push("unknown key ignored in price block for model " + model)
        }
      }
    }
  }
  // Drop incomplete rows (a model needs both prices to be usable) so a
  // half-configured table can never produce a wrong budget.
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
/// Build a PricingTable from parsed rows (validating every row).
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
/// Parse price-table text for a given provenance path.
pub fn parse_pricing_toml(path : String, text : String) -> PricingLoad {
  let (rows, warnings) = pricing_parse_rows(text)
  let table = pricing_table_of(path, rows)
  // Duplicate model blocks make lookups ambiguous: warn explicitly (the lookup
  // helper returns None for duplicates instead of guessing one price).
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
/// Load the user price table through the injected file system. A missing file is
/// not an error (present = false); an unreadable file is reported as a warning.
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
/// Render a canonical price table (used by "config pricing set"). The render is
/// deterministic: a fixed header, the provenance line, then one block per model
/// in the caller order.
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
/// Validate a model id before it is written into a TOML table header. Rejects
/// quotes / control characters so a model name can never inject TOML.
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

// ---------------------------------------------------------------------------
// "mw config pricing init | set | list"
// ---------------------------------------------------------------------------

///|
/// Scaffold the user price table. Never overwrites an existing file (idempotent
/// init with an explicit message).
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
/// Add or replace one model price row and refresh the provenance timestamp.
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
/// Parse the existing table for mutation. A malformed existing file is an
/// error here (overwriting it silently would destroy user data).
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
/// Replace the row of an existing model or append a new one (stable order).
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
        // Drop a duplicate block so the resulting table is unambiguous.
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
/// List the parsed price table (source, provenance, one line per model).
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
/// Run one "config pricing" subcommand (init / set / list).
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
