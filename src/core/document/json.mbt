// Internal strict JSON reader for the page IR.
//
// This is deliberately hand-written instead of delegating to a permissive
// decoder: the page IR contract (architecture §5.3) requires rejecting
// duplicate object keys, unknown fields and out-of-range values, and requires
// a diagnostic failure rather than a best-effort recovery. The parser accepts
// exactly RFC 8259 JSON, preserves object key insertion order, and never uses
// regular expressions to "rescue" malformed content.

///|
/// A parsed JSON value. Numbers keep their raw token so integer-only fields can
/// reject fractions and exponents instead of silently truncating them.
priv enum JsonValue {
  JNull
  JBool(Bool)
  JNumber(String)
  JString(String)
  JArray(Array[JsonValue])
  JObject(Array[(String, JsonValue)])
}

///|
/// A short JSON type name used in diagnostics.
fn JsonValue::kind_name(self : JsonValue) -> String {
  match self {
    JNull => "null"
    JBool(_) => "boolean"
    JNumber(_) => "number"
    JString(_) => "string"
    JArray(_) => "array"
    JObject(_) => "object"
  }
}

///|
/// Byte-oriented cursor over the input string.
///
/// MoonBit `String` indices are UTF-16 code units; all offsets reported in
/// diagnostics are therefore code-unit offsets.
priv struct JsonParser {
  text : String
  mut pos : Int32
}

///|
/// Return the current code unit, or `None` at end of input.
fn JsonParser::peek(self : JsonParser) -> UInt16? {
  if self.pos < self.text.length() {
    Some(self.text.at(self.pos))
  } else {
    None
  }
}

///|
/// Format a syntax diagnostic with the current offset.
fn JsonParser::syntax(self : JsonParser, detail : String) -> DocumentError {
  JsonSyntax(detail + " at offset " + self.pos.to_string())
}

///|
/// Skip JSON whitespace (`space`, `tab`, `LF`, `CR`).
fn JsonParser::skip_whitespace(self : JsonParser) -> Unit {
  let mut running = true
  while running {
    match self.peek() {
      None => running = false
      Some(c) => {
        let code = c.to_int()
        if code == 32 || code == 9 || code == 10 || code == 13 {
          self.pos = self.pos + 1
        } else {
          running = false
        }
      }
    }
  }
}

///|
/// True when `code` is an ASCII decimal digit.
fn is_digit_code(code : Int32) -> Bool {
  code >= 48 && code <= 57
}

