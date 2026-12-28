///|
#derive(Eq, Debug)
pub(all) enum TomlValue {
  TomlString(String)
  TomlInt(String)
  TomlFloat(String)
  TomlBool(Bool)
  TomlArray(Array[TomlValue])
}

///|
pub fn TomlValue::kind(self : TomlValue) -> String {
  match self {
    TomlString(_) => "string"
    TomlInt(_) => "integer"
    TomlFloat(_) => "float"
    TomlBool(_) => "boolean"
    TomlArray(_) => "array"
  }
}

///|
pub fn TomlValue::string_value(self : TomlValue) -> String? {
  match self {
    TomlString(value) => Some(value)
    _ => None
  }
}

///|
pub fn TomlValue::scalar_text(self : TomlValue) -> String? {
  match self {
    TomlString(value) => Some(value)
    TomlInt(token) => Some(token)
    TomlFloat(token) => Some(token)
    TomlBool(flag) => Some(if flag { "true" } else { "false" })
    TomlArray(_) => None
  }
}

///|
pub fn TomlValue::array_strings(self : TomlValue) -> Array[String]? {
  match self {
    TomlArray(items) => {
      let out : Array[String] = []
      for item in items {
        match item {
          TomlString(text) => out.push(text)
          _ => return None
        }
      }
      Some(out)
    }
    _ => None
  }
}

///|
#derive(Eq, Debug)
pub(all) struct TomlError {
  line : Int32
  message : String
}

///|
pub fn TomlError::message(self : TomlError) -> String {
  "line " + self.line.to_string() + ": " + self.message
}

///|
#derive(Eq, Debug)
pub(all) struct TomlTable {
  line : Int32
  name : String
  array_table : Bool
}

///|
#derive(Eq, Debug)
pub(all) struct TomlEntry {
  line : Int32
  section : String
  array_table : Bool
  key : String
  value : TomlValue
}

///|
#derive(Eq, Debug)
pub(all) enum TomlItem {
  TomlTableItem(TomlTable)
  TomlEntryItem(TomlEntry)
}

///|
#derive(Eq, Debug)
pub(all) struct TomlDocument {
  items : Array[TomlItem]
}

///|
priv struct TomlParser {
  chars : Array[Char]
  mut pos : Int32
  mut line : Int32
  mut section : String
  mut array_table : Bool
}

///|
fn TomlParser::toml_parser_error(
  self : TomlParser,
  message : String,
) -> TomlError {
  TomlError::{ line: self.line, message, }
}

///|
fn TomlParser::toml_parser_eof(self : TomlParser) -> Bool {
  self.pos >= self.chars.length()
}

///|
fn TomlParser::toml_parser_peek(self : TomlParser) -> Char? {
  if self.pos < self.chars.length() {
    Some(self.chars[self.pos])
  } else {
    None
  }
}

///|
fn TomlParser::toml_parser_advance(self : TomlParser) -> Unit {
  if self.pos < self.chars.length() {
    if self.chars[self.pos] == '\n' {
      self.line = self.line + 1
    }
    self.pos = self.pos + 1
  }
}

///|
fn TomlParser::toml_parser_skip_spaces(self : TomlParser) -> Unit {
  let mut running = true
  while running {
    match self.toml_parser_peek() {
      Some(c) if c == ' ' || c == '\t' || c == '\r' =>
        self.toml_parser_advance()
      _ => running = false
    }
  }
}

///|
fn TomlParser::toml_parser_skip_comment(self : TomlParser) -> Unit {
  match self.toml_parser_peek() {
    Some('#') =>
      while !self.toml_parser_eof() && self.toml_parser_peek() != Some('\n') {
        self.toml_parser_advance()
      }
    _ => ()
  }
}

///|
fn TomlParser::toml_parser_skip_trivia(self : TomlParser) -> Unit {
  let mut running = true
  while running {
    match self.toml_parser_peek() {
      Some(c) if c == ' ' || c == '\t' || c == '\r' || c == '\n' =>
        self.toml_parser_advance()
      Some('#') => {
        self.toml_parser_skip_comment()
        self.toml_parser_advance()
      }
      _ => running = false
    }
  }
}

///|
fn toml_hex_value(c : Char) -> Int32? {
  let code = c.to_int()
  if code >= 48 && code <= 57 {
    Some(code - 48)
  } else if code >= 65 && code <= 70 {
    Some(code - 55)
  } else if code >= 97 && code <= 102 {
    Some(code - 87)
  } else {
    None
  }
}

