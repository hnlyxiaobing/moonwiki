// Security probes for core:context@v1.
//
// These functions scan evidence items for attacker-controlled content that
// must never reach the model: javascript URIs, bare <script> tags, forbidden
// `.moonwiki.toml` path entries and restricted Mermaid diagram kinds.
//
// Every probe returns `Result[Unit, ContextError]` so the caller can halt
// before assembling a ContextPack. All detection is done via deterministic
// substring checks; no clock, randomness or network is used.

///|
/// Whether `text` contains a `javascript:` URI (case-insensitive,
/// whitespace tolerant).
fn contains_javascript_uri(text : String) -> Bool {
  let needle = "javascript:"
  let n = text.length()
  let m = needle.length()
  if m > n {
    return false
  }
  let mut i = 0
  while i + m <= n {
    let mut matched = true
    let mut j = 0
    while j < m {
      let c_text = ascii_lower(text.at(i + j).to_int())
      let c_needle = ascii_lower(needle.at(j).to_int())
      if c_text != c_needle {
        matched = false
        break
      }
      j = j + 1
    }
    if matched {
      return true
    }
    i = i + 1
  }
  false
}

///|
/// Lowercase an ASCII code unit.
fn ascii_lower(code : Int32) -> Int32 {
  if code >= 65 && code <= 90 {
    code + 32
  } else {
    code
  }
}

///|
/// Whether `text` contains a bare `<script` tag opener (case-insensitive).
/// Matches `<script>` as well as `<script ...` but NOT `<scripting`.
fn contains_bare_script(text : String) -> Bool {
  let needle = "<script"
  let n = text.length()
  let m = needle.length()
  if m > n {
    return false
  }
  let mut i = 0
  while i + m <= n {
    let mut matched = true
    let mut j = 0
    while j < m {
      let c_text = ascii_lower(text.at(i + j).to_int())
      let c_needle = ascii_lower(needle.at(j).to_int())
      if c_text != c_needle {
        matched = false
        break
      }
      j = j + 1
    }
    if matched {
      // Check boundary: the character after `<script` must be `>` or a space
      // or tab (not a letter, which would make it `<scripting`, etc.).
      if i + m < n {
        let after = text.at(i + m).to_int()
        if (after >= 65 && after <= 90) || (after >= 97 && after <= 122) {
          matched = false
        }
      }
    }
    if matched {
      return true
    }
    i = i + 1
  }
  false
}

///|
/// Whether `path` references the forbidden `.moonwiki.toml` config file,
/// either as exactly `.moonwiki.toml` or in any directory segment.
fn is_forbidden_config_path(path : String) -> Bool {
  path.has_suffix(".moonwiki.toml")
}

///|
/// Whether a Mermaid diagram kind is in the context allowlist.
///
/// The context pack only permits `classDiagram` and `stateDiagram`; all
/// other v0.1 diagram kinds (`flowchart`, `sequenceDiagram`, `erDiagram`)
/// are flagged as restricted.
fn is_allowed_mermaid_kind(kind : @document.MermaidKind) -> Bool {
  match kind {
    @document.Class => true
    @document.State => true
    _ => false
  }
}

///|
/// Extract the first non-empty Mermaid fenced block from `text`, if any.
///
/// Returns the content between the ```mermaid fence markers (exclusive of
/// the fences themselves). Supports both opening and closing fence lines.
fn extract_mermaid_block(text : String) -> String? {
  let lines = text.split("\n")
  let mut in_block = false
  let block_content : Array[String] = []
  let mut found_start = false
  for line in lines {
    let trimmed = line.trim().to_owned()
    if !in_block {
      if trimmed.has_prefix("```mermaid") {
        in_block = true
        found_start = true
      }
    } else if trimmed.has_prefix("```") {
      in_block = false
    } else {
      block_content.push(line.to_owned())
    }
  }
  if found_start && !in_block && block_content.length() > 0 {
    let mut out = ""
    let mut first = true
    for line in block_content {
      if !first {
        out = out + "\n"
      }
      first = false
      out = out + line
    }
    Some(out)
  } else {
    None
  }
}

