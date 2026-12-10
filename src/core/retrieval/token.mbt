///|
/// Default minimum token length (in Unicode code points) used by
/// `TokenPolicy::default`.
pub const DEFAULT_TOKEN_MIN_LENGTH : Int32 = 1

///|
/// Default identifier-splitting switch used by `TokenPolicy::default`.
pub const DEFAULT_SPLIT_IDENTIFIERS : Bool = true

///|
/// Default lowercasing switch used by `TokenPolicy::default`.
pub const DEFAULT_LOWERCASE : Bool = true

///|
/// One emitted token, in the order it occurs in the input.
///
/// Repeated terms appear as repeated tokens, so the occurrence count is
/// recoverable from the array; there is no implicit de-duplication or sorting.
#derive(Eq, Debug)
pub struct Token {
  text : String
}

///|
/// The normalised token text.
pub fn Token::text(self : Token) -> String {
  self.text
}

///|
/// Explicit, deterministic tokenization policy.
///
/// Every knob is a value supplied by the caller; the package contains no
/// environment-dependent, time-dependent or random defaults, and no built-in
/// stop-word list. An empty `stop_words` array means exactly "no stop words".
///
/// - `min_length`: minimum token length in Unicode code points, `>= 1`;
/// - `split_identifiers`: when true, `_` separates words and identifier case
///   changes (`camelCase`, `HTTPServer`) are split; when false, `_` is kept and
///   case changes are not split;
/// - `lowercase`: when true, ASCII uppercase letters are folded to lowercase
///   (the language standard library provides ASCII folding only; non-ASCII
///   letters are preserved as written);
/// - `stop_words`: explicit list compared exactly against the normalised token
///   text, so callers should supply forms consistent with `lowercase`.
#derive(Eq, Debug)
pub struct TokenPolicy {
  min_length : Int32
  split_identifiers : Bool
  lowercase : Bool
  stop_words : Array[String]
}

///|
/// Construct a token policy, rejecting a minimum length below `1`.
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
    stop_words: stop_words.copy(),
  })
}

///|
/// The documented default policy: minimum length 1, identifier splitting on,
/// ASCII lowercasing on, no stop words.
pub fn TokenPolicy::default() -> TokenPolicy {
  TokenPolicy::{
    min_length: DEFAULT_TOKEN_MIN_LENGTH,
    split_identifiers: DEFAULT_SPLIT_IDENTIFIERS,
    lowercase: DEFAULT_LOWERCASE,
    stop_words: [],
  }
}

///|
/// Minimum token length in Unicode code points.
pub fn TokenPolicy::min_length(self : TokenPolicy) -> Int32 {
  self.min_length
}

///|
/// Whether identifiers are split on `_` and case changes.
pub fn TokenPolicy::split_identifiers(self : TokenPolicy) -> Bool {
  self.split_identifiers
}

///|
/// Whether ASCII uppercase letters are folded to lowercase.
pub fn TokenPolicy::lowercase(self : TokenPolicy) -> Bool {
  self.lowercase
}

///|
/// The explicit stop-word list (empty means none).
pub fn TokenPolicy::stop_words(self : TokenPolicy) -> Array[String] {
  self.stop_words.copy()
}

///|
/// Tokenize text deterministically and language-independently.
///
/// Words are maximal runs of Unicode letters/digits (plus `_` when identifier
/// splitting is off). With splitting on, `snake_case` and `camelCase` /
/// `HTTPServer` are broken into separate tokens. Tokens are emitted in input
/// order; each token is lowercased when the policy asks for it and dropped when
/// shorter than `min_length` or present in the explicit stop-word list.
///
/// Unicode handling: non-ASCII digits are recognised via `Char::is_numeric`;
/// other non-ASCII characters are kept when printable and not part of a
/// punctuation/symbol block (General Punctuation, CJK Symbols and Punctuation,
/// full-width punctuation, emoji and similar), so CJK and accented letters are
/// preserved while CJK punctuation still separates words.
///
/// Empty input yields an empty array; the function never panics.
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
    let run = String::from_array(chars[i:j])
    if policy.split_identifiers() {
      for segment in split_identifier(run) {
        match accept_token(segment, policy) {
          Some(token) => out.push(token)
          None => ()
        }
      }
    } else {
      match accept_token(run, policy) {
        Some(token) => out.push(token)
        None => ()
      }
    }
    i = j
  }
  out
}

///|
/// Whether a character belongs to a token under the given policy.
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
/// Non-ASCII punctuation and symbol blocks treated as word separators.
///
/// The list is intentionally explicit and stable; characters outside it are
/// treated as word characters, which preserves letters of any script at the
/// cost of occasionally keeping an exotic symbol inside a token.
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
/// Whether position `i` starts a new identifier segment.
///
/// Two boundaries are recognised: lowercase-to-uppercase (`fooBar`) and the
/// last uppercase of an acronym run followed by a lowercase letter
/// (`HTTPServer` -> `HTTP` + `Server`). Digits never create a boundary.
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
/// Split one identifier run on case boundaries.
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
/// Normalise one segment and apply the length and stop-word filters.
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
