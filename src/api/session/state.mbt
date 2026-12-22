// api/session: persisted workspace state schema v1 (architecture section 7.1).
//
// Split of responsibilities across the three layers (no duplicated rule owns the
// same decision twice):
//
//   * platform/local/state_file.mbt -- the bounded/safe file read and the
//     content digest; the atomic *write* is the durable publish transaction,
//     which applies the state target LAST (architecture section 7.2).
//   * this module -- the schema contract: v1 types, canonical (deterministic)
//     JSON, strict decoding with explicit corruption/version diagnostics, the
//     pure builder from a GenerateReport, and the session-level read entry.
//   * app/runner/publish.mbt -- the pure policy: what a page disposition means,
//     when a run may claim complete=true, and whether an existing state may be
//     used or must be rebuilt explicitly.
//
// The file is a *committed* product artifact (product-spec section 5.2), so the
// canonical form is deterministic: fixed key order (the same order architecture
// section 7.1 lists), pages and deps sorted by id/path, LF only, no absolute
// paths, no timestamps, no run ids, no tokens, no proxy/host/PID/lock/journal
// data. Unknown JSON fields are ignored while decoding so a newer additive minor
// stays readable; an unknown schema major is an explicit error, never a silent
// rewrite.
//
// Digest note: the repository has no SHA-256 implementation; every hash recorded
// here is the deterministic FNV-1a 64-bit content digest (16 lowercase hex) the
// durable transaction and the artifact writers already use. The field names keep
// the architecture's roles; the concrete algorithm is fixed by schema_version
// and a future change requires a new major rather than a silent drift.

// ---------------------------------------------------------------------------
// Contract constants
// ---------------------------------------------------------------------------

///|
/// The workspace-relative location of the generation state file.
///
/// Kept as a literal on purpose: platform/local and app/runner pin the same
/// cross-package contract independently (architecture section 7.1 /
/// product-spec section 5.2), and the tests assert the three copies agree.
pub let workspace_state_relative : String = ".moonwiki/state.json"

///|
/// The only supported state schema major version.
pub let workspace_state_schema_version : Int32 = 1

///|
/// The page-generation protocol version recorded in state.
///
/// The PageIr schema (page-json@1) combined with the rendered-citation
/// contract (citation-render@1) is the only publishable page protocol
/// (ADR-010 §G); it is part of the generation-policy hash and every page
/// fingerprint, so a protocol change invalidates the recorded provenance
/// without touching the state schema major. Historical tokens
/// (`page-json@1`, `markdown-fallback@1`) still decode so the CLI can gate
/// upgrades explicitly, but no new state is ever written with them.
pub let workspace_state_prompt_version : String = @document.OutputFormat::PageJson.protocol_version()

///|
/// The index schema version recorded in state (product-spec section 8.4).
pub let workspace_state_index_schema : Int32 = @usecases.page_index_schema_version

///|
/// Maximum JSON container nesting accepted by the state reader.
///
/// The real document is shallow (root object -> pages object -> page object ->
/// deps array -> dep object); the bound keeps adversarial input from exhausting
/// the stack. It is enforced when a container is opened.
const STATE_JSON_MAX_DEPTH : Int32 = 32

///|
/// Maximum characters of one identity token (page id, commit, hash, path).
///
/// A real token is far shorter; the bound turns a corrupted or hostile file
/// into an explicit diagnostic instead of unbounded memory use.
const STATE_TOKEN_MAX_CHARS : Int32 = 1024

// ---------------------------------------------------------------------------
// Errors
// ---------------------------------------------------------------------------

///|
/// Errors returned by the state decoder / builder.
///
/// Every expected failure is a Result; decoding never panics and never
/// rewrites the file it could not understand.
#derive(Eq, Debug)
pub(all) enum WorkspaceStateError {
  /// The bytes are not valid JSON (syntax, duplicate key, trailing text).
  InvalidJson(String)
  /// The JSON object has no schema_version field.
  MissingSchemaVersion
  /// The schema major is newer than this build understands.
  FutureSchemaVersion(Int32)
  /// The schema major is not a known version (only 1 exists).
  InvalidSchemaVersion(Int32)
  /// A field is missing, has the wrong type or violates a v1 invariant.
  InvalidField(String)
  /// The bytes do not match the expected committed content digest.
  HashMismatch(String)
}

///|
/// Render a stable, human-readable diagnostic for a state error.
pub fn WorkspaceStateError::message(self : WorkspaceStateError) -> String {
  match self {
    InvalidJson(detail) => "workspace state is not valid JSON: " + detail
    MissingSchemaVersion => "workspace state has no schema_version field"
    FutureSchemaVersion(version) =>
      "workspace state schema version " +
      version.to_string() +
      " is newer than this build supports (1)"
    InvalidSchemaVersion(version) =>
      "workspace state schema version " +
      version.to_string() +
      " is not supported (only 1 exists)"
    InvalidField(detail) => "workspace state field is invalid: " + detail
    HashMismatch(detail) =>
      "workspace state does not match its committed content digest: " + detail
  }
}

///|
/// Map one decode/validation error to the shared pure state-health vocabulary.
pub fn workspace_state_error_health(
  error : WorkspaceStateError,
) -> @runner.StateHealth {
  match error {
    InvalidJson(detail) => @runner.StateHealth::CorruptJson(detail)
    MissingSchemaVersion => @runner.StateHealth::MissingSchemaVersion
    FutureSchemaVersion(version) =>
      @runner.StateHealth::FutureSchemaVersion(version)
    InvalidSchemaVersion(version) =>
      @runner.StateHealth::InvalidState(
        "unsupported schema_version " + version.to_string(),
      )
    InvalidField(detail) => @runner.StateHealth::InvalidState(detail)
    HashMismatch(detail) => @runner.StateHealth::HashMismatch(detail)
  }
}

///|
/// Map a state error to the session error surface with the explicit rebuild path.
///
/// A corrupt/unreadable state is a configuration error (product-spec section
/// 6.4 exit code 2): the user must explicitly rebuild it; the tool never
/// silently overwrites it. The pure decision table (and the wording) lives in
/// app/runner so the cli, the api read entry and the adapter tests agree.
pub fn workspace_state_error_to_session(
  error : WorkspaceStateError,
) -> SessionError {
  let reason = match
    @runner.plan_state_gate(workspace_state_error_health(error)) {
    @runner.RebuildRequired(reason) => reason
    // Proceed is unreachable for an error; keep the mapping total and
    // conservative (rebuild is always the safe path for unusable state).
    @runner.Proceed => "workspace state cannot be used"
  }
  InvalidInput(@runner.state_rebuild_guidance(reason))
}

// ---------------------------------------------------------------------------
// Strict JSON reader (same technique as the page-IR reader in core/document)
// ---------------------------------------------------------------------------

///|
/// A parsed JSON value. Numbers keep their raw token so integer-only fields can
/// reject fractions and exponents instead of silently truncating them. Object
/// fields keep their insertion order; duplicate keys are rejected by the parser.
priv enum StateJsonValue {
  JsonNull
  JsonBool(Bool)
  JsonNumber(String)
  JsonText(String)
  JsonArray(Array[StateJsonValue])
  JsonObject(Array[(String, StateJsonValue)])
}

///|
/// The JSON type name used in diagnostics.
fn state_json_kind(value : StateJsonValue) -> String {
  match value {
    JsonNull => "null"
    JsonBool(_) => "boolean"
    JsonNumber(_) => "number"
    JsonText(_) => "string"
    JsonArray(_) => "array"
    JsonObject(_) => "object"
  }
}

///|
/// Cursor over the raw text (offsets are code-unit offsets).
priv struct StateJsonParser {
  text : String
  mut pos : Int32
}

///|
/// The current code unit, or None at end of input.
fn StateJsonParser::peek(self : StateJsonParser) -> Int32? {
  if self.pos < self.text.length() {
    Some(self.text.at(self.pos).to_int())
  } else {
    None
  }
}

///|
/// Format a syntax diagnostic with the current offset.
fn StateJsonParser::syntax(
  self : StateJsonParser,
  detail : String,
) -> WorkspaceStateError {
  InvalidJson(detail + " at offset " + self.pos.to_string())
}

