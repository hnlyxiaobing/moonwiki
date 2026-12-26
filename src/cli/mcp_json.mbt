// Minimal strict JSON reader/writer for the MCP stdio protocol (ADR-065).
//
// cli may only depend on api:session + api:spi (plus the stdlib env/encoding
// packages), so this package keeps its own RFC 8259 reader instead of importing
// core. Object key order is preserved and duplicate keys are rejected; numbers
// keep their raw source token so JSON-RPC request ids echo byte-identically.

///|
/// A parsed JSON value.
priv enum McpJson {
  JNull
  JBool(Bool)
  JNumber(String)
  JString(String)
  JArray(Array[McpJson])
  JObject(Array[(String, McpJson)])
}

///|
/// Cursor over the raw input text (offsets are UTF-16 code units).
priv struct McpJsonParser {
  text : String
  mut pos : Int32
}

///|
/// Current code unit, or None at end of input.
fn McpJsonParser::peek(self : McpJsonParser) -> Int32? {
  if self.pos < self.text.length() {
    Some(self.text.at(self.pos).to_int())
  } else {
    None
  }
}

///|
/// Format a syntax diagnostic with the current offset.
fn McpJsonParser::syntax(self : McpJsonParser, detail : String) -> String {
  detail + " at offset " + self.pos.to_string()
}

///|
/// Skip JSON whitespace.
fn McpJsonParser::skip_whitespace(self : McpJsonParser) -> Unit {
  let mut running = true
  while running {
    match self.peek() {
      None => running = false
      Some(code) =>
        if code == 32 || code == 9 || code == 10 || code == 13 {
          self.pos = self.pos + 1
        } else {
          running = false
        }
    }
  }
}

///|
/// True when code is an ASCII decimal digit.
fn mcp_is_digit_code(code : Int32) -> Bool {
  code >= 48 && code <= 57
}

///|
/// Value of one ASCII hex digit, or -1.
fn mcp_hex_value(code : Int32) -> Int32 {
  if code >= 48 && code <= 57 {
    code - 48
  } else if code >= 65 && code <= 70 {
    code - 55
  } else if code >= 97 && code <= 102 {
    code - 87
  } else {
    -1
  }
}

///|
/// Maximum container nesting depth accepted by the reader (bounds recursion on
/// adversarial input; the protocol shape is shallow).
let mcp_json_max_depth : Int32 = 64

///|
/// Parse one JSON value at the cursor.
fn McpJsonParser::parse_value(
  self : McpJsonParser,
  depth : Int32,
) -> Result[McpJson, String] {
  match self.peek() {
    None => Err(self.syntax("unexpected end of input"))
    Some(code) =>
      if code == 123 {
        self.parse_object(depth)
      } else if code == 91 {
        self.parse_array(depth)
      } else if code == 34 {
        match self.parse_string() {
          Ok(text) => Ok(JString(text))
          Err(e) => Err(e)
        }
      } else if code == 116 {
        self.parse_literal("true", JBool(true))
      } else if code == 102 {
        self.parse_literal("false", JBool(false))
      } else if code == 110 {
        self.parse_literal("null", JNull)
      } else if code == 45 || mcp_is_digit_code(code) {
        self.parse_number()
      } else {
        Err(self.syntax("unexpected character"))
      }
  }
}

///|
/// Parse a JSON literal keyword and advance past it.
fn McpJsonParser::parse_literal(
  self : McpJsonParser,
  word : String,
  value : McpJson,
) -> Result[McpJson, String] {
  let n = word.length()
  if self.pos + n > self.text.length() {
    return Err(self.syntax("truncated literal"))
  }
  let slice = self.text[self.pos:self.pos + n].to_owned()
  if slice != word {
    return Err(self.syntax("invalid literal"))
  }
  self.pos = self.pos + n
  Ok(value)
}

///|
/// Parse a JSON number and keep its exact source token.
fn McpJsonParser::parse_number(self : McpJsonParser) -> Result[McpJson, String] {
  let start = self.pos
  match self.peek() {
    Some(code) => if code == 45 { self.pos = self.pos + 1 }
    None => return Err(self.syntax("unexpected end of input"))
  }
  let int_start = self.pos
  match self.peek() {
    None => return Err(self.syntax("truncated number"))
    Some(code) =>
      if code == 48 {
        self.pos = self.pos + 1
      } else if mcp_is_digit_code(code) {
        while self.peek() != None &&
              mcp_is_digit_code(self.text.at(self.pos).to_int()) {
          self.pos = self.pos + 1
        }
      } else {
        return Err(self.syntax("expected a digit"))
      }
  }
  if self.pos == int_start {
    return Err(self.syntax("expected a digit"))
  }
  if self.pos - int_start > 1 && self.text.at(int_start).to_int() == 48 {
    return Err(self.syntax("leading zero in number"))
  }
  match self.peek() {
    Some(code) =>
      if code == 46 {
        self.pos = self.pos + 1
        let frac_start = self.pos
        while self.peek() != None &&
              mcp_is_digit_code(self.text.at(self.pos).to_int()) {
          self.pos = self.pos + 1
        }
        if self.pos == frac_start {
          return Err(self.syntax("expected a digit after decimal point"))
        }
      }
    None => ()
  }
  match self.peek() {
    Some(code) =>
      if code == 101 || code == 69 {
        self.pos = self.pos + 1
        match self.peek() {
          Some(sign) => if sign == 43 || sign == 45 { self.pos = self.pos + 1 }
          None => return Err(self.syntax("truncated exponent"))
        }
        let exp_start = self.pos
        while self.peek() != None &&
              mcp_is_digit_code(self.text.at(self.pos).to_int()) {
          self.pos = self.pos + 1
        }
        if self.pos == exp_start {
          return Err(self.syntax("expected a digit in exponent"))
        }
      }
    None => ()
  }
  Ok(JNumber(self.text[start:self.pos].to_owned()))
}

