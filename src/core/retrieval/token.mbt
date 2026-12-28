///|
pub const DEFAULT_TOKEN_MIN_LENGTH : Int32 = 1

///|
pub const DEFAULT_SPLIT_IDENTIFIERS : Bool = true

///|
pub const DEFAULT_LOWERCASE : Bool = true

///|
pub const DEFAULT_CJK_BIGRAMS : Bool = true

///|
#derive(Eq, Debug)
pub struct Token {
  text : String
}

///|
pub fn Token::text(self : Token) -> String {
  self.text
}

///|
#derive(Eq, Debug)
pub struct TokenPolicy {
  min_length : Int32
  split_identifiers : Bool
  lowercase : Bool
  cjk_bigrams : Bool
  stop_words : Array[String]
}

///|
pub fn TokenPolicy::make(
  min_length : Int32,
  split_identifiers : Bool,
  lowercase : Bool,
  stop_words : Array[String],
) -> Result[TokenPolicy, RetrievalError] {
  if min_length < 1 {
    return Err(InvalidTokenPolicy("min_length must be >= 1"))
  }
  Ok(TokenPolicy::{
    min_length,
    split_identifiers,
    lowercase,
    cjk_bigrams: DEFAULT_CJK_BIGRAMS,
    stop_words: stop_words.copy(),
  })
}

///|
pub fn TokenPolicy::default() -> TokenPolicy {
  TokenPolicy::{
    min_length: DEFAULT_TOKEN_MIN_LENGTH,
    split_identifiers: DEFAULT_SPLIT_IDENTIFIERS,
    lowercase: DEFAULT_LOWERCASE,
    cjk_bigrams: DEFAULT_CJK_BIGRAMS,
    stop_words: [],
  }
}

///|
pub fn TokenPolicy::min_length(self : TokenPolicy) -> Int32 {
  self.min_length
}

///|
pub fn TokenPolicy::split_identifiers(self : TokenPolicy) -> Bool {
  self.split_identifiers
}

///|
pub fn TokenPolicy::lowercase(self : TokenPolicy) -> Bool {
  self.lowercase
}

///|
pub fn TokenPolicy::cjk_bigrams(self : TokenPolicy) -> Bool {
  self.cjk_bigrams
}

///|
pub fn TokenPolicy::with_cjk_bigrams(
  self : TokenPolicy,
  cjk_bigrams : Bool,
) -> TokenPolicy {
  TokenPolicy::{
    min_length: self.min_length,
    split_identifiers: self.split_identifiers,
    lowercase: self.lowercase,
    cjk_bigrams,
    stop_words: self.stop_words.copy(),
  }
}

///|
pub fn TokenPolicy::stop_words(self : TokenPolicy) -> Array[String] {
  self.stop_words.copy()
}

///|
pub fn tokenize(text : String, policy : TokenPolicy) -> Array[Token] {
  let out : Array[Token] = []
  let chars = text.to_array()
  let n = chars.length()
  let mut i = 0
  while i < n {
    if !is_word_char(chars[i], policy) {
      i = i + 1
      continue
    }
    let mut j = i
    while j < n && is_word_char(chars[j], policy) {
      j = j + 1
    }
    emit_word_run(chars[i:j], policy, out)
    i = j
  }
  out
}

///|
fn emit_word_run(
  run : ArrayView[Char],
  policy : TokenPolicy,
  out : Array[Token],
) -> Unit {
  let n = run.length()
  if !policy.cjk_bigrams() {
    emit_plain_segment(String::from_array(run), policy, out)
    return
  }
  let mut i = 0
  while i < n {
    let mut j = i
    if is_cjk_char(run[i]) {
      while j < n && is_cjk_char(run[j]) {
        j = j + 1
      }
      emit_cjk_segment(run[i:j], policy, out)
    } else {
      while j < n && !is_cjk_char(run[j]) {
        j = j + 1
      }
      emit_plain_segment(String::from_array(run[i:j]), policy, out)
    }
    i = j
  }
}