///|
/// Skip JSON whitespace.
fn StateJsonParser::skip_whitespace(self : StateJsonParser) -> Unit {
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
fn state_is_digit(code : Int32) -> Bool {
  code >= 48 && code <= 57
}

///|
/// The value of one ASCII hex digit, or -1.
fn state_hex_value(code : Int32) -> Int32 {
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
/// Parse one JSON value at the cursor.
fn StateJsonParser::parse_value(
  self : StateJsonParser,
  depth : Int32,
) -> Result[StateJsonValue, WorkspaceStateError] {
  match self.peek() {
    None => Err(self.syntax("unexpected end of input"))
    Some(code) =>
      if code == 123 {
        self.parse_object(depth)
      } else if code == 91 {
        self.parse_array(depth)
      } else if code == 34 {
        match self.parse_string() {
          Ok(text) => Ok(JsonText(text))
          Err(e) => Err(e)
        }
      } else if code == 116 {
        self.parse_literal("true", JsonBool(true))
      } else if code == 102 {
        self.parse_literal("false", JsonBool(false))
      } else if code == 110 {
        self.parse_literal("null", JsonNull)
      } else if code == 45 || state_is_digit(code) {
        self.parse_number()
      } else {
        Err(self.syntax("unexpected character"))
      }
  }
}

///|
/// Parse a JSON literal keyword and advance past it.
fn StateJsonParser::parse_literal(
  self : StateJsonParser,
  word : String,
  value : StateJsonValue,
) -> Result[StateJsonValue, WorkspaceStateError] {
  let n = word.length()
  if self.pos + n > self.text.length() {
    return Err(self.syntax("truncated literal"))
  }
  if self.text[self.pos:self.pos + n] != word {
    return Err(self.syntax("invalid literal"))
  }
  self.pos = self.pos + n
  Ok(value)
}

///|
/// Parse a JSON number and keep its exact source token.
fn StateJsonParser::parse_number(
  self : StateJsonParser,
) -> Result[StateJsonValue, WorkspaceStateError] {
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
      } else if state_is_digit(code) {
        while self.peek() != None &&
              state_is_digit(self.text.at(self.pos).to_int()) {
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
              state_is_digit(self.text.at(self.pos).to_int()) {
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
              state_is_digit(self.text.at(self.pos).to_int()) {
          self.pos = self.pos + 1
        }
        if self.pos == exp_start {
          return Err(self.syntax("expected a digit in exponent"))
        }
      }
    None => ()
  }
  Ok(JsonNumber(self.text[start:self.pos].to_owned()))
}

///|
/// Parse a JSON string, decoding the standard escape sequences.
fn StateJsonParser::parse_string(
  self : StateJsonParser,
) -> Result[String, WorkspaceStateError] {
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
fn StateJsonParser::parse_escape(
  self : StateJsonParser,
) -> Result[String, WorkspaceStateError] {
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
/// Decode a unicode escape (including a surrogate pair) into one character.
fn StateJsonParser::parse_unicode_escape(
  self : StateJsonParser,
) -> Result[String, WorkspaceStateError] {
  let first = match self.parse_hex4() {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  if first >= 0xD800 && first <= 0xDBFF {
    if self.pos + 1 < self.text.length() &&
      self.text.at(self.pos).to_int() == 92 &&
      self.text.at(self.pos + 1).to_int() == 117 {
      self.pos = self.pos + 2
      let second = match self.parse_hex4() {
        Ok(value) => value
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
fn StateJsonParser::parse_hex4(
  self : StateJsonParser,
) -> Result[Int32, WorkspaceStateError] {
  let mut value = 0
  let mut i = 0
  while i < 4 {
    match self.peek() {
      None => return Err(self.syntax("truncated unicode escape"))
      Some(code) => {
        let digit = state_hex_value(code)
        if digit < 0 {
          return Err(self.syntax("invalid unicode escape"))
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
/// Parse a JSON array. depth counts the containers already open.
fn StateJsonParser::parse_array(
  self : StateJsonParser,
  depth : Int32,
) -> Result[StateJsonValue, WorkspaceStateError] {
  if depth >= STATE_JSON_MAX_DEPTH {
    return Err(
      self.syntax("nesting depth exceeds " + STATE_JSON_MAX_DEPTH.to_string()),
    )
  }
  self.pos = self.pos + 1
  let items : Array[StateJsonValue] = []
  self.skip_whitespace()
  match self.peek() {
    None => return Err(self.syntax("unterminated array"))
    Some(code) =>
      if code == 93 {
        self.pos = self.pos + 1
        return Ok(JsonArray(items))
      }
  }
  let mut running = true
  while running {
    self.skip_whitespace()
    let item = match self.parse_value(depth + 1) {
      Ok(value) => value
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
  Ok(JsonArray(items))
}

///|
/// Parse a JSON object, rejecting duplicate keys.
fn StateJsonParser::parse_object(
  self : StateJsonParser,
  depth : Int32,
) -> Result[StateJsonValue, WorkspaceStateError] {
  if depth >= STATE_JSON_MAX_DEPTH {
    return Err(
      self.syntax("nesting depth exceeds " + STATE_JSON_MAX_DEPTH.to_string()),
    )
  }
  self.pos = self.pos + 1
  let fields : Array[(String, StateJsonValue)] = []
  self.skip_whitespace()
  match self.peek() {
    None => return Err(self.syntax("unterminated object"))
    Some(code) =>
      if code == 125 {
        self.pos = self.pos + 1
        return Ok(JsonObject(fields))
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
        return Err(InvalidJson("duplicate object key '" + key + "'"))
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
      Ok(value) => value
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
  Ok(JsonObject(fields))
}

///|
/// Parse one complete JSON document; trailing non-whitespace input is rejected.
fn state_parse_json(
  text : String,
) -> Result[StateJsonValue, WorkspaceStateError] {
  let parser = StateJsonParser::{ text, pos: 0, }
  parser.skip_whitespace()
  let value = match parser.parse_value(0) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  parser.skip_whitespace()
  if parser.pos != text.length() {
    return Err(parser.syntax("trailing characters after the JSON value"))
  }
  Ok(value)
}

// ---------------------------------------------------------------------------
// Canonical JSON writer
// ---------------------------------------------------------------------------

///|
/// One lowercase hexadecimal digit for value in 0..=15.
fn state_hex_digit(value : Int32) -> String {
  let digits = "0123456789abcdef"
  digits[value:value + 1].to_owned()
}

///|
/// Two lowercase hexadecimal digits for a byte in 0..=255.
fn state_hex_byte(value : Int32) -> String {
  state_hex_digit(value / 16) + state_hex_digit(value % 16)
}

///|
/// JSON string body escaping (without the surrounding quotes).
///
/// The same RFC 8259 rule as the report/index writers: quote, reverse solidus,
/// newline, carriage return, tab and the remaining C0 controls are escaped; all
/// other characters are emitted as raw UTF-8 so the canonical bytes are stable.
fn state_json_escape(text : String) -> String {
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
      out = out + "\\u00" + state_hex_byte(code)
    } else {
      out = out + c.to_string()
    }
  }
  out
}

///|
/// A JSON string literal, including the surrounding quotes.
fn state_json_string(text : String) -> String {
  "\"" + state_json_escape(text) + "\""
}

///|
/// A JSON string literal for an optional value; None becomes null.
fn state_json_optional(value : String?) -> String {
  match value {
    Some(text) => state_json_string(text)
    None => "null"
  }
}

///|
/// A JSON boolean literal.
fn state_json_bool(value : Bool) -> String {
  if value {
    "true"
  } else {
    "false"
  }
}

// ---------------------------------------------------------------------------
// Value types
// ---------------------------------------------------------------------------

///|
/// One declared dependency of a page: a repository-relative source path plus the
/// content hash observed for it at generation time.
pub(all) struct WorkspaceStateDependency {
  /// Repository-relative path (forward slashes, no escape).
  path : String
  /// Content hash the page was generated from.
  hash : String
}

///|
/// The recorded provenance of one page (architecture section 7.1).
///
/// The optional fields are genuinely absent for pages that were never
/// generated: a failed or pending page has no published artifact, so it carries
/// no last-generated hash, no observed hash and no summary hash. The hash
/// fields are opaque deterministic digests (see the module note).
pub(all) struct WorkspaceStatePage {
  /// Stable page identity (plan package id, never a file path).
  page_id : String
  /// What happened to the page in the run that produced this state.
  status : @runner.StatePageStatus
  /// The snapshot commit the page's content was generated from, when known.
  source_commit : String?
  /// Hash of the exact page content written last (manual-edit detection base).
  last_generated_hash : String?
  /// Hash observed on disk when this state was published; equal to
  /// last_generated_hash for a freshly published page.
  observed_hash : String?
  /// Full page generation fingerprint recorded for cache/invalidation.
  generation_fingerprint : String?
  /// Whether the next run must regenerate this page.
  pending_regeneration : Bool
  /// Declared source dependencies, sorted by path.
  deps : Array[WorkspaceStateDependency]
  /// Hash of the module summary this page was rendered from, when known.
  summary_hash : String?
  /// ADR-027: compact body-length floor persisted when a compact output
  /// budget lowered this page's completeness contract below the full kind
  /// minimum. Absent for full-contract and older pages.
  compact_min_chars : Int32?
}

///|
/// The persisted citation-link policy of a generation run (ADR-016).
///
/// `mode` is the canonical CLI spelling (`relative` / `remote` / `none`);
/// `output_dir_depth` is the `--out` depth used for relative prefixes;
/// `remote_base` is a credential-free absolute http(s) URL without a trailing
/// slash; `resolved_commit` is the snapshot commit (absent for local
/// directories); `min_source_citation_ratio_bps` is the ADR-017 gate threshold.
/// Unknown state fields stay ignored; this record is additive.
#derive(Eq, Debug)
pub(all) struct WorkspaceCitationPolicy {
  mode : String
  output_dir_depth : Int32
  remote_base : String?
  resolved_commit : String?
  min_source_citation_ratio_bps : Int32
}

///|
/// Build a validated citation policy record.
///
/// Rejects unknown modes, negative/absurd depths, out-of-range ratios,
/// incomplete remote coordinates (`remote` requires both base and commit),
/// and any base that carries userinfo, a query/fragment, a non-http(s) scheme
/// or a trailing slash (the canonical form strips it).
pub fn WorkspaceCitationPolicy::make(
  mode : String,
  output_dir_depth : Int32,
  remote_base : String?,
  resolved_commit : String?,
  min_source_citation_ratio_bps : Int32,
) -> Result[WorkspaceCitationPolicy, WorkspaceStateError] {
  let policy = WorkspaceCitationPolicy::{
    mode,
    output_dir_depth,
    remote_base,
    resolved_commit,
    min_source_citation_ratio_bps,
  }
  match state_validate_citation_policy(policy) {
    Ok(_) => Ok(policy)
    Err(e) => Err(e)
  }
}

///|
/// The persisted workspace state, schema version 1 (architecture section 7.1).
///
/// Canonical invariant (enforced by make and by the decoder): pages are sorted
/// by page_id, dependency lists are sorted by path, and every string is a
/// non-empty clean identifier. complete=false must never be interpreted as
/// "every page comes from commit"; each page's status/source_commit is the fact.
pub(all) struct WorkspaceState {
  /// Schema major version (always 1 for this type).
  schema_version : Int32
  /// The target/current commit of the run; None for a local-directory source.
  commit : String?
  /// Additive ADR-015 reason for an absent commit (`local-directory-no-commit`
  /// when the snapshot source is a local directory). `None` when a commit is
  /// present, for legacy state files without the field, or when unknown.
  commit_reason : String?
  /// The inventory snapshot identity the recorded pages were generated from.
  snapshot_id : String
  /// The last commit at which a complete generation was published.
  last_complete_commit : String?
  /// Whether every planned page was generated (see app/runner policy).
  complete : Bool
  /// Deterministic hash of the plan this state was produced from.
  plan_hash : String
  /// Deterministic hash of the generation policy identity.
  generation_policy_hash : String
  /// Page-generation protocol version (page-json@1).
  prompt_version : String
  /// Index schema version recorded with this generation.
  index_schema : Int32
  /// Citation-link policy recorded by the run that wrote this state
  /// (ADR-016). `None` for legacy state files written before the field existed.
  citation_policy : WorkspaceCitationPolicy?
  /// ADR-033 Phase 3 additive generator mode (absent for legacy llm state).
  generator : String?
  /// ADR-033 Phase 3 additive slot schema version (non-llm modes only).
  slot_schema_version : Int32?
  /// Per-page provenance, sorted by page_id.
  pages : Array[WorkspaceStatePage]
}

// ---------------------------------------------------------------------------
// Validation helpers
// ---------------------------------------------------------------------------

///|
/// Whether text is a clean non-empty identifier: no control characters and a
/// bounded length.
fn state_clean_token(text : String) -> Bool {
  if text.length() == 0 || text.length() > STATE_TOKEN_MAX_CHARS {
    return false
  }
  for c in text {
    let code = c.to_int()
    if code < 32 || code == 127 {
      return false
    }
  }
  true
}

///|
/// Whether a page id is a safe plan identity (never an absolute/escaping path).
///
/// A page id is the planner's package identity (for example "src/app"), not a
/// filesystem target, so it must simply not look like an absolute path or an
/// escaping relative path and must not contain control characters.
fn state_safe_page_id(page_id : String) -> Bool {
  if !state_clean_token(page_id) {
    return false
  }
  if page_id.has_prefix("/") ||
    page_id.has_prefix("\\") ||
    page_id.has_prefix("../") {
    return false
  }
  if page_id.length() >= 2 && page_id.at(1).to_int() == 58 {
    let first = page_id.at(0).to_int()
    if (first >= 65 && first <= 90) || (first >= 97 && first <= 122) {
      // "C:" / "c:" drive prefix.
      return false
    }
  }
  for part in page_id.split("/") {
    if part.to_owned() == ".." {
      return false
    }
  }
  true
}

///|
/// Validate a repository-relative dependency path and return its normalized form.
fn state_checked_dep_path(path : String) -> Result[String, WorkspaceStateError] {
  if !state_clean_token(path) {
    return Err(
      InvalidField("dependency path is empty or contains control characters"),
    )
  }
  match @local.normalize(path) {
    Ok(normalized) =>
      if normalized == path {
        Ok(path)
      } else {
        Err(InvalidField("dependency path is not in normalized form: " + path))
      }
    Err(e) =>
      Err(InvalidField("unsafe dependency path '" + path + "': " + e.message()))
  }
}

///|
/// Validate one page entry and enforce the v1 per-page invariants.
fn state_validate_page(
  page : WorkspaceStatePage,
) -> Result[Unit, WorkspaceStateError] {
  if !state_safe_page_id(page.page_id) {
    return Err(InvalidField("invalid page id: '" + page.page_id + "'"))
  }
  if page.pending_regeneration != page.status.needs_regeneration() {
    return Err(
      InvalidField(
        "page '" +
        page.page_id +
        "' has an inconsistent pending_regeneration flag",
      ),
    )
  }
  match page.status {
    @runner.Generated => {
      match page.last_generated_hash {
        Some(hash) =>
          if !state_clean_token(hash) {
            return Err(
              InvalidField(
                "page '" + page.page_id + "' has an invalid last_generated_hash",
              ),
            )
          }
        None =>
          return Err(
            InvalidField(
              "generated page '" + page.page_id + "' has no last_generated_hash",
            ),
          )
      }
      match page.generation_fingerprint {
        Some(fingerprint) =>
          if !state_clean_token(fingerprint) {
            return Err(
              InvalidField(
                "page '" +
                page.page_id +
                "' has an invalid generation_fingerprint",
              ),
            )
          }
        None =>
          return Err(
            InvalidField(
              "generated page '" +
              page.page_id +
              "' has no generation_fingerprint",
            ),
          )
      }
    }
    _ => ()
  }
  match page.last_generated_hash {
    Some(hash) =>
      if !state_clean_token(hash) {
        return Err(
          InvalidField("page '" + page.page_id + "' has an invalid hash"),
        )
      }
    None => ()
  }
  match page.observed_hash {
    Some(hash) =>
      if !state_clean_token(hash) {
        return Err(
          InvalidField(
            "page '" + page.page_id + "' has an invalid observed hash",
          ),
        )
      }
    None => ()
  }
  match page.generation_fingerprint {
    Some(fingerprint) =>
      if !state_clean_token(fingerprint) {
        return Err(
          InvalidField(
            "page '" + page.page_id + "' has an invalid generation fingerprint",
          ),
        )
      }
    None => ()
  }
  match page.summary_hash {
    Some(hash) =>
      if !state_clean_token(hash) {
        return Err(
          InvalidField(
            "page '" + page.page_id + "' has an invalid summary hash",
          ),
        )
      }
    None => ()
  }
  match page.compact_min_chars {
    Some(value) =>
      if value <= 0 || value > 16_384 {
        return Err(
          InvalidField(
            "page '" + page.page_id + "' has an invalid compact_min_chars",
          ),
        )
      }
    None => ()
  }
  match page.source_commit {
    Some(commit) =>
      if !state_clean_token(commit) {
        return Err(
          InvalidField(
            "page '" + page.page_id + "' has an invalid source commit",
          ),
        )
      }
    None => ()
  }
  let mut previous = ""
  let mut first = true
  for dep in page.deps {
    if !state_clean_token(dep.hash) {
      return Err(
        InvalidField(
          "page '" + page.page_id + "' dependency has an invalid hash",
        ),
      )
    }
    match state_checked_dep_path(dep.path) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    if !first && previous.compare(dep.path) > 0 {
      return Err(
        InvalidField(
          "page '" + page.page_id + "' dependencies are not sorted by path",
        ),
      )
    }
    previous = dep.path
    first = false
  }
  Ok(())
}

///|
/// Whether a string is a normalized, credential-free absolute http(s) base.
///
/// Credentials must never enter a URL, log or state artifact (architecture
/// §9.2), so userinfo, query strings and fragments are rejected.
fn state_valid_remote_base(base : String) -> Bool {
  if !state_clean_token(base) {
    return false
  }
  for c in base {
    let code = c.to_int()
    if code <= 32 ||
      c == '<' ||
      c == '>' ||
      c == '"' ||
      c == '\'' ||
      c == '`' ||
      c == '\\' ||
      c == '?' ||
      c == '#' {
      return false
    }
  }
  if base.has_suffix("/") {
    return false
  }
  let lowered = base.to_lower()
  let rest = if lowered.has_prefix("https://") {
    base[8:base.length()].to_owned()
  } else if lowered.has_prefix("http://") {
    base[7:base.length()].to_owned()
  } else {
    return false
  }
  if rest.length() == 0 {
    return false
  }
  let mut authority_end = 0
  while authority_end < rest.length() {
    let c = rest.at(authority_end)
    if c == '/' || c == '?' || c == '#' {
      break
    }
    if c == '@' {
      return false
    }
    authority_end = authority_end + 1
  }
  authority_end > 0
}

///|
/// Validate one citation policy record against the schema invariants.
fn state_validate_citation_policy(
  policy : WorkspaceCitationPolicy,
) -> Result[Unit, WorkspaceStateError] {
  let mode_ok = policy.mode == "relative" ||
    policy.mode == "remote" ||
    policy.mode == "none"
  if !mode_ok {
    return Err(
      InvalidField("citation_policy.mode must be relative|remote|none"),
    )
  }
  if policy.output_dir_depth < 0 || policy.output_dir_depth > 64 {
    return Err(InvalidField("citation_policy.output_dir_depth is out of range"))
  }
  if policy.min_source_citation_ratio_bps < 0 ||
    policy.min_source_citation_ratio_bps > 10_000 {
    return Err(
      InvalidField(
        "citation_policy.min_source_citation_ratio_bps must be in 0..=10000",
      ),
    )
  }
  match policy.remote_base {
    Some(base) =>
      if !state_valid_remote_base(base) {
        return Err(
          InvalidField(
            "citation_policy.remote_base must be a normalized credential-free absolute http(s) URL",
          ),
        )
      }
    None => ()
  }
  match policy.resolved_commit {
    Some(commit) =>
      if !state_clean_token(commit) || commit.contains_char(' ') {
        return Err(InvalidField("citation_policy.resolved_commit is invalid"))
      }
    None => ()
  }
  if policy.mode == "remote" {
    if policy.remote_base == None || policy.resolved_commit == None {
      return Err(
        InvalidField(
          "citation_policy mode remote requires remote_base and resolved_commit",
        ),
      )
    }
  }
  Ok(())
}

///|
/// Validate the whole state and normalize it to canonical order.
pub fn WorkspaceState::make(
  schema_version : Int32,
  commit : String?,
  snapshot_id : String,
  last_complete_commit : String?,
  complete : Bool,
  plan_hash : String,
  generation_policy_hash : String,
  prompt_version : String,
  index_schema : Int32,
  pages : Array[WorkspaceStatePage],
  citation_policy? : WorkspaceCitationPolicy,
  commit_reason? : String,
  generator? : String,
  slot_schema_version? : Int32,
) -> Result[WorkspaceState, WorkspaceStateError] {
  if schema_version != workspace_state_schema_version {
    return Err(FutureSchemaVersion(schema_version))
  }
  if !state_clean_token(snapshot_id) {
    return Err(
      InvalidField("snapshot_id is empty or contains control characters"),
    )
  }
  if !state_clean_token(plan_hash) {
    return Err(
      InvalidField("plan_hash is empty or contains control characters"),
    )
  }
  if !state_clean_token(generation_policy_hash) {
    return Err(
      InvalidField(
        "generation_policy_hash is empty or contains control characters",
      ),
    )
  }
  if !state_clean_token(prompt_version) {
    return Err(InvalidField("prompt_version is empty"))
  }
  if index_schema != workspace_state_index_schema {
    return Err(
      InvalidField(
        "index_schema " + index_schema.to_string() + " is not supported",
      ),
    )
  }
  match commit {
    Some(value) =>
      if !state_clean_token(value) {
        return Err(
          InvalidField("commit is empty or contains control characters"),
        )
      }
    None => ()
  }
  match last_complete_commit {
    Some(value) =>
      if !state_clean_token(value) {
        return Err(
          InvalidField(
            "last_complete_commit is empty or contains control characters",
          ),
        )
      }
    None => ()
  }
  match commit_reason {
    Some(value) =>
      if !state_clean_token(value) {
        return Err(
          InvalidField("commit_reason is empty or contains control characters"),
        )
      }
    None => ()
  }
  let sorted = pages.copy()
  sorted.sort_by(fn(a, b) { a.page_id.compare(b.page_id) })
  let mut index = 1
  while index < sorted.length() {
    if sorted[index].page_id == sorted[index - 1].page_id {
      return Err(InvalidField("duplicate page id: " + sorted[index].page_id))
    }
    index = index + 1
  }
  for page in sorted {
    match state_validate_page(page) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  if complete && sorted.length() == 0 {
    return Err(InvalidField("complete=true requires at least one page"))
  }
  if complete {
    for page in sorted {
      if page.status.needs_regeneration() {
        return Err(
          InvalidField(
            "complete=true while page '" + page.page_id + "' is not generated",
          ),
        )
      }
    }
  }
  match citation_policy {
    Some(policy) =>
      match state_validate_citation_policy(policy) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
    None => ()
  }
  match generator {
    Some(value) =>
      if value != "llm" && value != "hybrid" && value != "deterministic" {
        return Err(InvalidField("generator is not a known mode"))
      }
    None => ()
  }
  match slot_schema_version {
    Some(value) =>
      if value <= 0 {
        return Err(InvalidField("slot_schema_version must be positive"))
      }
    None => ()
  }
  Ok(WorkspaceState::{
    schema_version,
    commit,
    commit_reason,
    snapshot_id,
    last_complete_commit,
    complete,
    plan_hash,
    generation_policy_hash,
    prompt_version,
    index_schema,
    citation_policy,
    generator,
    slot_schema_version,
    pages: sorted,
  })
}

///|
/// JSON serialization of the additive citation policy (`null` when absent).
fn state_citation_policy_json(policy : WorkspaceCitationPolicy?) -> String {
  match policy {
    None => "null"
    Some(value) =>
      "{\"mode\":" +
      state_json_string(value.mode) +
      ",\"output_dir_depth\":" +
      value.output_dir_depth.to_string() +
      ",\"remote_base\":" +
      state_json_optional(value.remote_base) +
      ",\"resolved_commit\":" +
      state_json_optional(value.resolved_commit) +
      ",\"min_source_citation_ratio_bps\":" +
      value.min_source_citation_ratio_bps.to_string() +
      "}"
  }
}

///|
/// Render the canonical JSON of one state (architecture section 7.1).
///
/// Key order is fixed and equal to the order the architecture lists; pages are
/// sorted by page_id (already guaranteed by make/decode) and dependencies by
/// path. The output is LF-only, has no trailing newline and contains no
/// absolute paths, run ids or timestamps, so equal state always serializes to
/// byte-equal artifacts.
pub fn WorkspaceState::to_json(self : WorkspaceState) -> String {
  let mut out = "{\"schema_version\":" + self.schema_version.to_string()
  out = out + ",\"commit\":" + state_json_optional(self.commit)
  out = out + ",\"snapshot_id\":" + state_json_string(self.snapshot_id)
  out = out +
    ",\"last_complete_commit\":" +
    state_json_optional(self.last_complete_commit)
  out = out + ",\"complete\":" + state_json_bool(self.complete)
  out = out + ",\"plan_hash\":" + state_json_string(self.plan_hash)
  out = out +
    ",\"generation_policy_hash\":" +
    state_json_string(self.generation_policy_hash)
  out = out + ",\"prompt_version\":" + state_json_string(self.prompt_version)
  out = out + ",\"index_schema\":" + self.index_schema.to_string()
  out = out +
    ",\"citation_policy\":" +
    state_citation_policy_json(self.citation_policy)
  // Additive ADR-015 member: explicit missing-commit reason (`null` when a
  // commit is present or the reason is unknown); old state without it decodes.
  out = out + ",\"commit_reason\":" + state_json_optional(self.commit_reason)
  match self.generator {
    Some(value) => out = out + ",\"generator\":" + state_json_string(value)
    None => ()
  }
  match self.slot_schema_version {
    Some(value) => out = out + ",\"slot_schema_version\":" + value.to_string()
    None => ()
  }
  out = out + ",\"pages\":{"
  let mut first_page = true
  for page in self.pages {
    if !first_page {
      out = out + ","
    }
    first_page = false
    out = out + state_json_string(page.page_id) + ":"
    out = out + "{\"status\":" + state_json_string(page.status.token())
    out = out + ",\"source_commit\":" + state_json_optional(page.source_commit)
    out = out +
      ",\"last_generated_hash\":" +
      state_json_optional(page.last_generated_hash)
    out = out + ",\"observed_hash\":" + state_json_optional(page.observed_hash)
    out = out +
      ",\"generation_fingerprint\":" +
      state_json_optional(page.generation_fingerprint)
    out = out +
      ",\"pending_regeneration\":" +
      state_json_bool(page.pending_regeneration)
    out = out + ",\"deps\":["
    let mut first_dep = true
    for dep in page.deps {
      if !first_dep {
        out = out + ","
      }
      first_dep = false
      out = out + "{\"path\":" + state_json_string(dep.path)
      out = out + ",\"hash\":" + state_json_string(dep.hash) + "}"
    }
    out = out + "]"
    out = out + ",\"summary_hash\":" + state_json_optional(page.summary_hash)
    match page.compact_min_chars {
      Some(value) => out = out + ",\"compact_min_chars\":" + value.to_string()
      None => ()
    }
    out = out + "}"
  }
  out = out + "}}"
  out
}

// ---------------------------------------------------------------------------
// Strict decoder (schema validation with explicit diagnostics)
// ---------------------------------------------------------------------------

///|
/// Look up a field in a decoded JSON object.
fn state_field(
  fields : Array[(String, StateJsonValue)],
  name : String,
) -> StateJsonValue? {
  for pair in fields {
    if pair.0 == name {
      return Some(pair.1)
    }
  }
  None
}

///|
/// Require a JSON object and return its fields.
fn state_object_fields(
  value : StateJsonValue,
  path : String,
) -> Result[Array[(String, StateJsonValue)], WorkspaceStateError] {
  match value {
    JsonObject(fields) => Ok(fields)
    other =>
      Err(
        InvalidField(
          path + " must be an object, found " + state_json_kind(other),
        ),
      )
  }
}

///|
/// Decode a required non-empty string field.
fn state_required_string(
  fields : Array[(String, StateJsonValue)],
  name : String,
  path : String,
) -> Result[String, WorkspaceStateError] {
  match state_field(fields, name) {
    None => Err(InvalidField(path + "." + name + " is missing"))
    Some(value) =>
      match value {
        JsonText(text) =>
          if state_clean_token(text) {
            Ok(text)
          } else {
            Err(InvalidField(path + "." + name + " is empty or invalid"))
          }
        other =>
          Err(
            InvalidField(
              path +
              "." +
              name +
              " must be a string, found " +
              state_json_kind(other),
            ),
          )
      }
  }
}

///|
/// Decode an optional string field (absent or null both mean None).
fn state_optional_string(
  fields : Array[(String, StateJsonValue)],
  name : String,
  path : String,
) -> Result[String?, WorkspaceStateError] {
  match state_field(fields, name) {
    None => Ok(None)
    Some(value) =>
      match value {
        JsonNull => Ok(None)
        JsonText(text) =>
          if state_clean_token(text) {
            Ok(Some(text))
          } else {
            Err(InvalidField(path + "." + name + " is empty or invalid"))
          }
        other =>
          Err(
            InvalidField(
              path +
              "." +
              name +
              " must be a string or null, found " +
              state_json_kind(other),
            ),
          )
      }
  }
}

///|
/// Decode an optional positive integer field (absent or null mean None).
fn state_optional_int(
  fields : Array[(String, StateJsonValue)],
  name : String,
  path : String,
) -> Result[Int32?, WorkspaceStateError] {
  match state_field(fields, name) {
    None => Ok(None)
    Some(value) =>
      match value {
        JsonNull => Ok(None)
        JsonNumber(token) =>
          match state_parse_int(token) {
            Some(number) =>
              if number > 0 {
                Ok(Some(number))
              } else {
                Err(
                  InvalidField(
                    path + "." + name + " must be a positive integer",
                  ),
                )
              }
            None =>
              Err(
                InvalidField(
                  path +
                  "." +
                  name +
                  " must be a positive integer, found '" +
                  token +
                  "'",
                ),
              )
          }
        other =>
          Err(
            InvalidField(
              path +
              "." +
              name +
              " must be a number or null, found " +
              state_json_kind(other),
            ),
          )
      }
  }
}

///|
/// Decode a required boolean field.
fn state_required_bool(
  fields : Array[(String, StateJsonValue)],
  name : String,
  path : String,
) -> Result[Bool, WorkspaceStateError] {
  match state_field(fields, name) {
    None => Err(InvalidField(path + "." + name + " is missing"))
    Some(value) =>
      match value {
        JsonBool(flag) => Ok(flag)
        other =>
          Err(
            InvalidField(
              path +
              "." +
              name +
              " must be a boolean, found " +
              state_json_kind(other),
            ),
          )
      }
  }
}

///|
/// Decode a required non-negative integer field.
fn state_required_int(
  fields : Array[(String, StateJsonValue)],
  name : String,
  path : String,
) -> Result[Int32, WorkspaceStateError] {
  match state_field(fields, name) {
    None => Err(InvalidField(path + "." + name + " is missing"))
    Some(value) =>
      match value {
        JsonNumber(token) =>
          match state_parse_int(token) {
            Some(number) => Ok(number)
            None =>
              Err(
                InvalidField(
                  path +
                  "." +
                  name +
                  " must be a non-negative integer, found '" +
                  token +
                  "'",
                ),
              )
          }
        other =>
          Err(
            InvalidField(
              path +
              "." +
              name +
              " must be a number, found " +
              state_json_kind(other),
            ),
          )
      }
  }
}

///|
/// Parse one raw JSON number token as a small non-negative Int32.
fn state_parse_int(token : String) -> Int32? {
  if token.length() == 0 || token.length() > 9 {
    return None
  }
  let mut value : Int32 = 0
  for c in token {
    let code = c.to_int()
    if !state_is_digit(code) {
      return None
    }
    if value > 214748364 {
      return None
    }
    value = value * 10 + (code - 48)
  }
  Some(value)
}

///|
/// Decode one dependency object.
fn state_decode_dep(
  value : StateJsonValue,
  path : String,
) -> Result[WorkspaceStateDependency, WorkspaceStateError] {
  let fields = match state_object_fields(value, path) {
    Ok(fields) => fields
    Err(e) => return Err(e)
  }
  let dep_path = match state_required_string(fields, "path", path) {
    Ok(text) => text
    Err(e) => return Err(e)
  }
  let checked = match state_checked_dep_path(dep_path) {
    Ok(text) => text
    Err(e) => return Err(e)
  }
  let hash = match state_required_string(fields, "hash", path) {
    Ok(text) => text
    Err(e) => return Err(e)
  }
  Ok(WorkspaceStateDependency::{ path: checked, hash, })
}

///|
/// Decode the deps array of one page.
fn state_decode_deps(
  fields : Array[(String, StateJsonValue)],
  path : String,
) -> Result[Array[WorkspaceStateDependency], WorkspaceStateError] {
  match state_field(fields, "deps") {
    None => Ok([])
    Some(value) =>
      match value {
        JsonArray(items) => {
          let deps : Array[WorkspaceStateDependency] = []
          let mut index = 0
          for item in items {
            let dep_path = path + ".deps[" + index.to_string() + "]"
            let dep = match state_decode_dep(item, dep_path) {
              Ok(dep) => dep
              Err(e) => return Err(e)
            }
            deps.push(dep)
            index = index + 1
          }
          deps.sort_by(fn(a, b) { a.path.compare(b.path) })
          Ok(deps)
        }
        other =>
          Err(
            InvalidField(
              path + ".deps must be an array, found " + state_json_kind(other),
            ),
          )
      }
  }
}

///|
/// Decode one page entry (unknown fields are ignored for additive tolerance).
fn state_decode_page(
  page_id : String,
  value : StateJsonValue,
  path : String,
) -> Result[WorkspaceStatePage, WorkspaceStateError] {
  if !state_safe_page_id(page_id) {
    return Err(InvalidField(path + " has an invalid page id"))
  }
  let fields = match state_object_fields(value, path) {
    Ok(fields) => fields
    Err(e) => return Err(e)
  }
  let status_token = match state_required_string(fields, "status", path) {
    Ok(text) => text
    Err(e) => return Err(e)
  }
  let status = match @runner.StatePageStatus::from_token(status_token) {
    Ok(status) => status
    Err(message) => return Err(InvalidField(path + ".status: " + message))
  }
  let source_commit = match
    state_optional_string(fields, "source_commit", path) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let last_generated_hash = match
    state_optional_string(fields, "last_generated_hash", path) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let observed_hash = match
    state_optional_string(fields, "observed_hash", path) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let generation_fingerprint = match
    state_optional_string(fields, "generation_fingerprint", path) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let pending_regeneration = match state_field(fields, "pending_regeneration") {
    None => status.needs_regeneration()
    Some(value) =>
      match value {
        JsonBool(flag) => flag
        other =>
          return Err(
            InvalidField(
              path +
              ".pending_regeneration must be a boolean, found " +
              state_json_kind(other),
            ),
          )
      }
  }
  let deps = match state_decode_deps(fields, path) {
    Ok(deps) => deps
    Err(e) => return Err(e)
  }
  let summary_hash = match state_optional_string(fields, "summary_hash", path) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let compact_min_chars = match
    state_optional_int(fields, "compact_min_chars", path) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let page = WorkspaceStatePage::{
    page_id,
    status,
    source_commit,
    last_generated_hash,
    observed_hash,
    generation_fingerprint,
    pending_regeneration,
    deps,
    summary_hash,
    compact_min_chars,
  }
  match state_validate_page(page) {
    Ok(_) => Ok(page)
    Err(e) => Err(e)
  }
}

///|
/// Decode the additive `citation_policy` field (absent/null -> Ok(None)).
fn state_decode_citation_policy(
  fields : Array[(String, StateJsonValue)],
) -> Result[WorkspaceCitationPolicy?, WorkspaceStateError] {
  match state_field(fields, "citation_policy") {
    None => Ok(None)
    Some(value) =>
      match value {
        JsonNull => Ok(None)
        JsonObject(entries) => {
          let path = "workspace state.citation_policy"
          let mode = match state_required_string(entries, "mode", path) {
            Ok(text) => text
            Err(e) => return Err(e)
          }
          let depth = match
            state_required_int(entries, "output_dir_depth", path) {
            Ok(number) => number
            Err(e) => return Err(e)
          }
          let remote_base = match
            state_optional_string(entries, "remote_base", path) {
            Ok(text) => text
            Err(e) => return Err(e)
          }
          let resolved_commit = match
            state_optional_string(entries, "resolved_commit", path) {
            Ok(text) => text
            Err(e) => return Err(e)
          }
          let ratio = match
            state_field(entries, "min_source_citation_ratio_bps") {
            None => 6000
            Some(rv) =>
              match rv {
                JsonNumber(token) =>
                  match state_parse_int(token) {
                    Some(number) => number
                    None =>
                      return Err(
                        InvalidField(
                          path +
                          ".min_source_citation_ratio_bps must be a non-negative integer",
                        ),
                      )
                  }
                other =>
                  return Err(
                    InvalidField(
                      path +
                      ".min_source_citation_ratio_bps must be a number, found " +
                      state_json_kind(other),
                    ),
                  )
              }
          }
          let policy = WorkspaceCitationPolicy::{
            mode,
            output_dir_depth: depth,
            remote_base,
            resolved_commit,
            min_source_citation_ratio_bps: ratio,
          }
          match state_validate_citation_policy(policy) {
            Ok(_) => Ok(Some(policy))
            Err(e) => Err(e)
          }
        }
        other =>
          Err(
            InvalidField(
              "workspace state.citation_policy must be an object or null, found " +
              state_json_kind(other),
            ),
          )
      }
  }
}

///|
/// Decode the pages object.
fn state_decode_pages(
  fields : Array[(String, StateJsonValue)],
) -> Result[Array[WorkspaceStatePage], WorkspaceStateError] {
  match state_field(fields, "pages") {
    None => Err(InvalidField("workspace state has no pages object"))
    Some(value) =>
      match value {
        JsonObject(entries) => {
          let pages : Array[WorkspaceStatePage] = []
          for (page_id, page_value) in entries {
            let path = "pages." + page_id
            let page = match state_decode_page(page_id, page_value, path) {
              Ok(page) => page
              Err(e) => return Err(e)
            }
            pages.push(page)
          }
          pages.sort_by(fn(a, b) { a.page_id.compare(b.page_id) })
          Ok(pages)
        }
        other =>
          Err(
            InvalidField(
              "workspace state pages must be an object, found " +
              state_json_kind(other),
            ),
          )
      }
  }
}

///|
/// Decode the root state object into schema-v1 value types.
///
/// Unknown fields are ignored (additive minor evolution); a missing
/// schema_version, an unknown/future major and every violated v1 invariant are
/// explicit errors. Optional fields may be absent; the writer always emits them
/// (as null) so the canonical form is unambiguous.
fn state_decode_root(
  value : StateJsonValue,
) -> Result[WorkspaceState, WorkspaceStateError] {
  let fields = match state_object_fields(value, "workspace state") {
    Ok(fields) => fields
    Err(e) => return Err(e)
  }
  let version = match state_field(fields, "schema_version") {
    None => return Err(MissingSchemaVersion)
    Some(version_value) =>
      match version_value {
        JsonNumber(token) =>
          match state_parse_int(token) {
            Some(number) => number
            None =>
              return Err(
                InvalidField(
                  "schema_version must be a non-negative integer, found '" +
                  token +
                  "'",
                ),
              )
          }
        other =>
          return Err(
            InvalidField(
              "schema_version must be a number, found " + state_json_kind(other),
            ),
          )
      }
  }
  if version > workspace_state_schema_version {
    return Err(FutureSchemaVersion(version))
  }
  if version < 1 {
    return Err(InvalidSchemaVersion(version))
  }
  let commit = match
    state_optional_string(fields, "commit", "workspace state") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let snapshot_id = match
    state_required_string(fields, "snapshot_id", "workspace state") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let last_complete_commit = match
    state_optional_string(fields, "last_complete_commit", "workspace state") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let complete = match
    state_required_bool(fields, "complete", "workspace state") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let plan_hash = match
    state_required_string(fields, "plan_hash", "workspace state") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let generation_policy_hash = match
    state_required_string(fields, "generation_policy_hash", "workspace state") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let prompt_version = match
    state_required_string(fields, "prompt_version", "workspace state") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let index_schema = match
    state_required_int(fields, "index_schema", "workspace state") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let citation_policy = match state_decode_citation_policy(fields) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let commit_reason = match
    state_optional_string(fields, "commit_reason", "workspace state") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let generator = match
    state_optional_string(fields, "generator", "workspace state") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let slot_schema_version = match
    state_optional_int(fields, "slot_schema_version", "workspace state") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let pages = match state_decode_pages(fields) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  WorkspaceState::make(
    version,
    commit,
    snapshot_id,
    last_complete_commit,
    complete,
    plan_hash,
    generation_policy_hash,
    prompt_version,
    index_schema,
    pages,
    citation_policy?,
    commit_reason?,
    generator?,
    slot_schema_version?,
  )
}

///|
/// Parse canonical or additively-extended state text into v1 value types.
///
/// This is the pure decode half of the read path; callers that hold the digest
/// the publish transaction committed can additionally compare it with
/// parse_workspace_state_checked.
pub fn parse_workspace_state(
  text : String,
) -> Result[WorkspaceState, WorkspaceStateError] {
  let value = match state_parse_json(text) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  state_decode_root(value)
}

///|
/// Parse state text and verify it against the digest the publish transaction
/// committed, catching an externally modified/replaced state file
/// (architecture section 7.2: a hash mismatch is rolled back or requires an
/// explicit rebuild, never silently accepted).
pub fn parse_workspace_state_checked(
  text : String,
  expected_digest : String,
) -> Result[WorkspaceState, WorkspaceStateError] {
  let actual = @local.state_file_digest(text)
  if actual != expected_digest {
    return Err(
      HashMismatch("expected " + expected_digest + ", found " + actual),
    )
  }
  parse_workspace_state(text)
}

///|
/// Read the schema version of an existing state file without validating the
/// rest of the document (the publish-entry guard: a file whose version cannot
/// even be determined must never be overwritten).
fn state_version_gate(text : String) -> Result[Unit, WorkspaceStateError] {
  let value = match state_parse_json(text) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let fields = match state_object_fields(value, "workspace state") {
    Ok(fields) => fields
    Err(e) => return Err(e)
  }
  match state_field(fields, "schema_version") {
    None => Err(MissingSchemaVersion)
    Some(version_value) =>
      match version_value {
        JsonNumber(token) =>
          match state_parse_int(token) {
            Some(version) =>
              if version > workspace_state_schema_version {
                Err(FutureSchemaVersion(version))
              } else if version < 1 {
                Err(InvalidSchemaVersion(version))
              } else {
                Ok(())
              }
            None => Err(InvalidField("schema_version is not an integer"))
          }
        other =>
          Err(
            InvalidField(
              "schema_version must be a number, found " + state_json_kind(other),
            ),
          )
      }
  }
}

// ---------------------------------------------------------------------------
// Builder: GenerateReport -> canonical schema-v1 state
// ---------------------------------------------------------------------------

///|
/// Deterministic projection of the plan result for plan_hash.
///
/// The single implementation lives in app:usecases (task-5) so the increment
/// driver and this state builder can never compute two different plan hashes.
fn state_plan_projection(report : GenerateReport) -> String {
  @usecases.plan_structural_hash(report.plan)
}

///|
/// Deterministic projection of the generation policy identity.
///
/// Model / provider / language changes are not "same generation fingerprint"
/// (architecture section 6.2 rule 9). The projection and its hash live in
/// app:usecases next to the per-page fingerprint so both always agree.
fn state_policy_projection(
  format : @document.OutputFormat,
  model_name : String,
  provider : String,
  language : String,
  generator : @document.GeneratorMode,
) -> String {
  @usecases.generation_policy_hash_for_generator(
    format, model_name, provider, language, generator,
  )
}

///|
/// Find the plan page for one package root (projection helper for the state
/// builder: a page kind / include reason belongs to the page spec, not to the
/// generated body).
fn state_find_plan_page(
  plan : @plan.PlanResult,
  page_id : String,
) -> @plan.PagePlan? {
  for page in plan.pages() {
    if page.page_identity() == page_id {
      return Some(page)
    }
  }
  None
}

///|
/// Build the canonical schema-v1 state for one finished generate run.
///
/// Mapping rules (documented so the state is never a fabricated claim):
///   * complete follows the pure app/runner policy: every included page
///     accepted, not partial, and the run reached the state-commit phase;
///   * page status is generated/failed from the report; a failed page published
///     no artifact, so neither generated nor observed hashes are recorded;
///   * last_generated_hash/observed_hash are the deterministic content digest of
///     the exact markdown the entry layer publishes, and
///     generation_fingerprint is the frozen report's per-page fingerprint;
///   * source_commit is the snapshot commit for generated pages;
///   * last_complete_commit carries the previous state's value when this run is
///     incomplete (a partial run must not erase the last complete fact);
///   * deps comes from the generated page's own evidence dependencies
///     (`@usecases.page_dependency_files`, sorted by the state module's string
///     order); failed pages record no deps instead of fabricated ones. An
///     incomplete run's previous deps are not carried into a regenerated page.
///   * planned pages that were never attempted (cancellation) have no report
///     entry and are therefore absent; complete=false records that the run did
///     not cover them.
pub fn generate_workspace_state(
  report : GenerateReport,
  model_name : String,
  provider : String,
  language : String,
  previous : WorkspaceState?,
  citation_policy? : WorkspaceCitationPolicy,
  generator? : @document.GeneratorMode,
) -> Result[WorkspaceState, WorkspaceStateError] {
  let generator_mode = match generator {
    Some(value) => value
    None => @document.GeneratorMode::Llm
  }
  let included = report.plan.included_count()
  let accepted = report.accepted_count()
  let state_committed = report.publish_phase is @runner.StateCommitted
  let plan_full = match report.plan.outcome() {
    @plan.PlanOutcome::Full => true
    @plan.PlanOutcome::Partial(_) => false
  }
  let complete = @runner.generation_is_complete(
    included,
    accepted,
    report.partial,
    plan_full,
    state_committed,
  )
  let commit = report.snapshot.commit()
  let commit_reason = report.snapshot.commit_reason()
  let last_complete_commit = if complete {
    commit
  } else {
    match previous {
      Some(previous_state) => previous_state.last_complete_commit
      None => None
    }
  }
  let pages : Array[WorkspaceStatePage] = []
  for page in report.pages {
    let status = if page.success {
      @runner.StatePageStatus::Generated
    } else {
      @runner.StatePageStatus::Failed
    }
    let content_hash = if page.success {
      Some(@local.content_digest(page.markdown))
    } else {
      None
    }
    // Task-5: record the real page dependencies (the eligible files of the
    // page package root, with the content hashes the generation saw) and the
    // generation-input fingerprint, so a later update can detect exactly which
    // pages are stale instead of guessing from git diff. A failed page
    // published no artifact, so it records no dependency claim.
    let state_deps : Array[WorkspaceStateDependency] = []
    let prim_deps : Array[(String, String)] = []
    let mut kind_token = ""
    let mut include_reason = ""
    if page.success {
      let plan_page = state_find_plan_page(report.plan, page.page_id)
      let deps = match plan_page {
        Some(plan_page_value) => {
          kind_token = @usecases.page_kind_token(plan_page_value.page_kind())
          include_reason = plan_page_value.include_reason()
          @usecases.page_scoped_dependency_files(
            report.snapshot,
            report.plan,
            plan_page_value,
          )
        }
        None =>
          @usecases.page_dependency_files(report.snapshot, page.package_root)
      }
      for (path, hash) in deps {
        let path_text = path.to_string()
        state_deps.push(WorkspaceStateDependency::{ path: path_text, hash, })
        prim_deps.push((path_text, hash))
      }
      // The canonical state order for dependency paths is the state module's
      // string order (the validator and the writer must agree); the snapshot
      // order is RepoPath order, which can differ for equal-length ties.
      state_deps.sort_by(fn(a, b) { a.path.compare(b.path) })
    }
    let fingerprint = if page.success {
      Some(
        @usecases.page_generation_fingerprint_for_generator(
          report.output_format,
          model_name,
          provider,
          language,
          page.page_id,
          kind_token,
          include_reason,
          prim_deps,
          generator_mode,
        ),
      )
    } else {
      None
    }
    pages.push(WorkspaceStatePage::{
      page_id: page.page_id,
      status,
      source_commit: if page.success {
        commit
      } else {
        None
      },
      last_generated_hash: content_hash,
      observed_hash: content_hash,
      generation_fingerprint: fingerprint,
      pending_regeneration: status.needs_regeneration(),
      deps: if page.success {
        state_deps
      } else {
        []
      },
      summary_hash: None,
      compact_min_chars: if page.success {
        page.compact_min_chars
      } else {
        None
      },
    })
  }
  // The builder feeds only values it can justify from the frozen report
  // (non-empty snapshot id, clean page ids, statuses it assigned itself); an
  // invariant failure here is still returned as a Result so the entry layer can
  // refuse to publish instead of aborting a process that already spent budget.
  let state_generator : String? = if generator_mode
    is @document.GeneratorMode::Llm {
    None
  } else {
    Some(generator_mode.to_string())
  }
  let state_slot_version : Int32? = if generator_mode
    is @document.GeneratorMode::Llm {
    None
  } else {
    Some(@usecases.slot_schema_version())
  }
  WorkspaceState::make(
    workspace_state_schema_version,
    commit,
    report.snapshot.snapshot_id(),
    last_complete_commit,
    complete,
    state_plan_projection(report),
    state_policy_projection(
      report.output_format,
      model_name,
      provider,
      language,
      generator_mode,
    ),
    @usecases.page_protocol_version_for(report.output_format),
    workspace_state_index_schema,
    pages,
    citation_policy?,
    commit_reason?,
    generator?=state_generator,
    slot_schema_version?=state_slot_version,
  )
}

// ---------------------------------------------------------------------------
// Session-level read entry
// ---------------------------------------------------------------------------

///|
/// Read and validate .moonwiki/state.json under a workspace root.
///
/// Returns Ok(None) for a fresh workspace. An existing file that cannot be
/// read/decoded is an explicit configuration error carrying the rebuild path:
/// the tool never silently overwrites a state it cannot understand.
///
/// This is the asynchronous implementation; the synchronous read_workspace_state
/// is what the synchronous cli entry point calls.
pub async fn read_workspace_state_async(
  root : String,
) -> Result[WorkspaceState?, SessionError] {
  let text = match @local.read_state_file(root) {
    Ok(text) => text
    Err(@local.Io(detail)) =>
      return Err(
        UseCase(
          @usecases.from_runner(@runner.RunnerError::PublishError(detail)),
        ),
      )
    Err(e) =>
      return Err(InvalidInput(@runner.state_rebuild_guidance(e.message())))
  }
  match text {
    None => Ok(None)
    Some(content) =>
      match parse_workspace_state(content) {
        Ok(state) => Ok(Some(state))
        Err(e) => Err(workspace_state_error_to_session(e))
      }
  }
}

///|
/// Read the state from a synchronous context (the production cli path).
///
/// Blocks on read_workspace_state_async through the same one-shot event-loop
/// bridge the recovery/publish entries use. Must not be called from inside an
/// async context.
pub fn read_workspace_state(
  root : String,
) -> Result[WorkspaceState?, SessionError] {
  let slot : Ref[Result[WorkspaceState?, SessionError]?] = Ref(None)
  @async.run_async_main(async fn() {
    slot.val = Some(read_workspace_state_async(root))
  })
  match slot.val {
    Some(result) => result
    None =>
      Err(
        InvalidInput(
          "workspace state read returned without a result (event loop aborted)",
        ),
      )
  }
}

///|
/// The publish-entry gate for an existing state target.
///
/// The durable transaction applies the state target last; before staging, the
/// publish entry checks that an existing state file at that target can at least
/// be identified (valid JSON object, known schema major). A state file that
/// cannot be interpreted is never silently overwritten: it is a configuration
/// error carrying the explicit rebuild path.
async fn state_target_gate(root : String) -> Result[Unit, SessionError] {
  let text = match @local.read_state_file(root) {
    Ok(text) => text
    Err(@local.Io(detail)) =>
      return Err(
        UseCase(
          @usecases.from_runner(@runner.RunnerError::PublishError(detail)),
        ),
      )
    Err(e) =>
      return Err(InvalidInput(@runner.state_rebuild_guidance(e.message())))
  }
  match text {
    None => Ok(())
    Some(content) =>
      match state_version_gate(content) {
        Ok(_) => Ok(())
        Err(e) => Err(workspace_state_error_to_session(e))
      }
  }
}

// ---------------------------------------------------------------------------
// Task-5: incremental update <-> workspace state v1 bridge
// ---------------------------------------------------------------------------

///|
/// Build the incremental-update provenance list from a persisted state.
///
/// `current_hashes` maps a page id to the content digest of the page artifact
/// currently on disk (the manual-edit detection base). A page with no on-disk
/// artifact passes `None`: it is not "preserved" and the incremental update
/// regenerates it. The api layer reads no disk here; the cli entry owns the I/O.
pub fn workspace_previous_pages(
  state : WorkspaceState,
  current_hashes : Array[(String, String?)],
) -> Array[@usecases.IncrementalPageProvenance] {
  let out : Array[@usecases.IncrementalPageProvenance] = []
  for page in state.pages {
    let mut observed : String? = None
    for (page_id, hash) in current_hashes {
      if page_id == page.page_id {
        observed = hash
      }
    }
    let deps : Array[(String, String)] = []
    for dep in page.deps {
      deps.push((dep.path, dep.hash))
    }
    out.push(
      @usecases.IncrementalPageProvenance::make(
        page.page_id,
        deps,
        page.last_generated_hash,
        observed,
        page.generation_fingerprint,
        page.status.token(),
        page.source_commit,
      ),
    )
  }
  out
}

///|
/// Build the incremental-update options from the persisted state and the
/// on-disk page hashes. `force` is the `--force` flag (overwrite manual edits).
pub fn incremental_update_options(
  base : @usecases.GenerateOptions,
  state : WorkspaceState,
  current_hashes : Array[(String, String?)],
  force : Bool,
) -> @usecases.IncrementalUpdateOptions {
  @usecases.IncrementalUpdateOptions::make(
    base,
    workspace_previous_pages(state, current_hashes),
    Some(state.plan_hash),
    state.complete,
    force,
  )
}

///|
/// Build the next workspace state from one finished incremental update.
///
/// Mapping rules (documented so the state never makes an unjustified claim):
///   * `no_change` reuses the previous document verbatim (nothing moved; the
///     canonical bytes stay identical so a no-change run does not dirty the
///     committed workspace);
///   * otherwise `complete` follows the shared app:runner policy over the
///     current plan, the outcomes recorded by the incremental driver and the
///     publish phase the use case reached;
///   * page status is the driver's recorded disposition: generated /
///     failed / pending (a preserved page is `generated` with its old
///     provenance, a manual-edit-preserved page is `pending`);
///   * orphans are simply absent from the new document (their files are never
///     deleted by the tool);
///   * dependency lists and the generation fingerprint are the driver's
///     manifest/fingerprint authority, never re-derived here.
pub fn workspace_state_from_update(
  report : @usecases.IncrementalUpdateReport,
  previous : WorkspaceState?,
  model_name : String,
  provider : String,
  language : String,
  citation_policy? : WorkspaceCitationPolicy,
  generator? : @document.GeneratorMode,
) -> Result[WorkspaceState, WorkspaceStateError] {
  let generator_mode = match generator {
    Some(value) => value
    None => @document.GeneratorMode::Llm
  }
  if report.no_change {
    match previous {
      Some(previous_state) => return Ok(previous_state)
      None =>
        return Err(
          InvalidField(
            "an incremental no-change run requires a previous workspace state",
          ),
        )
    }
  }
  let plan_full = match report.plan.outcome() {
    @plan.PlanOutcome::Full => true
    @plan.PlanOutcome::Partial(_) => false
  }
  let state_committed = report.publish_phase is @runner.StateCommitted
  let mut accepted : Int32 = 0
  for outcome in report.page_outcomes {
    if outcome.status_token == "generated" {
      accepted = accepted + 1
    }
  }
  let complete = @runner.generation_is_complete(
    report.plan.included_count(),
    accepted,
    report.partial,
    plan_full,
    state_committed,
  )
  let commit = report.snapshot.commit()
  let commit_reason = report.snapshot.commit_reason()
  let last_complete_commit = if complete {
    commit
  } else {
    match previous {
      Some(previous_state) => previous_state.last_complete_commit
      None => None
    }
  }
  // A regenerated page's content digest must follow the schema-v1 digest
  // definition (platform/local), so the api layer recomputes it from the exact
  // markdown the publish will write. A preserved page has no new body: its
  // recorded hashes (already in that format) carry forward unchanged.
  let regenerated_bodies : Array[(String, String)] = []
  for page in report.regenerated {
    if page.success {
      regenerated_bodies.push((page.page_id, page.markdown))
    }
  }
  let pages : Array[WorkspaceStatePage] = []
  for outcome in report.page_outcomes {
    let status = match
      @runner.StatePageStatus::from_token(outcome.status_token) {
      Ok(status) => status
      Err(message) => return Err(InvalidField(message))
    }
    let mut last_generated_hash = outcome.last_generated_hash
    let mut observed_hash = outcome.observed_hash
    for (page_id, markdown) in regenerated_bodies {
      if page_id == outcome.page_id {
        let digest = @local.content_digest(markdown)
        last_generated_hash = Some(digest)
        observed_hash = Some(digest)
      }
    }
    let deps : Array[WorkspaceStateDependency] = []
    for (path, hash) in outcome.deps {
      deps.push(WorkspaceStateDependency::{ path, hash, })
    }
    let mut regenerated_compact : Int32? = None
    let mut is_regenerated = false
    for page in report.regenerated {
      if page.page_id == outcome.page_id && page.success {
        is_regenerated = true
        regenerated_compact = page.compact_min_chars
      }
    }
    let compact_min_chars = if is_regenerated {
      regenerated_compact
    } else if outcome.status_token == "failed" {
      None
    } else {
      let mut carried : Int32? = None
      match previous {
        Some(prev) =>
          for page in prev.pages {
            if page.page_id == outcome.page_id {
              carried = page.compact_min_chars
            }
          }
        None => ()
      }
      carried
    }
    pages.push(WorkspaceStatePage::{
      page_id: outcome.page_id,
      status,
      source_commit: outcome.source_commit,
      last_generated_hash,
      observed_hash,
      generation_fingerprint: outcome.generation_fingerprint,
      pending_regeneration: status.needs_regeneration(),
      deps,
      summary_hash: None,
      compact_min_chars,
    })
  }
  let state_generator_inc : String? = if generator_mode
    is @document.GeneratorMode::Llm {
    None
  } else {
    Some(generator_mode.to_string())
  }
  let state_slot_version_inc : Int32? = if generator_mode
    is @document.GeneratorMode::Llm {
    None
  } else {
    Some(@usecases.slot_schema_version())
  }
  WorkspaceState::make(
    workspace_state_schema_version,
    commit,
    report.snapshot.snapshot_id(),
    last_complete_commit,
    complete,
    @usecases.plan_structural_hash(report.plan),
    @usecases.generation_policy_hash_for_generator(
      report.output_format,
      model_name,
      provider,
      language,
      generator_mode,
    ),
    @usecases.page_protocol_version_for(report.output_format),
    workspace_state_index_schema,
    pages,
    citation_policy?,
    commit_reason?,
    generator?=state_generator_inc,
    slot_schema_version?=state_slot_version_inc,
  )
}
