// Internal deterministic JSON writer.
//
// The report and manifest contracts require a fixed field order and byte-equal
// output for byte-equal input. A hand-written writer is used instead of a map
// based encoder so key order is explicit and stable. Escaping follows RFC 8259:
// quote, reverse solidus and C0 controls are escaped; all other characters are
// emitted as UTF-8.

///|
/// One lowercase hexadecimal digit for `value` in `0..=15`.
fn hex_digit(value : Int32) -> String {
  let digits = "0123456789abcdef"
  digits[value:value + 1].to_owned()
}

///|
/// Two lowercase hexadecimal digits for a byte in `0..=255`.
fn hex_byte(value : Int32) -> String {
  hex_digit(value / 16) + hex_digit(value % 16)
}

///|
/// JSON string body escaping (without the surrounding quotes).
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
/// A JSON string literal, including the surrounding quotes.
fn json_string(text : String) -> String {
  "\"" + json_escape(text) + "\""
}

///|
/// A JSON string literal for an optional value; `None` becomes `null`.
fn json_optional_string(value : String?) -> String {
  match value {
    Some(text) => json_string(text)
    None => "null"
  }
}

///|
/// A JSON array of strings, preserving the caller's (already canonical) order.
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