///|
fn TomlParser::toml_parser_read_hex(
  self : TomlParser,
  digits : Int32,
) -> Result[Int32, TomlError] {
  let mut value : Int32 = 0
  let mut i = 0
  while i < digits {
    match self.toml_parser_peek() {
      None => return Err(self.toml_parser_error("unterminated unicode escape"))
      Some(c) =>
        match toml_hex_value(c) {
          Some(digit) => {
            value = value * 16 + digit
            self.toml_parser_advance()
          }
          None =>
            return Err(
              self.toml_parser_error(
                "invalid hexadecimal digit in unicode escape",
              ),
            )
        }
    }
    i = i + 1
  }
  if value > 0x10FFFF || (value >= 0xD800 && value <= 0xDFFF) {
    return Err(self.toml_parser_error("unicode escape is not a scalar value"))
  }
  Ok(value)
}

///|
fn TomlParser::toml_parser_parse_basic_string(
  self : TomlParser,
) -> Result[String, TomlError] {
  self.toml_parser_advance()
  let buf = StringBuilder()
  let mut closed = false
  while !self.toml_parser_eof() && !closed {
    match self.toml_parser_peek() {
      Some(c) =>
        if c == '\n' || c == '\r' {
          return Err(self.toml_parser_error("unterminated string literal"))
        } else if c == '"' {
          self.toml_parser_advance()
          closed = true
        } else if c == '\\' {
          self.toml_parser_advance()
          match self.toml_parser_peek() {
            None =>
              return Err(
                self.toml_parser_error(
                  "unterminated escape sequence in string literal",
                ),
              )
            Some(esc) => {
              self.toml_parser_advance()
              match esc {
                'b' => buf.write_char('\u{0008}')
                't' => buf.write_char('\t')
                'n' => buf.write_char('\n')
                'f' => buf.write_char('\u{000C}')
                'r' => buf.write_char('\r')
                '"' => buf.write_char('"')
                '\\' => buf.write_char('\\')
                'u' => {
                  let code = match self.toml_parser_read_hex(4) {
                    Ok(v) => v
                    Err(e) => return Err(e)
                  }
                  buf.write_char(code.unsafe_to_char())
                }
                'U' => {
                  let code = match self.toml_parser_read_hex(8) {
                    Ok(v) => v
                    Err(e) => return Err(e)
                  }
                  buf.write_char(code.unsafe_to_char())
                }
                _ =>
                  return Err(
                    self.toml_parser_error(
                      "unknown escape sequence in string literal",
                    ),
                  )
              }
            }
          }
        } else {
          buf.write_char(c)
          self.toml_parser_advance()
        }
      None => ()
    }
  }
  if !closed {
    return Err(self.toml_parser_error("unterminated string literal"))
  }
  Ok(buf.to_string())
}

///|
fn TomlParser::toml_parser_parse_literal_string(
  self : TomlParser,
) -> Result[String, TomlError] {
  self.toml_parser_advance()
  let buf = StringBuilder()
  let mut closed = false
  while !self.toml_parser_eof() && !closed {
    match self.toml_parser_peek() {
      Some(c) =>
        if c == '\n' || c == '\r' {
          return Err(self.toml_parser_error("unterminated literal string"))
        } else if c == '\'' {
          self.toml_parser_advance()
          closed = true
        } else {
          buf.write_char(c)
          self.toml_parser_advance()
        }
      None => ()
    }
  }
  if !closed {
    return Err(self.toml_parser_error("unterminated literal string"))
  }
  Ok(buf.to_string())
}

///|
fn toml_char_is_delimiter(c : Char) -> Bool {
  c == ' ' ||
  c == '\t' ||
  c == '\r' ||
  c == '\n' ||
  c == ',' ||
  c == ']' ||
  c == '}' ||
  c == '#'
}

///|
fn toml_valid_number_token(token : String) -> (Bool, Bool) {
  let chars : Array[Char] = []
  for c in token {
    chars.push(c)
  }
  if chars.length() == 0 {
    return (false, false)
  }
  let mut i = 0
  if chars[i] == '+' || chars[i] == '-' {
    i = i + 1
  }
  let int_start = i
  while i < chars.length() && chars[i] >= '0' && chars[i] <= '9' {
    i = i + 1
  }
  if i == int_start {
    return (false, false)
  }
  let mut is_float = false
  if i < chars.length() && chars[i] == '.' {
    is_float = true
    i = i + 1
    let frac_start = i
    while i < chars.length() && chars[i] >= '0' && chars[i] <= '9' {
      i = i + 1
    }
    if i == frac_start {
      return (false, false)
    }
  }
  if i < chars.length() && (chars[i] == 'e' || chars[i] == 'E') {
    is_float = true
    i = i + 1
    if i < chars.length() && (chars[i] == '+' || chars[i] == '-') {
      i = i + 1
    }
    let exp_start = i
    while i < chars.length() && chars[i] >= '0' && chars[i] <= '9' {
      i = i + 1
    }
    if i == exp_start {
      return (false, false)
    }
  }
  if i != chars.length() {
    return (false, false)
  }
  (true, is_float)
}

