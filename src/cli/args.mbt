// Argument parsing (product-spec §6.1/§6.2/§6.3/§6.5). Pure: returns a Command
// or an error string; the caller maps the error to exit code 2. No business
// rules live here -- only lexical parsing and the usage text.

///|
/// Parsed CLI invocation. Session-backed commands + version/help are wired in
/// M1; the remaining commands (init/search/index/config/doctor) land in M2.
pub enum Command {
  Version
  Help
  Generate(GenerateFlags)
  Update(UpdateFlags)
}

///|
/// Flags for `generate` (product-spec §6.2). Fields that the frozen
/// api:session@v2 contract cannot apply from primitives (budget / scope /
/// source-links -- their value types live in core/app and expose no primitive
/// setters) are parsed for forward compatibility but stay at
/// GenerateOptions defaults; this is a documented deviation in report.md.
pub struct GenerateFlags {
  source : String?
  out : String
  lang : String
  dry_run : Bool
  model : String
  provider : String
  json : Bool
  verbose : Bool
  allow_partial : Bool
  subdir : String
  max_pages : String?
  max_tokens : String?
  max_cost : String?
  scope : String?
  source_links : String?
}

///|
pub struct UpdateFlags {
  source : String?
  snapshot : String?
  lang : String
  dry_run : Bool
  model : String
  provider : String
  json : Bool
  verbose : Bool
  allow_partial : Bool
  subdir : String
}

///|
fn is_flag(a : String) -> Bool {
  a.has_prefix("-")
}

///|
fn take_value(
  argv : Array[String],
  i : Int32,
  flag : String,
) -> Result[String, String] {
  if i + 1 >= argv.length() {
    return Err(flag + " requires a value")
  }
  let v = argv[i + 1]
  if is_flag(v) {
    return Err(flag + " requires a value, got flag " + v)
  }
  Ok(v)
}

///|
/// Parse the raw argv (including argv[0] = program path).
pub fn parse_args(argv : Array[String]) -> Result[Command, String] {
  let n = argv.length()
  let mut i : Int32 = 1
  let mut json = false
  let mut verbose = false
  while i < n {
    let a = argv[i]
    if a == "--json" {
      json = true
    } else if a == "--verbose" {
      verbose = true
    } else if a == "--help" || a == "-h" || a == "help" {
      return Ok(Help)
    } else if a == "--version" || a == "-v" || a == "version" {
      return Ok(Version)
    } else {
      break
    }
    i = i + 1
  }
  if i >= n {
    return Ok(Help)
  }
  let sub = argv[i]
  i = i + 1
  if sub == "generate" {
    parse_generate(argv, i, json, verbose)
  } else if sub == "update" {
    parse_update(argv, i, json, verbose)
  } else {
    Err("unknown command: " + sub)
  }
}

///|
fn parse_generate(
  argv : Array[String],
  start : Int32,
  json : Bool,
  verbose : Bool,
) -> Result[Command, String] {
  let mut source : String? = None
  let mut out = "wiki"
  let mut lang = "zh"
  let mut dry_run = false
  let mut model = ""
  let mut provider = ""
  let mut allow_partial = false
  let mut subdir = ""
  let mut max_pages : String? = None
  let mut max_tokens : String? = None
  let mut max_cost : String? = None
  let mut scope : String? = None
  let mut source_links : String? = None
  let n = argv.length()
  let mut i = start
  while i < n {
    let a = argv[i]
    if !is_flag(a) {
      match source {
        None => source = Some(a)
        Some(_) => return Err("unexpected positional argument: " + a)
      }
    } else if a == "--out" {
      match take_value(argv, i, "--out") {
        Ok(v) => out = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--lang" {
      match take_value(argv, i, "--lang") {
        Ok(v) => lang = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--model" {
      match take_value(argv, i, "--model") {
        Ok(v) => model = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--provider" {
      match take_value(argv, i, "--provider") {
        Ok(v) => provider = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--subdir" {
      match take_value(argv, i, "--subdir") {
        Ok(v) => subdir = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--max-pages" {
      match take_value(argv, i, "--max-pages") {
        Ok(v) => max_pages = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--max-tokens" {
      match take_value(argv, i, "--max-tokens") {
        Ok(v) => max_tokens = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--max-cost" {
      match take_value(argv, i, "--max-cost") {
        Ok(v) => max_cost = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--scope" {
      match take_value(argv, i, "--scope") {
        Ok(v) => scope = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--source-links" {
      match take_value(argv, i, "--source-links") {
        Ok(v) => source_links = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--dry-run" {
      dry_run = true
    } else if a == "--allow-partial" {
      allow_partial = true
    } else if a == "--json" || a == "--verbose" {
      ()
    } else {
      return Err("unknown flag for generate: " + a)
    }
    i = i + 1
  }
  let flags = GenerateFlags::{
    source,
    out,
    lang,
    dry_run,
    model,
    provider,
    json,
    verbose,
    allow_partial,
    subdir,
    max_pages,
    max_tokens,
    max_cost,
    scope,
    source_links,
  }
  Ok(Generate(flags))
}

///|
fn parse_update(
  argv : Array[String],
  start : Int32,
  json : Bool,
  verbose : Bool,
) -> Result[Command, String] {
  let mut source : String? = None
  let mut snapshot : String? = None
  let mut lang = "zh"
  let mut dry_run = false
  let mut model = ""
  let mut provider = ""
  let mut allow_partial = false
  let mut subdir = ""
  let n = argv.length()
  let mut i = start
  while i < n {
    let a = argv[i]
    if !is_flag(a) {
      match source {
        None => source = Some(a)
        Some(_) => return Err("unexpected positional argument: " + a)
      }
    } else if a == "--snapshot" {
      match take_value(argv, i, "--snapshot") {
        Ok(v) => snapshot = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--lang" {
      match take_value(argv, i, "--lang") {
        Ok(v) => lang = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--model" {
      match take_value(argv, i, "--model") {
        Ok(v) => model = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--provider" {
      match take_value(argv, i, "--provider") {
        Ok(v) => provider = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--subdir" {
      match take_value(argv, i, "--subdir") {
        Ok(v) => subdir = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--dry-run" {
      dry_run = true
    } else if a == "--allow-partial" {
      allow_partial = true
    } else if a == "--json" || a == "--verbose" {
      ()
    } else {
      return Err("unknown flag for update: " + a)
    }
    i = i + 1
  }
  let flags = UpdateFlags::{
    source,
    snapshot,
    lang,
    dry_run,
    model,
    provider,
    json,
    verbose,
    allow_partial,
    subdir,
  }
  Ok(Update(flags))
}
