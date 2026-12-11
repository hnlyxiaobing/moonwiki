// Small JSON serialization helpers for the L3 evaluation reports.
//
// Reports are emitted as single-line JSON objects (NDJSON) so a harness can
// grep fields without parsing nested documents. Numbers are rounded to four
// decimals so byte-identical inputs always produce byte-identical output (the
// reports are calibration artifacts and must be diffable). All helpers are
// pure: no clock, no randomness, no shared state.

///|
/// A JSON string literal for `s` (quotes + escaping).
fn json_str(s : String) -> String {
  "\"" + json_escape(s) + "\""
}

///|
/// A JSON number for a finite Double, rounded to 4 decimals for stable output.
fn json_num(x : Double) -> String {
  let rounded = (x * 10000.0).round() / 10000.0
  rounded.to_string()
}

///|
/// A JSON number or null for an optional Double.
fn json_opt_num(x : Double?) -> String {
  match x {
    Some(v) => json_num(v)
    None => "null"
  }
}

///|
/// A JSON string or null for an optional String.
fn json_opt_str(s : String?) -> String {
  match s {
    Some(v) => json_str(v)
    None => "null"
  }
}

///|
/// A JSON array of strings.
fn json_str_list(xs : Array[String]) -> String {
  let mut out = "["
  let mut first = true
  for x in xs {
    if !first {
      out = out + ","
    }
    first = false
    out = out + json_str(x)
  }
  out + "]"
}

///|
/// A JSON array of optional numbers (null for unscored samples).
fn json_opt_num_list(xs : Array[Double?]) -> String {
  let mut out = "["
  let mut first = true
  for x in xs {
    if !first {
      out = out + ","
    }
    first = false
    out = out + json_opt_num(x)
  }
  out + "]"
}