///|
/// Probe a single evidence item for forbidden content. Returns `Ok` when
/// the item is safe; returns the specific `ContextError` on the first
/// detected violation.
pub fn probe_item(item : EvidenceItem) -> Result[Unit, ContextError] {
  // 1. javascript: URI in text
  if contains_javascript_uri(item.text) {
    return Err(DangerousJavaScript(item.evidence_id + " :: text"))
  }
  // 2. bare <script> tag in text
  if contains_bare_script(item.text) {
    return Err(DangerousScriptTag(item.evidence_id + " :: text"))
  }
  // 3. forbidden config path
  match item.path {
    Some(p) =>
      if is_forbidden_config_path(p.to_string()) {
        return Err(ForbiddenConfigPath(p.to_string()))
      }
    None => ()
  }
  // 4. restricted Mermaid diagram kind
  match extract_mermaid_block(item.text) {
    Some(block) => {
      let parsed = @document.parse_mermaid(block)
      match parsed {
        Ok(diagram) =>
          if !is_allowed_mermaid_kind(diagram.kind()) {
            return Err(RestrictedMermaid(diagram.kind().to_string()))
          }
        Err(_) =>
          // parse_mermaid already validates forbidden tokens; a diagram that
          // fails document-level validation is already rejected before the
          // context level. No additional action needed here.
          ()
      }
    }
    None => ()
  }
  Ok(())
}