///|
/// Parse a JSON string, decoding the standard escape sequences.
fn McpJsonParser::parse_string(self : McpJsonParser) -> Result[String, String] {
  self.pos = self.pos + 1
  let mut out = ""
  let mut segment_start = self.pos
  let mut running = true
  while running {
    if self.pos >= self.text.length() {
      return Err(self.syntax("unterminated string"))
    }
    let code = self.text.at(self.pos).to_int()
    if code == 34 {
      out = out + self.text[segment_start:self.pos].to_owned()
      self.pos = self.pos + 1
      running = false
    } else if code == 92 {
      out = out + self.text[segment_start:self.pos].to_owned()
      self.pos = self.pos + 1
      match self.parse_escape() {
        Ok(decoded) => {
          out = out + decoded
          segment_start = self.pos
        }
        Err(e) => return Err(e)
      }
    } else if code < 32 {
      return Err(self.syntax("unescaped control character in string"))
    } else {
      self.pos = self.pos + 1
    }
  }
  Ok(out)
}

///|
/// Decode one escape sequence; the cursor is just past the backslash.
fn McpJsonParser::parse_escape(self : McpJsonParser) -> Result[String, String] {
  match self.peek() {
    None => Err(self.syntax("unterminated escape"))
    Some(code) => {
      self.pos = self.pos + 1
      if code == 34 {
        Ok("\"")
      } else if code == 92 {
        Ok("\\")
      } else if code == 47 {
        Ok("/")
      } else if code == 98 {
        Ok('\u0008'.to_string())
      } else if code == 102 {
        Ok('\u000C'.to_string())
      } else if code == 110 {
        Ok('\u000A'.to_string())
      } else if code == 114 {
        Ok('\u000D'.to_string())
      } else if code == 116 {
        Ok('\u0009'.to_string())
      } else if code == 117 {
        self.parse_unicode_escape()
      } else {
        Err(self.syntax("invalid escape sequence"))
      }
    }
  }
}

