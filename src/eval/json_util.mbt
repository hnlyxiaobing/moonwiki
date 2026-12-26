///|
fn json_str(s : String) -> String {
  "\"" + json_escape(s) + "\""
}

///|
fn json_num(x : Double) -> String {
  let rounded = (x * 10000.0).round() / 10000.0
  rounded.to_string()
}

///|
fn json_opt_num(x : Double?) -> String {
  match x {
    Some(v) => json_num(v)
    None => "null"
  }
}

///|
fn json_opt_str(s : String?) -> String {
  match s {
    Some(v) => json_str(v)
    None => "null"
  }
}

///|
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