///|
/// True when `code` is an ASCII hex digit; returns the digit value or `-1`.
fn hex_value(code : Int32) -> Int32 {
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
/// Maximum JSON container nesting depth accepted by the reader.
///
/// The limit bounds recursion so adversarial input can never exhaust the
/// process stack (G3 finding: unbounded recursion overflowed at ~8000 nested
/// containers in a debug build). 64 is far above the page IR's real shape
/// (root object -> blocks array -> block object -> evidence id strings).
/// Exactly 64 containers are accepted; opening the 65th fails.
let max_json_nesting_depth : Int32 = 64

///|
/// Parse one JSON value starting at the cursor.
///
/// `depth` is the number of containers already open. The limit is enforced
/// when a container is opened (not for scalar children), so a document with
/// exactly 64 nested containers still parses while the 65th is rejected.
fn JsonParser::parse_value(
  self : JsonParser,
  depth : Int32,
) -> Result[JsonValue, DocumentError] {
  match self.peek() {
    None => Err(self.syntax("unexpected end of input"))
    Some(c) => {
      let code = c.to_int()
      if code == 123 {
        // '{'
        self.parse_object(depth)
      } else if code == 91 {
        // '['
        self.parse_array(depth)
      } else if code == 34 {
        // '"'
        match self.parse_string() {
          Ok(s) => Ok(JString(s))
          Err(e) => Err(e)
        }
      } else if code == 116 {
        // 't'
        self.parse_literal("true", JBool(true))
      } else if code == 102 {
        // 'f'
        self.parse_literal("false", JBool(false))
      } else if code == 110 {
        // 'n'
        self.parse_literal("null", JNull)
      } else if code == 45 || is_digit_code(code) {
        self.parse_number()
      } else {
        Err(self.syntax("unexpected character"))
      }
    }
  }
}

///|
/// Parse a JSON literal keyword and advance past it.
fn JsonParser::parse_literal(
  self : JsonParser,
  word : String,
  value : JsonValue,
) -> Result[JsonValue, DocumentError] {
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
fn JsonParser::parse_number(
  self : JsonParser,
) -> Result[JsonValue, DocumentError] {
  let start = self.pos
  match self.peek() {
    Some(c) => if c.to_int() == 45 { self.pos = self.pos + 1 }
    None => return Err(self.syntax("unexpected end of input"))
  }
  let int_start = self.pos
  match self.peek() {
    None => return Err(self.syntax("truncated number"))
    Some(c) => {
      let code = c.to_int()
      if code == 48 {
        // A leading zero must stand alone; `01` is not valid JSON.
        self.pos = self.pos + 1
      } else if is_digit_code(code) {
        while self.peek() != None &&
              is_digit_code(self.text.at(self.pos).to_int()) {
          self.pos = self.pos + 1
        }
      } else {
        return Err(self.syntax("expected a digit"))
      }
    }
  }
  if self.pos == int_start {
    return Err(self.syntax("expected a digit"))
  }
  // Reject `01`-style leading zeros.
  if self.pos - int_start > 1 && self.text.at(int_start).to_int() == 48 {
    return Err(self.syntax("leading zero in number"))
  }
  match self.peek() {
    Some(c) =>
      if c.to_int() == 46 {
        // '.'
        self.pos = self.pos + 1
        let frac_start = self.pos
        while self.peek() != None &&
              is_digit_code(self.text.at(self.pos).to_int()) {
          self.pos = self.pos + 1
        }
        if self.pos == frac_start {
          return Err(self.syntax("expected a digit after decimal point"))
        }
      }
    None => ()
  }
  match self.peek() {
    Some(c) => {
      let code = c.to_int()
      if code == 101 || code == 69 {
        // 'e' / 'E'
        self.pos = self.pos + 1
        match self.peek() {
          Some(sign) =>
            if sign.to_int() == 43 || sign.to_int() == 45 {
              self.pos = self.pos + 1
            }
          None => return Err(self.syntax("truncated exponent"))
        }
        let exp_start = self.pos
        while self.peek() != None &&
              is_digit_code(self.text.at(self.pos).to_int()) {
          self.pos = self.pos + 1
        }
        if self.pos == exp_start {
          return Err(self.syntax("expected a digit in exponent"))
        }
      }
    }
    None => ()
  }
  Ok(JNumber(self.text[start:self.pos].to_owned()))
}

///|
/// Parse a JSON string, decoding the standard escape sequences.
fn JsonParser::parse_string(self : JsonParser) -> Result[String, DocumentError] {
  // Caller guarantees the cursor is on the opening quote.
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
      // closing quote
      out = out + self.text[segment_start:self.pos].to_owned()
      self.pos = self.pos + 1
      running = false
    } else if code == 92 {
      // backslash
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
fn JsonParser::parse_escape(self : JsonParser) -> Result[String, DocumentError] {
  match self.peek() {
    None => Err(self.syntax("unterminated escape"))
    Some(c) => {
      let code = c.to_int()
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
fn JsonParser::parse_unicode_escape(
  self : JsonParser,
) -> Result[String, DocumentError] {
  let first = match self.parse_hex4() {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  if first >= 0xD800 && first <= 0xDBFF {
    // High surrogate: a low surrogate must follow in a second `\u` escape.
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
fn JsonParser::parse_hex4(self : JsonParser) -> Result[Int32, DocumentError] {
  let mut value = 0
  let mut i = 0
  while i < 4 {
    match self.peek() {
      None => return Err(self.syntax("truncated \\u escape"))
      Some(c) => {
        let digit = hex_value(c.to_int())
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
/// Parse a JSON array. `depth` counts the containers already open.
fn JsonParser::parse_array(
  self : JsonParser,
  depth : Int32,
) -> Result[JsonValue, DocumentError] {
  if depth >= max_json_nesting_depth {
    return Err(
      self.syntax("nesting depth exceeds " + max_json_nesting_depth.to_string()),
    )
  }
  self.pos = self.pos + 1
  let items : Array[JsonValue] = []
  self.skip_whitespace()
  match self.peek() {
    None => return Err(self.syntax("unterminated array"))
    Some(c) =>
      if c.to_int() == 93 {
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
      Some(c) => {
        let code = c.to_int()
        if code == 44 {
          // ','
          self.pos = self.pos + 1
        } else if code == 93 {
          // ']'
          self.pos = self.pos + 1
          running = false
        } else {
          return Err(self.syntax("expected ',' or ']' in array"))
        }
      }
    }
  }
  Ok(JArray(items))
}

///|
/// Parse a JSON object, rejecting duplicate keys. `depth` counts the containers
/// already open.
fn JsonParser::parse_object(
  self : JsonParser,
  depth : Int32,
) -> Result[JsonValue, DocumentError] {
  if depth >= max_json_nesting_depth {
    return Err(
      self.syntax("nesting depth exceeds " + max_json_nesting_depth.to_string()),
    )
  }
  self.pos = self.pos + 1
  let fields : Array[(String, JsonValue)] = []
  self.skip_whitespace()
  match self.peek() {
    None => return Err(self.syntax("unterminated object"))
    Some(c) =>
      if c.to_int() == 125 {
        self.pos = self.pos + 1
        return Ok(JObject(fields))
      }
  }
  let mut running = true
  while running {
    self.skip_whitespace()
    match self.peek() {
      None => return Err(self.syntax("unterminated object"))
      Some(c) =>
        if c.to_int() != 34 {
          return Err(self.syntax("expected an object key string"))
        }
    }
    let key = match self.parse_string() {
      Ok(k) => k
      Err(e) => return Err(e)
    }
    for pair in fields {
      if pair.0 == key {
        return Err(JsonDuplicateKey(key))
      }
    }
    self.skip_whitespace()
    match self.peek() {
      None => return Err(self.syntax("unterminated object"))
      Some(c) =>
        if c.to_int() != 58 {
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
      Some(c) => {
        let code = c.to_int()
        if code == 44 {
          // ','
          self.pos = self.pos + 1
        } else if code == 125 {
          // '}'
          self.pos = self.pos + 1
          running = false
        } else {
          return Err(self.syntax("expected ',' or '}' in object"))
        }
      }
    }
  }
  Ok(JObject(fields))
}

///|
/// Parse a complete JSON document. Trailing non-whitespace input is rejected.
fn parse_json_strict(text : String) -> Result[JsonValue, DocumentError] {
  let parser = JsonParser::{ text, pos: 0, }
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