///|
fn emit_plain_segment(
  segment : String,
  policy : TokenPolicy,
  out : Array[Token],
) -> Unit {
  if policy.split_identifiers() {
    for part in split_identifier(segment) {
      match accept_token(part, policy) {
        Some(token) => out.push(token)
        None => ()
      }
    }
  } else {
    match accept_token(segment, policy) {
      Some(token) => out.push(token)
      None => ()
    }
  }
}

///|
fn emit_cjk_segment(
  segment : ArrayView[Char],
  policy : TokenPolicy,
  out : Array[Token],
) -> Unit {
  let n = segment.length()
  let mut i = 0
  while i < n {
    let single = String::from_array(segment[i:i + 1]) // allow-code-unit-slice: ArrayView[Char] scalar slice
    match accept_token(single, policy) {
      Some(token) => out.push(token)
      None => ()
    }
    i = i + 1
  }
  let mut j = 0
  while j + 1 < n {
    let bigram = String::from_array(segment[j:j + 2])
    match accept_token(bigram, policy) {
      Some(token) => out.push(token)
      None => ()
    }
    j = j + 1
  }
}

///|
fn is_cjk_char(c : Char) -> Bool {
  let code = c.to_uint()
  (code >= 0x3040 && code <= 0x30FF) ||
  (code >= 0x3400 && code <= 0x4DBF) ||
  (code >= 0x4E00 && code <= 0x9FFF) ||
  (code >= 0xF900 && code <= 0xFAFF) ||
  (code >= 0xAC00 && code <= 0xD7AF)
}

///|
fn is_word_char(c : Char, policy : TokenPolicy) -> Bool {
  if c.is_ascii_alphabetic() || c.is_ascii_digit() {
    return true
  }
  if c == '_' {
    return !policy.split_identifiers()
  }
  if c.is_ascii() {
    return false
  }
  if c.is_numeric() {
    return true
  }
  if c.is_whitespace() || !c.is_printable() {
    return false
  }
  !is_non_ascii_symbol(c.to_uint())
}

///|
fn is_non_ascii_symbol(code : UInt32) -> Bool {
  (code >= 0x2000 && code <= 0x206F) ||
  (code >= 0x2190 && code <= 0x2BFF) ||
  (code >= 0x2E00 && code <= 0x2E7F) ||
  (code >= 0x3000 && code <= 0x303F) ||
  (code >= 0xFE10 && code <= 0xFE1F) ||
  (code >= 0xFE30 && code <= 0xFE6F) ||
  (code >= 0xFF01 && code <= 0xFF0F) ||
  (code >= 0xFF1A && code <= 0xFF20) ||
  (code >= 0xFF3B && code <= 0xFF40) ||
  (code >= 0xFF5B && code <= 0xFF65) ||
  (code >= 0xFFE0 && code <= 0xFFEE) ||
  (code >= 0x1F000 && code <= 0x1FAFF)
}

///|
fn is_case_boundary(chars : Array[Char], i : Int32) -> Bool {
  let prev = chars[i - 1]
  let cur = chars[i]
  if prev.is_ascii_lowercase() && cur.is_ascii_uppercase() {
    return true
  }
  prev.is_ascii_uppercase() &&
  cur.is_ascii_uppercase() &&
  i + 1 < chars.length() &&
  chars[i + 1].is_ascii_lowercase()
}

///|
fn split_identifier(run : String) -> Array[String] {
  let chars = run.to_array()
  let n = chars.length()
  let segments : Array[String] = []
  let current : Array[Char] = []
  let mut i = 0
  while i < n {
    if i > 0 && is_case_boundary(chars, i) {
      if current.length() > 0 {
        segments.push(String::from_array(current))
        current.clear()
      }
    }
    current.push(chars[i])
    i = i + 1
  }
  if current.length() > 0 {
    segments.push(String::from_array(current))
  }
  segments
}

///|
fn accept_token(segment : String, policy : TokenPolicy) -> Token? {
  let lowered = if policy.lowercase() { segment.to_lower() } else { segment }
  if lowered.char_length() < policy.min_length() {
    return None
  }
  if policy.stop_words.contains(lowered) {
    return None
  }
  Some(Token::{ text: lowered, })
}