///|
fn TomlParser::toml_parser_parse_array(
  self : TomlParser,
) -> Result[TomlValue, TomlError] {
  self.toml_parser_advance()
  let items : Array[TomlValue] = []
  let mut done = false
  while !done {
    self.toml_parser_skip_trivia()
    match self.toml_parser_peek() {
      None => return Err(self.toml_parser_error("unterminated array"))
      Some(c) =>
        if c == ']' {
          self.toml_parser_advance()
          done = true
        } else {
          let value = match self.toml_parser_parse_value() {
            Ok(v) => v
            Err(e) => return Err(e)
          }
          items.push(value)
          self.toml_parser_skip_trivia()
          match self.toml_parser_peek() {
            Some(',') => self.toml_parser_advance()
            Some(']') => {
              self.toml_parser_advance()
              done = true
            }
            _ =>
              return Err(self.toml_parser_error("expected ',' or ']' in array"))
          }
        }
    }
  }
  Ok(TomlArray(items))
}

///|
fn TomlParser::toml_parser_parse_value(
  self : TomlParser,
) -> Result[TomlValue, TomlError] {
  match self.toml_parser_peek() {
    None => Err(self.toml_parser_error("missing value"))
    Some(c) =>
      if c == '"' {
        match self.toml_parser_parse_basic_string() {
          Ok(text) => Ok(TomlString(text))
          Err(e) => Err(e)
        }
      } else if c == '\'' {
        match self.toml_parser_parse_literal_string() {
          Ok(text) => Ok(TomlString(text))
          Err(e) => Err(e)
        }
      } else if c == '[' {
        self.toml_parser_parse_array()
      } else if c == 't' || c == 'f' {
        let start = self.pos
        while !self.toml_parser_eof() &&
              !toml_char_is_delimiter(self.chars[self.pos]) {
          self.toml_parser_advance()
        }
        let token = toml_chars_text(self.chars, start, self.pos)
        if token == "true" {
          Ok(TomlBool(true))
        } else if token == "false" {
          Ok(TomlBool(false))
        } else {
          Err(self.toml_parser_error("invalid value '" + token + "'"))
        }
      } else {
        let start = self.pos
        while !self.toml_parser_eof() &&
              !toml_char_is_delimiter(self.chars[self.pos]) {
          self.toml_parser_advance()
        }
        if self.pos == start {
          return Err(self.toml_parser_error("missing value"))
        }
        let token = toml_chars_text(self.chars, start, self.pos)
        let (valid, is_float) = toml_valid_number_token(token)
        if !valid {
          return Err(self.toml_parser_error("invalid value '" + token + "'"))
        }
        if is_float {
          Ok(TomlFloat(token))
        } else {
          Ok(TomlInt(token))
        }
      }
  }
}

///|
fn toml_chars_text(chars : Array[Char], start : Int32, end : Int32) -> String {
  let buf = StringBuilder()
  let mut i = start
  while i < end && i < chars.length() {
    buf.write_char(chars[i])
    i = i + 1
  }
  buf.to_string()
}

///|
fn toml_char_is_bare_key(c : Char) -> Bool {
  let code = c.to_int()
  (code >= 65 && code <= 90) ||
  (code >= 97 && code <= 122) ||
  (code >= 48 && code <= 57) ||
  code == 95 ||
  code == 45
}

///|
fn TomlParser::toml_parser_parse_key_segment(
  self : TomlParser,
) -> Result[String, TomlError] {
  match self.toml_parser_peek() {
    None => Err(self.toml_parser_error("missing key"))
    Some(c) =>
      if c == '"' {
        self.toml_parser_parse_basic_string()
      } else if c == '\'' {
        self.toml_parser_parse_literal_string()
      } else if toml_char_is_bare_key(c) {
        let start = self.pos
        while !self.toml_parser_eof() &&
              toml_char_is_bare_key(self.chars[self.pos]) {
          self.toml_parser_advance()
        }
        Ok(toml_chars_text(self.chars, start, self.pos))
      } else {
        Err(self.toml_parser_error("invalid key syntax"))
      }
  }
}

