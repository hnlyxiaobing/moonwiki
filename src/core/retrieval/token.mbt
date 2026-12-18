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
/// Default CJK-bigram switch used by `TokenPolicy::default` and
/// `TokenPolicy::make` (ADR-020): CJK runs are expanded into single characters
/// and adjacent bigrams.
pub const DEFAULT_CJK_BIGRAMS : Bool = true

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
/// - `cjk_bigrams`: when true (ADR-020), each maximal CJK run
///   (Han, Hiragana, Katakana, Hangul) is expanded into its single characters
///   followed by its adjacent bigrams; non-CJK runs keep the exact pre-ADR-020
///   tokenization;
/// - `stop_words`: explicit list compared exactly against the normalised token
///   text, so callers should supply forms consistent with `lowercase`.
#derive(Eq, Debug)
pub struct TokenPolicy {
  min_length : Int32
  split_identifiers : Bool
  lowercase : Bool
  cjk_bigrams : Bool
  stop_words : Array[String]
}

///|
/// Construct a token policy, rejecting a minimum length below `1`.
///
/// The signature is unchanged by ADR-020: `cjk_bigrams` defaults to
/// `DEFAULT_CJK_BIGRAMS` (`true`). Use `TokenPolicy::with_cjk_bigrams` to
/// disable it.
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
/// The documented default policy: minimum length 1, identifier splitting on,
/// ASCII lowercasing on, CJK bigrams on, no stop words.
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
/// Whether CJK runs are expanded into single characters and adjacent bigrams
/// (ADR-020).
pub fn TokenPolicy::cjk_bigrams(self : TokenPolicy) -> Bool {
  self.cjk_bigrams
}

///|
/// Return a copy of the policy with the CJK-bigram switch replaced; all other
/// fields, including the copied stop-word list, are preserved (ADR-020).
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
/// CJK handling (ADR-020): when `policy.cjk_bigrams()` is true, each word run
/// is split into maximal CJK segments (Han, Hiragana, Katakana, Hangul) and
/// maximal non-CJK segments. A CJK segment `c0 c1 ... c(n-1)` emits, in input
/// order, every single character `c0, c1, ..., c(n-1)` followed by every
/// adjacent bigram `c0c1, c1c2, ..., c(n-2)c(n-1)`; a one-character segment
/// emits only its single character. Non-CJK segments keep the exact
/// pre-ADR-020 behaviour (identifier splitting, ASCII folding, min length and
/// stop words apply to every emitted candidate). With `cjk_bigrams` off the
/// whole tokenization is byte-for-byte the pre-ADR-020 behaviour.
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
    emit_word_run(chars[i:j], policy, out)
    i = j
  }
  out
}

///|
/// Emit the tokens of one maximal word run, applying the CJK segmentation when
/// the policy enables `cjk_bigrams` (ADR-020).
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
/// Emit a non-CJK segment with the pre-ADR-020 tokenization rules.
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
/// Emit a CJK segment: every single character in input order, then every
/// adjacent bigram in input order (ADR-020).
fn emit_cjk_segment(
  segment : ArrayView[Char],
  policy : TokenPolicy,
  out : Array[Token],
) -> Unit {
  let n = segment.length()
  let mut i = 0
  while i < n {
    let single = String::from_array(segment[i:i + 1])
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
/// Whether `c` belongs to a CJK script covered by ADR-020: Hiragana/Katakana
/// (0x3040-0x30FF), CJK Unified Ideographs Extension A (0x3400-0x4DBF),
/// CJK Unified Ideographs (0x4E00-0x9FFF), CJK Compatibility Ideographs
/// (0xF900-0xFAFF) and Hangul Syllables (0xAC00-0xD7AF).
fn is_cjk_char(c : Char) -> Bool {
  let code = c.to_uint()
  (code >= 0x3040 && code <= 0x30FF) ||
  (code >= 0x3400 && code <= 0x4DBF) ||
  (code >= 0x4E00 && code <= 0x9FFF) ||
  (code >= 0xF900 && code <= 0xFAFF) ||
  (code >= 0xAC00 && code <= 0xD7AF)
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
