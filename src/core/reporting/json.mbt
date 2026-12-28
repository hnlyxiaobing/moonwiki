///|
fn hex_digit(value : Int32) -> String {
  let digits = "0123456789abcdef"
  digits[value:value + 1].to_owned() // allow-code-unit-slice: ASCII hex table
}

///|
fn hex_byte(value : Int32) -> String {
  hex_digit(value / 16) + hex_digit(value % 16)
}

///|
fn json_escape(text : String) -> String {
  let mut out = ""
  for c in text {
    let code = c.to_int()
    if c == '"' {
      out = out + "\\\""
    } else if c == '\\' {
      out = out + "\\\\"
    } else if c == '\n' {
      out = out + "\\n"
    } else if c == '\r' {
      out = out + "\\r"
    } else if c == '\t' {
      out = out + "\\t"
    } else if code < 32 {
      out = out + "\\u00" + hex_byte(code)
    } else {
      out = out + c.to_string()
    }
  }
  out
}

///|
fn json_string(text : String) -> String {
  "\"" + json_escape(text) + "\""
}

///|
fn json_optional_string(value : String?) -> String {
  match value {
    Some(text) => json_string(text)
    None => "null"
  }
}

///|
fn json_string_array(items : Array[String]) -> String {
  let mut out = "["
  let mut first = true
  for item in items {
    if !first {
      out = out + ","
    }
    first = false
    out = out + json_string(item)
  }
  out + "]"
}