///|
/// Decode a `\uXXXX` escape (including a surrogate pair) into one character.
fn McpJsonParser::parse_unicode_escape(
  self : McpJsonParser,
) -> Result[String, String] {
  let first = match self.parse_hex4() {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  if first >= 0xD800 && first <= 0xDBFF {
    if self.pos + 1 < self.text.length() &&
      self.text.at(self.pos).to_int() == 92 &&
      self.text.at(self.pos + 1).to_int() == 117 {
      self.pos = self.pos + 2
      let second = match self.parse_hex4() {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      if second < 0xDC00 || second > 0xDFFF {
        return Err(self.syntax("invalid low surrogate"))
      }
      let code_point = 0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00)
      match code_point.to_char() {
        Some(c) => Ok(c.to_string())
        None => Err(self.syntax("invalid code point"))
      }
    } else {
      Err(self.syntax("lone high surrogate"))
    }
  } else if first >= 0xDC00 && first <= 0xDFFF {
    Err(self.syntax("lone low surrogate"))
  } else {
    match first.to_char() {
      Some(c) => Ok(c.to_string())
      None => Err(self.syntax("invalid code point"))
    }
  }
}

///|
/// Read exactly four hex digits as a UTF-16 code unit.
fn McpJsonParser::parse_hex4(self : McpJsonParser) -> Result[Int32, String] {
  let mut value = 0
  let mut i = 0
  while i < 4 {
    match self.peek() {
      None => return Err(self.syntax("truncated \\u escape"))
      Some(code) => {
        let digit = mcp_hex_value(code)
        if digit < 0 {
          return Err(self.syntax("invalid \\u escape"))
        }
        value = value * 16 + digit
        self.pos = self.pos + 1
      }
    }
    i = i + 1
  }
  Ok(value)
}

///|
/// Parse a JSON array.
fn McpJsonParser::parse_array(
  self : McpJsonParser,
  depth : Int32,
) -> Result[McpJson, String] {
  if depth >= mcp_json_max_depth {
    return Err(
      self.syntax("nesting depth exceeds " + mcp_json_max_depth.to_string()),
    )
  }
  self.pos = self.pos + 1
  let items : Array[McpJson] = []
  self.skip_whitespace()
  match self.peek() {
    None => return Err(self.syntax("unterminated array"))
    Some(code) =>
      if code == 93 {
        self.pos = self.pos + 1
        return Ok(JArray(items))
      }
  }
  let mut running = true
  while running {
    self.skip_whitespace()
    let item = match self.parse_value(depth + 1) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    items.push(item)
    self.skip_whitespace()
    match self.peek() {
      None => return Err(self.syntax("unterminated array"))
      Some(code) =>
        if code == 44 {
          self.pos = self.pos + 1
        } else if code == 93 {
          self.pos = self.pos + 1
          running = false
        } else {
          return Err(self.syntax("expected ',' or ']' in array"))
        }
    }
  }
  Ok(JArray(items))
}

///|
/// Parse a JSON object, rejecting duplicate keys.
fn McpJsonParser::parse_object(
  self : McpJsonParser,
  depth : Int32,
) -> Result[McpJson, String] {
  if depth >= mcp_json_max_depth {
    return Err(
      self.syntax("nesting depth exceeds " + mcp_json_max_depth.to_string()),
    )
  }
  self.pos = self.pos + 1
  let fields : Array[(String, McpJson)] = []
  self.skip_whitespace()
  match self.peek() {
    None => return Err(self.syntax("unterminated object"))
    Some(code) =>
      if code == 125 {
        self.pos = self.pos + 1
        return Ok(JObject(fields))
      }
  }
  let mut running = true
  while running {
    self.skip_whitespace()
    match self.peek() {
      None => return Err(self.syntax("unterminated object"))
      Some(code) =>
        if code != 34 {
          return Err(self.syntax("expected an object key string"))
        }
    }
    let key = match self.parse_string() {
      Ok(text) => text
      Err(e) => return Err(e)
    }
    for pair in fields {
      if pair.0 == key {
        return Err("duplicate object key '" + key + "'")
      }
    }
    self.skip_whitespace()
    match self.peek() {
      None => return Err(self.syntax("unterminated object"))
      Some(code) =>
        if code != 58 {
          return Err(self.syntax("expected ':' after object key"))
        }
    }
    self.pos = self.pos + 1
    self.skip_whitespace()
    let value = match self.parse_value(depth + 1) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    fields.push((key, value))
    self.skip_whitespace()
    match self.peek() {
      None => return Err(self.syntax("unterminated object"))
      Some(code) =>
        if code == 44 {
          self.pos = self.pos + 1
        } else if code == 125 {
          self.pos = self.pos + 1
          running = false
        } else {
          return Err(self.syntax("expected ',' or '}' in object"))
        }
    }
  }
  Ok(JObject(fields))
}

///|
/// Parse one complete JSON document; trailing non-whitespace is rejected.
fn parse_mcp_json(text : String) -> Result[McpJson, String] {
  let parser = McpJsonParser::{ text, pos: 0, }
  parser.skip_whitespace()
  let value = match parser.parse_value(0) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  parser.skip_whitespace()
  if parser.pos != text.length() {
    return Err(parser.syntax("trailing characters after JSON value"))
  }
  Ok(value)
}

///|
/// Look up one object field (`None` when absent or when the value is not an
/// object).
fn mcp_obj_get(value : McpJson, key : String) -> McpJson? {
  match value {
    JObject(fields) => {
      for pair in fields {
        if pair.0 == key {
          return Some(pair.1)
        }
      }
      None
    }
    _ => None
  }
}

///|
/// Serialize a parsed JSON value back to compact JSON (numbers keep their raw
/// token, strings are re-escaped canonically, field order is preserved).
fn mcp_json_encode(value : McpJson) -> String {
  match value {
    JNull => "null"
    JBool(b) => json_bool(b)
    JNumber(raw) => raw
    JString(s) => json_string(s)
    JArray(items) => {
      let mut out = "["
      let mut first = true
      for item in items {
        if !first {
          out = out + ","
        }
        first = false
        out = out + mcp_json_encode(item)
      }
      out + "]"
    }
    JObject(fields) => {
      let pairs : Array[(String, String)] = []
      for pair in fields {
        pairs.push((pair.0, mcp_json_encode(pair.1)))
      }
      json_object(pairs)
    }
  }
}

///|
/// Parse a non-negative Int32 from a JSON number token (`1`, `42`); fractions,
/// exponents, signs and overflow are rejected.
fn mcp_json_uint(value : McpJson) -> Int32? {
  match value {
    JNumber(raw) => {
      if raw.length() == 0 {
        return None
      }
      let mut n : Int64 = 0L
      for c in raw {
        let code = c.to_int()
        if code < 48 || code > 57 {
          return None
        }
        n = n * 10L + (code - 48).to_int64()
        if n > 2_147_483_647L {
          return None
        }
      }
      Some(n.to_int())
    }
    _ => None
  }
}