///|
fn TomlParser::toml_parser_parse_key(
  self : TomlParser,
) -> Result[String, TomlError] {
  let mut key = match self.toml_parser_parse_key_segment() {
    Ok(k) => k
    Err(e) => return Err(e)
  }
  let mut running = true
  while running {
    self.toml_parser_skip_spaces()
    match self.toml_parser_peek() {
      Some('.') => {
        self.toml_parser_advance()
        self.toml_parser_skip_spaces()
        let segment = match self.toml_parser_parse_key_segment() {
          Ok(k) => k
          Err(e) => return Err(e)
        }
        key = key + "." + segment
      }
      _ => running = false
    }
  }
  if key.length() == 0 {
    Err(self.toml_parser_error("empty key"))
  } else {
    Ok(key)
  }
}

///|
fn TomlParser::toml_parser_finish_line(
  self : TomlParser,
) -> Result[Unit, TomlError] {
  self.toml_parser_skip_spaces()
  self.toml_parser_skip_comment()
  match self.toml_parser_peek() {
    None => Ok(())
    Some('\n') => {
      self.toml_parser_advance()
      Ok(())
    }
    Some(_) => Err(self.toml_parser_error("unexpected characters after value"))
  }
}

///|
fn TomlParser::toml_parser_parse_header(
  self : TomlParser,
) -> Result[TomlItem, TomlError] {
  let line = self.line
  self.toml_parser_advance()
  let is_array = match self.toml_parser_peek() {
    Some('[') => {
      self.toml_parser_advance()
      true
    }
    _ => false
  }
  let start = self.pos
  let mut closed = false
  while !self.toml_parser_eof() && !closed {
    match self.toml_parser_peek() {
      Some('\n') | Some('\r') =>
        return Err(self.toml_parser_error("malformed table header"))
      Some(']') => closed = true
      _ => self.toml_parser_advance()
    }
  }
  if !closed {
    return Err(self.toml_parser_error("malformed table header"))
  }
  let raw = toml_chars_text(self.chars, start, self.pos)
  let trimmed = raw.trim().to_owned()
  self.toml_parser_advance()
  if is_array {
    match self.toml_parser_peek() {
      Some(']') => self.toml_parser_advance()
      _ => return Err(self.toml_parser_error("malformed table header"))
    }
  }
  if trimmed.length() == 0 ||
    trimmed.contains_char('[') ||
    trimmed.contains_char(']') {
    return Err(self.toml_parser_error("malformed table header"))
  }
  match self.toml_parser_finish_line() {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  self.section = trimmed
  self.array_table = is_array
  Ok(TomlTableItem(TomlTable::{ line, name: trimmed, array_table: is_array, }))
}

///|
pub fn parse_toml_document(text : String) -> Result[TomlDocument, TomlError] {
  let chars : Array[Char] = []
  for c in text {
    chars.push(c)
  }
  let parser = TomlParser::{
    chars,
    pos: 0,
    line: 1,
    section: "",
    array_table: false,
  }
  let items : Array[TomlItem] = []
  let mut running = true
  while running {
    parser.toml_parser_skip_trivia()
    if parser.toml_parser_eof() {
      running = false
    } else {
      match parser.toml_parser_peek() {
        Some('[') =>
          match parser.toml_parser_parse_header() {
            Ok(item) => items.push(item)
            Err(e) => return Err(e)
          }
        Some(_) => {
          let line = parser.line
          let key = match parser.toml_parser_parse_key() {
            Ok(k) => k
            Err(e) => return Err(e)
          }
          parser.toml_parser_skip_spaces()
          match parser.toml_parser_peek() {
            Some('=') => parser.toml_parser_advance()
            _ => return Err(parser.toml_parser_error("expected '=' after key"))
          }
          parser.toml_parser_skip_spaces()
          let value = match parser.toml_parser_parse_value() {
            Ok(v) => v
            Err(e) => return Err(e)
          }
          match parser.toml_parser_finish_line() {
            Ok(_) => ()
            Err(e) => return Err(e)
          }
          items.push(
            TomlEntryItem(TomlEntry::{
              line,
              section: parser.section,
              array_table: parser.array_table,
              key,
              value,
            }),
          )
        }
        None => running = false
      }
    }
  }
  Ok(TomlDocument::{ items, })
}

///|
pub fn parse_toml_value(text : String) -> Result[TomlValue, TomlError] {
  let chars : Array[Char] = []
  for c in text {
    chars.push(c)
  }
  let parser = TomlParser::{
    chars,
    pos: 0,
    line: 1,
    section: "",
    array_table: false,
  }
  parser.toml_parser_skip_trivia()
  let value = match parser.toml_parser_parse_value() {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  parser.toml_parser_skip_trivia()
  if !parser.toml_parser_eof() {
    return Err(parser.toml_parser_error("unexpected trailing characters"))
  }
  Ok(value)
}