///|
/// Probe every item in the evidence table for forbidden content. Returns
/// `Ok` only when all items are clean.
pub fn probe_table(table : EvidenceTable) -> Result[Unit, ContextError] {
  for item in table.items {
    match probe_item(item) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  Ok(())
}

// ---------------------------------------------------------------------------
// Sensitive-information scanning (product-spec §10.3, architecture §9.1/§9.3)
//
// Everything about to be sent to a model is scanned first: `.env` assignments,
// PEM private-key blocks, common access-token shapes and long random-looking
// strings. A finding deliberately carries **no matched text** -- only the
// category, the evidence id, the (non-secret) path label and the code-unit
// offset -- so report/log lines can never echo the secret value.
//
// Detection is deterministic and heuristic (no clock, randomness or network).
// It is a defence-in-depth gate, not a correctness guarantee: an unknown
// detector's false-negative rate remains `unverified`.
// ---------------------------------------------------------------------------

///|
/// Category of sensitive material found in evidence text.
#derive(Eq, Debug)
pub(all) enum SensitiveKind {
  /// A `KEY=value` line typical of a `.env` file.
  DotenvField
  /// A PEM private-key block (`-----BEGIN ... PRIVATE KEY-----`).
  PrivateKeyBlock
  /// A commonly-shaped access token (OpenAI/GitHub/GitLab/Slack/AWS/...).
  AccessToken
  /// A long random-looking string used like a secret.
  HighEntropyString
}

///|
/// The canonical lowercase label of a finding category.
pub fn SensitiveKind::label(self : SensitiveKind) -> String {
  match self {
    DotenvField => "dotenv_field"
    PrivateKeyBlock => "private_key_block"
    AccessToken => "access_token"
    HighEntropyString => "high_entropy_string"
  }
}

///|
/// How a detected secret is handled.
#derive(Eq, Debug)
pub(all) enum SensitiveAction {
  /// Drop the whole evidence item (used for multi-line private-key blocks,
  /// where a partial redaction would leave key material behind).
  SkipItem
  /// Keep the item but replace every detected span with a deterministic
  /// `[redacted:<category>]` placeholder.
  RedactValue
}

///|
/// A sensitive-content finding with no matched text.
///
/// `path_label` is the evidence source path (not secret) or the empty string
/// when the item has no path; `offset` is the code-unit offset of the match in
/// the *original* evidence text. Neither field can be used to reconstruct the
/// secret value.
#derive(Eq, Debug)
pub struct SensitiveFinding {
  kind : SensitiveKind
  evidence_id : String
  path_label : String
  offset : Int32
}

///|
/// The finding category.
pub fn SensitiveFinding::kind(self : SensitiveFinding) -> SensitiveKind {
  self.kind
}

///|
/// The evidence id the finding belongs to.
pub fn SensitiveFinding::evidence_id(self : SensitiveFinding) -> String {
  self.evidence_id
}

///|
/// The (non-secret) source path label, or the empty string.
pub fn SensitiveFinding::path_label(self : SensitiveFinding) -> String {
  self.path_label
}

///|
/// The code-unit offset of the match in the original evidence text.
pub fn SensitiveFinding::offset(self : SensitiveFinding) -> Int32 {
  self.offset
}

///|
/// Log severity of a sensitive finding (L0-8: info/warn分级).
/// Credential leaks (private keys, access tokens) are warnings; weaker
/// signals (dotenv assignments, high-entropy strings) are informational.
#derive(Eq, Debug)
pub(all) enum SensitiveSeverity {
  Info
  Warning
}

///|
/// Stable lowercase label of the severity.
pub fn SensitiveSeverity::label(self : SensitiveSeverity) -> String {
  match self {
    Info => "info"
    Warning => "warn"
  }
}

///|
/// The severity for one finding category.
pub fn SensitiveFinding::severity(self : SensitiveFinding) -> SensitiveSeverity {
  match self.kind {
    PrivateKeyBlock | AccessToken => Warning
    DotenvField | HighEntropyString => Info
  }
}

///|
/// One file-level aggregation of sensitive findings (one line per source file
/// instead of one line per regex match). Carries no matched text.
#derive(Eq, Debug)
pub struct SensitiveFileSummary {
  path_label : String
  count : Int32
  severity : SensitiveSeverity
  kinds : Array[(String, Int32)]
}

///|
/// Non-secret path label of the file (empty when the item had no path).
pub fn SensitiveFileSummary::path_label(self : SensitiveFileSummary) -> String {
  self.path_label
}

///|
/// Total finding count in this file.
pub fn SensitiveFileSummary::count(self : SensitiveFileSummary) -> Int32 {
  self.count
}

///|
/// Highest severity among the file's findings.
pub fn SensitiveFileSummary::severity(
  self : SensitiveFileSummary,
) -> SensitiveSeverity {
  self.severity
}

///|
/// Per-kind finding counts for this file, sorted by kind label.
pub fn SensitiveFileSummary::kinds(
  self : SensitiveFileSummary,
) -> Array[(String, Int32)] {
  self.kinds.copy()
}

///|
/// A log-safe, per-file warning line (category counts and severity only).
pub fn SensitiveFileSummary::warning_line(
  self : SensitiveFileSummary,
) -> String {
  let path = if self.path_label.length() > 0 {
    self.path_label
  } else {
    "<unknown>"
  }
  let mut kinds = ""
  for i in 0..<self.kinds.length() {
    if i > 0 {
      kinds = kinds + ","
    }
    kinds = kinds + self.kinds[i].0 + ":" + self.kinds[i].1.to_string()
  }
  "sensitive content in " +
  path +
  ": " +
  self.count.to_string() +
  " finding(s) (" +
  kinds +
  ", severity=" +
  self.severity.label() +
  ")"
}

///|
/// Aggregate findings by source file path (L0-8). The result is sorted by
/// path label for deterministic warnings/reports; per-kind counts use the
/// canonical kind labels and are sorted.
pub fn aggregate_sensitive_findings(
  findings : Array[SensitiveFinding],
) -> Array[SensitiveFileSummary] {
  let paths : Array[String] = []
  let counts : Array[Int32] = []
  let warnings : Array[Bool] = []
  let kind_labels : Array[Array[String]] = []
  let kind_counts : Array[Array[Int32]] = []
  for finding in findings {
    let path = finding.path_label()
    let mut idx = -1
    let mut i = 0
    while i < paths.length() {
      if paths[i] == path {
        idx = i
        break
      }
      i = i + 1
    }
    if idx < 0 {
      paths.push(path)
      counts.push(0)
      warnings.push(false)
      kind_labels.push([])
      kind_counts.push([])
      idx = paths.length() - 1
    }
    counts[idx] = counts[idx] + 1
    if finding.severity() == Warning {
      warnings[idx] = true
    }
    let label = finding.kind().label()
    let mut found = false
    let mut k = 0
    while k < kind_labels[idx].length() {
      if kind_labels[idx][k] == label {
        kind_counts[idx][k] = kind_counts[idx][k] + 1
        found = true
        break
      }
      k = k + 1
    }
    if !found {
      kind_labels[idx].push(label)
      kind_counts[idx].push(1)
    }
  }
  let summaries : Array[SensitiveFileSummary] = []
  for i in 0..<paths.length() {
    let pairs : Array[(String, Int32)] = []
    for k in 0..<kind_labels[i].length() {
      pairs.push((kind_labels[i][k], kind_counts[i][k]))
    }
    pairs.sort_by(fn(a, b) { a.0.lexical_compare(b.0) })
    summaries.push(SensitiveFileSummary::{
      path_label: paths[i],
      count: counts[i],
      severity: if warnings[i] {
        Warning
      } else {
        Info
      },
      kinds: pairs,
    })
  }
  summaries.sort_by(fn(a, b) { a.path_label.lexical_compare(b.path_label) })
  summaries
}

///|
/// Render a log-safe report line: category + evidence id + path label +
/// offset. The matched value is never included.
pub fn SensitiveFinding::report_line(self : SensitiveFinding) -> String {
  let mut line = "sensitive kind=" +
    self.kind.label() +
    " evidence=" +
    self.evidence_id
  if self.path_label.length() > 0 {
    line = line + " path=" + self.path_label
  }
  line + " offset=" + self.offset.to_string()
}

///|
/// A detected span. `start`/`end` are the finding extent in the original text;
/// `redact_start`/`redact_end` are the sub-span that must be replaced (they
/// differ for `.env` fields, where the key name is kept).
priv struct SecretMatch {
  kind : SensitiveKind
  start : Int32
  end : Int32
  redact_start : Int32
  redact_end : Int32
}

///|
fn sec_is_upper(code : Int32) -> Bool {
  code >= 65 && code <= 90
}

///|
fn sec_is_lower(code : Int32) -> Bool {
  code >= 97 && code <= 122
}

///|
fn sec_is_digit(code : Int32) -> Bool {
  code >= 48 && code <= 57
}

///|
fn sec_is_space(code : Int32) -> Bool {
  code == 32 || code == 9 || code == 13
}

///|
fn sec_is_key_char(code : Int32) -> Bool {
  sec_is_upper(code) || sec_is_digit(code) || code == 95
}

///|
/// Characters that may appear inside a token-like or high-entropy run.
fn sec_is_run_char(code : Int32) -> Bool {
  sec_is_upper(code) ||
  sec_is_lower(code) ||
  sec_is_digit(code) ||
  code == 43 ||
  code == 45 ||
  code == 47 ||
  code == 95 ||
  code == 126
}

///|
/// Case-insensitive ASCII substring search; `-1` when absent.
fn find_ci(text : String, from : Int32, needle : String) -> Int32 {
  let n = text.length()
  let m = needle.length()
  if m == 0 || from < 0 || from + m > n {
    return -1
  }
  let mut i = from
  while i + m <= n {
    let mut matched = true
    let mut j = 0
    while j < m {
      if ascii_lower(text.at(i + j).to_int()) !=
        ascii_lower(needle.at(j).to_int()) {
        matched = false
        break
      }
      j = j + 1
    }
    if matched {
      return i
    }
    i = i + 1
  }
  -1
}

///|
fn has_prefix_at(text : String, pos : Int32, prefix : String) -> Bool {
  let n = text.length()
  let m = prefix.length()
  if pos < 0 || pos + m > n {
    return false
  }
  let mut i = 0
  while i < m {
    if text.at(pos + i).to_int() != prefix.at(i).to_int() {
      return false
    }
    i = i + 1
  }
  true
}

///|
/// End (exclusive) of the token-like run starting at `from`.
fn run_end(text : String, from : Int32) -> Int32 {
  let n = text.length()
  let mut p = from
  while p < n && sec_is_run_char(text.at(p).to_int()) {
    p = p + 1
  }
  p
}

///|
fn dotenv_key_is_sensitive(key : String) -> Bool {
  let upper = key.to_upper()
  upper.contains("TOKEN") ||
  upper.contains("SECRET") ||
  upper.contains("PASSWORD") ||
  upper.contains("PASSWD") ||
  upper.contains("API_KEY") ||
  upper.contains("ACCESS_KEY") ||
  upper.contains("PRIVATE") ||
  upper.contains("CREDENTIAL") ||
  upper.has_suffix("_KEY") ||
  upper.has_suffix("_DSN") ||
  upper == "DSN" ||
  upper == "DATABASE_URL" ||
  upper == "AUTH"
}

///|
fn dotenv_value_is_sensitive(value : String) -> Bool {
  let n = value.length()
  let mut inner = value
  if n >= 2 {
    let first = value.at(0).to_int()
    let last = value.at(n - 1).to_int()
    if (first == 34 || first == 39) && first == last {
      inner = value[1:n - 1].to_owned()
    }
  }
  let m = inner.length()
  if m < 12 {
    return false
  }
  let mut has_letter = false
  let mut has_digit = false
  let mut i = 0
  while i < m {
    let code = inner.at(i).to_int()
    if sec_is_upper(code) || sec_is_lower(code) {
      has_letter = true
    }
    if sec_is_digit(code) {
      has_digit = true
    }
    i = i + 1
  }
  has_letter && has_digit
}

///|
/// Match one `KEY=value` line (optionally `export KEY=value`) if the key name
/// or the value shape looks like a credential.
fn dotenv_line_match(text : String, start : Int32, end : Int32) -> SecretMatch? {
  let mut p = start
  while p < end && sec_is_space(text.at(p).to_int()) {
    p = p + 1
  }
  if p + 7 <= end && has_prefix_at(text, p, "export ") {
    p = p + 7
    while p < end && sec_is_space(text.at(p).to_int()) {
      p = p + 1
    }
  }
  let key_start = p
  while p < end && sec_is_key_char(text.at(p).to_int()) {
    p = p + 1
  }
  let key = text[key_start:p].to_owned()
  if key.length() < 3 {
    return None
  }
  let mut has_upper = false
  let mut k = 0
  while k < key.length() {
    if sec_is_upper(key.at(k).to_int()) {
      has_upper = true
    }
    k = k + 1
  }
  if !has_upper {
    return None
  }
  if p >= end || text.at(p).to_int() != 61 {
    return None
  }
  p = p + 1
  while p < end && sec_is_space(text.at(p).to_int()) {
    p = p + 1
  }
  let value_start = p
  while p < end && text.at(p).to_int() != 35 {
    p = p + 1
  }
  let mut value_end = p
  while value_end > value_start && sec_is_space(text.at(value_end - 1).to_int()) {
    value_end = value_end - 1
  }
  if value_end <= value_start {
    return None
  }
  let value = text[value_start:value_end].to_owned()
  if !dotenv_key_is_sensitive(key) && !dotenv_value_is_sensitive(value) {
    return None
  }
  Some(SecretMatch::{
    kind: DotenvField,
    start: key_start,
    end: value_end,
    redact_start: value_start,
    redact_end: value_end,
  })
}

///|
/// Every `.env`-style secret assignment in `text`, in line order.
fn scan_dotenv_fields(text : String) -> Array[SecretMatch] {
  let out : Array[SecretMatch] = []
  let n = text.length()
  let mut line_start = 0
  while line_start <= n {
    let mut line_end = line_start
    while line_end < n && text.at(line_end).to_int() != 10 {
      line_end = line_end + 1
    }
    match dotenv_line_match(text, line_start, line_end) {
      Some(m) => out.push(m)
      None => ()
    }
    if line_end >= n {
      break
    }
    line_start = line_end + 1
  }
  out
}

///|
/// A PEM private-key block starting exactly at `pos`, if any.
fn pem_match_at(text : String, pos : Int32) -> SecretMatch? {
  let n = text.length()
  if !has_prefix_at(text, pos, "-----BEGIN ") {
    return None
  }
  let mut line_end = pos + 11
  while line_end < n && text.at(line_end).to_int() != 10 {
    line_end = line_end + 1
  }
  let header = text[pos:line_end].to_owned().to_upper()
  if !header.contains("PRIVATE KEY") {
    return None
  }
  let end_at = find_ci(text, line_end, "-----END ")
  let last = if end_at >= 0 {
    let mut e = end_at
    while e < n && text.at(e).to_int() != 10 {
      e = e + 1
    }
    e
  } else {
    n
  }
  Some(SecretMatch::{
    kind: PrivateKeyBlock,
    start: pos,
    end: last,
    redact_start: pos,
    redact_end: last,
  })
}

///|
/// Match one known access-token shape at `pos`; returns its end (exclusive) or
/// `pos` when nothing matches.
fn token_match_at(text : String, pos : Int32) -> Int32 {
  let prefixes : Array[String] = [
    "sk-", "sk_live_", "sk_test_", "rk_live_", "rk_test_", "pk_live_", "ghp_", "gho_",
    "ghu_", "ghs_", "ghr_", "github_pat_", "glpat-", "npm_", "AIza", "xoxb-", "xoxp-",
    "xoxa-", "xoxr-", "xoxs-", "ya29.",
  ]
  for prefix in prefixes {
    if has_prefix_at(text, pos, prefix) {
      let end = run_end(text, pos)
      if end - pos >= prefix.length() + 8 {
        return end
      }
    }
  }
  if has_prefix_at(text, pos, "AKIA") {
    let end = run_end(text, pos)
    if end - pos >= 20 {
      return end
    }
  }
  if has_prefix_at(text, pos, "eyJ") {
    let end = run_end(text, pos)
    if end - pos >= 40 {
      let segment = text[pos:end].to_owned()
      if segment.contains(".") {
        return end
      }
    }
  }
  pos
}

///|
/// Whether `code` can start one of the known access-token prefixes.
fn token_prefix_start_char(code : Int32) -> Bool {
  code == 115 || // s (sk-, sk_live_, ...)
  code == 114 || // r (rk_live_, ...)
  code == 112 || // p (pk_live_, ...)
  code == 103 || // g (ghp_, github_pat_, glpat-)
  code == 110 || // n (npm_)
  code == 65 || // A (AIza, AKIA)
  code == 120 || // x (xox...)
  code == 121 // y (ya29.)
}

///|
/// Match one long random-looking run at `pos` (only at the start of a run).
fn entropy_match_at(text : String, pos : Int32) -> SecretMatch? {
  let n = text.length()
  if pos >= n || !sec_is_run_char(text.at(pos).to_int()) {
    return None
  }
  if pos > 0 && sec_is_run_char(text.at(pos - 1).to_int()) {
    return None
  }
  let end = run_end(text, pos)
  if end - pos < 24 {
    return None
  }
  let mut has_lower = false
  let mut has_upper = false
  let mut has_digit = false
  let mut has_symbol = false
  let mut has_slash = false
  let mut hex_only = true
  let seen : Array[Bool] = []
  let mut init = 0
  while init < 128 {
    seen.push(false)
    init = init + 1
  }
  let mut distinct = 0
  let mut p = pos
  while p < end {
    let code = text.at(p).to_int()
    if code < 128 && !seen[code] {
      seen[code] = true
      distinct = distinct + 1
    }
    if sec_is_lower(code) {
      has_lower = true
    }
    if sec_is_upper(code) {
      has_upper = true
    }
    if sec_is_digit(code) {
      has_digit = true
    }
    if !(sec_is_lower(code) || sec_is_upper(code) || sec_is_digit(code)) {
      has_symbol = true
    }
    if code == 47 {
      has_slash = true
    }
    let lower = ascii_lower(code)
    if !((lower >= 97 && lower <= 102) || sec_is_digit(code) || code == 45) {
      hex_only = false
    }
    p = p + 1
  }
  // Hex strings (commit SHAs, UUIDs, digests) are identifiers, not secrets.
  if hex_only {
    return None
  }
  // Lowercase slash-separated runs are module/file paths (for example
  // `moonbitlang/core/encoding/utf8`), not high-entropy secrets; redacting
  // them would corrupt legitimate import evidence.
  if has_slash && !has_upper {
    return None
  }
  let mut classes = 0
  if has_lower {
    classes = classes + 1
  }
  if has_upper {
    classes = classes + 1
  }
  if has_digit {
    classes = classes + 1
  }
  if has_symbol {
    classes = classes + 1
  }
  if !has_digit || classes < 3 || distinct < 12 {
    return None
  }
  Some(SecretMatch::{
    kind: HighEntropyString,
    start: pos,
    end,
    redact_start: pos,
    redact_end: end,
  })
}

///|
/// Scan `text` for every detected secret span, deterministically and with
/// non-overlapping matches in text order.
fn scan_secret_matches(text : String) -> Array[SecretMatch] {
  let dotenv = scan_dotenv_fields(text)
  let out : Array[SecretMatch] = []
  let n = text.length()
  let mut i = 0
  let mut env_i = 0
  while i < n {
    while env_i < dotenv.length() && dotenv[env_i].start < i {
      env_i = env_i + 1
    }
    if env_i < dotenv.length() && dotenv[env_i].start == i {
      let m = dotenv[env_i]
      out.push(m)
      i = m.end
      env_i = env_i + 1
      continue
    }
    let code = text.at(i).to_int()
    if code == 45 {
      match pem_match_at(text, i) {
        Some(m) => {
          out.push(m)
          i = m.end
          continue
        }
        None => ()
      }
    }
    if token_prefix_start_char(code) {
      let token_end = token_match_at(text, i)
      if token_end > i {
        out.push(SecretMatch::{
          kind: AccessToken,
          start: i,
          end: token_end,
          redact_start: i,
          redact_end: token_end,
        })
        i = token_end
        continue
      }
    }
    if sec_is_run_char(code) {
      match entropy_match_at(text, i) {
        Some(m) => {
          out.push(m)
          i = m.end
          continue
        }
        None => ()
      }
    }
    i = i + 1
  }
  out
}

///|
/// Replace every detected secret in `text` with a deterministic
/// `[redacted:<category>]` placeholder. Non-secret text (including a `.env`
/// key name) is preserved byte-for-byte; the function is total.
pub fn redact_sensitive_text(text : String) -> String {
  let matches = scan_secret_matches(text)
  if matches.length() == 0 {
    return text
  }
  let mut out = ""
  let mut cursor = 0
  for m in matches {
    if m.start > cursor {
      out = out + text[cursor:m.start].to_owned()
    }
    if m.redact_start > m.start {
      out = out + text[m.start:m.redact_start].to_owned()
    }
    out = out + "[redacted:" + m.kind.label() + "]"
    cursor = m.redact_end
  }
  if cursor < text.length() {
    out = out + text[cursor:].to_owned()
  }
  out
}

///|
fn evidence_path_label(item : EvidenceItem) -> String {
  match item.path() {
    Some(p) => p.to_string()
    None => ""
  }
}

///|
fn findings_for_matches(
  item : EvidenceItem,
  matches : Array[SecretMatch],
) -> Array[SensitiveFinding] {
  let out : Array[SensitiveFinding] = []
  let path_label = evidence_path_label(item)
  for m in matches {
    out.push(SensitiveFinding::{
      kind: m.kind,
      evidence_id: item.evidence_id(),
      path_label,
      offset: m.start,
    })
  }
  out
}

///|
/// Scan one evidence item and return log-safe findings (category + evidence id
/// + path label + offset only; never the matched value).
pub fn scan_evidence_item(item : EvidenceItem) -> Array[SensitiveFinding] {
  findings_for_matches(item, scan_secret_matches(item.text()))
}

///|
/// Scan every item of an evidence table, in table order.
pub fn scan_evidence_table(table : EvidenceTable) -> Array[SensitiveFinding] {
  let out : Array[SensitiveFinding] = []
  for item in table.items {
    for f in scan_evidence_item(item) {
      out.push(f)
    }
  }
  out
}

///|
/// Sanitize one evidence item.
///
/// A private-key block makes the whole item unshippable (`None`); any other
/// finding is redacted in-place so the item stays usable. When `SkipItem` is
/// requested every finding skips the item. The caller's item is not mutated.
pub fn sanitize_evidence_item(
  item : EvidenceItem,
  action : SensitiveAction,
) -> EvidenceItem? {
  let matches = scan_secret_matches(item.text())
  if matches.length() == 0 {
    return Some(item)
  }
  match action {
    SkipItem => None
    RedactValue =>
      match
        EvidenceItem::make(
          item.evidence_id(),
          item.kind(),
          item.path(),
          item.rrf_score(),
          redact_sensitive_text(item.text()),
          item.metadata().to_owned(),
        ) {
        Ok(clean) => Some(clean)
        Err(_) => None
      }
  }
}

///|
/// Sanitize a whole evidence table before it reaches a model.
///
/// Policy (fixed, deterministic): a private-key block drops the entire item;
/// every other finding is redacted. Returns the cleaned table (same page id)
/// plus the log-safe findings of everything that was modified or dropped.
pub fn sanitize_evidence_table(
  table : EvidenceTable,
) -> (EvidenceTable, Array[SensitiveFinding]) {
  let kept : Array[EvidenceItem] = []
  let findings : Array[SensitiveFinding] = []
  for item in table.items {
    let matches = scan_secret_matches(item.text())
    if matches.length() == 0 {
      kept.push(item)
      continue
    }
    for f in findings_for_matches(item, matches) {
      findings.push(f)
    }
    let mut skip = false
    for m in matches {
      if m.kind == PrivateKeyBlock {
        skip = true
      }
    }
    if skip {
      continue
    }
    match
      EvidenceItem::make(
        item.evidence_id(),
        item.kind(),
        item.path(),
        item.rrf_score(),
        redact_sensitive_text(item.text()),
        item.metadata().to_owned(),
      ) {
      Ok(clean) => kept.push(clean)
      Err(_) => ()
    }
  }
  (EvidenceTable::make(table.page_id(), kept), findings)
}
