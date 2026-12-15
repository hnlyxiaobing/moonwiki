// Frontmatter validation (product spec §8.1, architecture §5.3).
//
// The validator inspects a raw, untrusted frontmatter draft against the
// system-injected `RenderContext`. Every frontmatter field is system-owned, so
// a model-supplied draft can only confirm the system values; any disagreement
// is a system-field override and blocks publication.

///|
/// A raw, untrusted frontmatter draft.
///
/// Each `Some` value is exactly what the candidate frontmatter claims; `None`
/// means the key was absent. `sources` is `None` when the key was absent.
/// Values are deliberately not pre-validated: `validate_frontmatter` checks
/// presence, types, formats and canonical ordering, then compares every field
/// to the system `RenderContext`.
#derive(Eq, Debug)
pub(all) struct FrontmatterDraft {
  /// Raw `title` value, if present.
  title : String?
  /// Raw `slug` value, if present.
  slug : String?
  /// Raw `order` scalar, if present (kept as text so type errors are visible).
  order : String?
  /// Raw `generated_at` value, if present.
  generated_at : String?
  /// Raw `commit` value, if present.
  commit : String?
  /// Raw `model` value, if present.
  model : String?
  /// Raw `language` value, if present.
  language : String?
  /// Raw `confidence` value, if present.
  confidence : String?
  /// Raw `sources` list, if present.
  sources : Array[String]?
  /// Keys outside the fixed schema, in the order they appeared.
  extra_fields : Array[String]
}

///|
/// Parse a signed decimal integer token. Returns `None` for non-integers
/// (fractions, exponents, letters) and for values outside the `Int32` range.
fn parse_int_token(raw : String) -> Int32? {
  let n = raw.length()
  if n == 0 {
    return None
  }
  let mut i = 0
  let mut negative = false
  let code0 = raw.at(0).to_int()
  if code0 == 45 || code0 == 43 {
    negative = code0 == 45
    i = 1
  }
  if i >= n {
    return None
  }
  let mut acc = 0
  while i < n {
    let code = raw.at(i).to_int()
    if code < 48 || code > 57 {
      return None
    }
    let digit = code - 48
    if acc > (2147483647 - digit) / 10 {
      return None
    }
    acc = acc * 10 + digit
    i = i + 1
  }
  if negative {
    Some(-acc)
  } else {
    Some(acc)
  }
}

///|
/// True when every character of `text` is an ASCII digit.
fn is_digits(text : String) -> Bool {
  if text.length() == 0 {
    return false
  }
  for c in text {
    let code = c.to_int()
    if code < 48 || code > 57 {
      return false
    }
  }
  true
}

///|
/// Parse the substring `[start, end)` as a non-negative integer.
fn digits_value(text : String, start : Int32, end : Int32) -> Int32 {
  let mut acc = 0
  let mut i = start
  while i < end {
    acc = acc * 10 + (text.at(i).to_int() - 48)
    i = i + 1
  }
  acc
}

///|
/// True when `text` is exactly `YYYY-MM-DDTHH:MM:SSZ` with in-range fields.
///
/// Only the UTC `Z` form used by the product spec is accepted; offsets,
/// fractional seconds and date-only values are rejected so frontmatter is
/// byte-canonical.
fn is_rfc3339_utc(text : String) -> Bool {
  if text.length() != 20 {
    return false
  }
  if text.at(4).to_int() != 45 ||
    text.at(7).to_int() != 45 ||
    text.at(10).to_int() != 84 ||
    text.at(13).to_int() != 58 ||
    text.at(16).to_int() != 58 ||
    text.at(19).to_int() != 90 {
    return false
  }
  let year = text[0:4].to_owned()
  let month = text[5:7].to_owned()
  let day = text[8:10].to_owned()
  let hour = text[11:13].to_owned()
  let minute = text[14:16].to_owned()
  let second = text[17:19].to_owned()
  if !is_digits(year) ||
    !is_digits(month) ||
    !is_digits(day) ||
    !is_digits(hour) ||
    !is_digits(minute) ||
    !is_digits(second) {
    return false
  }
  let m = digits_value(text, 5, 7)
  let d = digits_value(text, 8, 10)
  let h = digits_value(text, 11, 13)
  let mi = digits_value(text, 14, 16)
  let s = digits_value(text, 17, 19)
  m >= 1 && m <= 12 && d >= 1 && d <= 31 && h <= 23 && mi <= 59 && s <= 59
}

///|
/// True when `sources` is strictly ascending, which enforces both sorting and
/// de-duplication.
fn is_canonical_sources(sources : Array[String]) -> Bool {
  let mut i = 1
  while i < sources.length() {
    let previous = match @model.RepoPath::parse(sources[i - 1]) {
      Ok(path) => path
      Err(_) => return false
    }
    let current = match @model.RepoPath::parse(sources[i]) {
      Ok(path) => path
      Err(_) => return false
    }
    if previous.compare(current) >= 0 {
      return false
    }
    i = i + 1
  }
  true
}

///|
/// True when `sources` equals the context sources (same order and values).
fn sources_match_context(
  sources : Array[String],
  context : RenderContext,
) -> Bool {
  let expected = context.sources()
  if sources.length() != expected.length() {
    return false
  }
  let mut i = 0
  while i < sources.length() {
    if sources[i] != expected[i].to_string() {
      return false
    }
    i = i + 1
  }
  true
}

///|
/// Validate a raw frontmatter draft against the system-injected context.
///
/// Blocking rules (product spec §8.1, architecture §5.3):
/// - every required field (`title`, `slug`, `order`, `generated_at`, `commit`,
///   `model`, `language`, `confidence`, `sources`) must be present;
/// - `order` must be a non-negative integer; `generated_at` must be
///   `YYYY-MM-DDTHH:MM:SSZ`; `confidence` must be `high`/`medium`/`low`;
/// - `slug` and every source must be a valid repository-relative path; all
///   scalar fields must be a single printable line;
/// - `sources` must be sorted and de-duplicated (canonical order);
/// - every field is system-owned, so any value that disagrees with the
///   `RenderContext` is a system-field override;
/// - keys outside the fixed schema are rejected.
///
/// Issues are appended in a fixed field order, so the same draft and context
/// always produce an `Eq` report.
pub fn validate_frontmatter(
  draft : FrontmatterDraft,
  context : RenderContext,
) -> ValidationReport {
  validate_frontmatter_opt(draft, Some(context))
}

///|
/// Validate a raw frontmatter draft without a system `RenderContext`.
///
/// Shape/type/format/canonical-order rules still run, while system-equality
/// comparisons are skipped. Used when an artifact is inspected without the
/// generation context (`mw validate --strict`, rendered frontmatter checks).
pub fn validate_frontmatter_shape(draft : FrontmatterDraft) -> ValidationReport {
  validate_frontmatter_opt(draft, None)
}

///|
/// Shared frontmatter validation with an optional system context.
fn validate_frontmatter_opt(
  draft : FrontmatterDraft,
  context : RenderContext?,
) -> ValidationReport {
  let errors : Array[ValidationIssue] = []
  let title_expected : String? = match context {
    Some(ctx) => Some(ctx.title())
    None => None
  }
  validate_text_field(errors, "title", draft.title, title_expected, true)
  validate_slug_field(errors, draft.slug, context)
  validate_order_field(errors, draft.order, context)
  validate_generated_at_field(errors, draft.generated_at, context)
  let commit_expected : String? = match context {
    Some(ctx) => Some(ctx.commit())
    None => None
  }
  validate_text_field(errors, "commit", draft.commit, commit_expected, true)
  let model_expected : String? = match context {
    Some(ctx) => Some(ctx.model())
    None => None
  }
  validate_text_field(errors, "model", draft.model, model_expected, true)
  let language_expected : String? = match context {
    Some(ctx) => Some(ctx.language())
    None => None
  }
  validate_text_field(
    errors,
    "language",
    draft.language,
    language_expected,
    true,
  )
  validate_confidence_field(errors, draft.confidence, context)
  validate_sources_field(errors, draft.sources, context)
  for key in draft.extra_fields {
    errors.push(
      ValidationIssue::make(
        FrontmatterUnknownField,
        "frontmatter." + key,
        "field is not part of the frontmatter schema",
      ),
    )
  }
  ValidationReport::{ errors, warnings: [], source_exemption: None, }
}

///|
/// Validate a required single-line text field and compare it to the system
/// value. When `allow_empty` is false the empty string is also rejected.
fn validate_text_field(
  errors : Array[ValidationIssue],
  name : String,
  value : String?,
  expected : String?,
  allow_empty : Bool,
) -> Unit {
  let location = "frontmatter." + name
  match value {
    None =>
      errors.push(
        ValidationIssue::make(
          FrontmatterMissingField,
          location,
          "required field is missing",
        ),
      )
    Some(raw) => {
      if !allow_empty && raw.length() == 0 {
        errors.push(
          ValidationIssue::make(
            FrontmatterInvalidValue,
            location,
            "value must not be empty",
          ),
        )
        return
      }
      if has_control_char(raw) {
        errors.push(
          ValidationIssue::make(
            FrontmatterInvalidValue,
            location,
            "value must be a single printable line",
          ),
        )
        return
      }
      match expected {
        Some(system_value) =>
          if raw != system_value {
            errors.push(
              ValidationIssue::make(
                FrontmatterSystemOverride,
                location,
                "system-owned field must equal the injected value",
              ),
            )
          }
        None => ()
      }
    }
  }
}

///|
/// Validate the `slug` field: a single printable line that parses as a
/// repository-relative path, equal to the system slug when a context exists.
fn validate_slug_field(
  errors : Array[ValidationIssue],
  value : String?,
  context : RenderContext?,
) -> Unit {
  let location = "frontmatter.slug"
  match value {
    None =>
      errors.push(
        ValidationIssue::make(
          FrontmatterMissingField,
          location,
          "required field is missing",
        ),
      )
    Some(raw) => {
      if raw.length() == 0 || has_control_char(raw) {
        errors.push(
          ValidationIssue::make(
            FrontmatterInvalidValue,
            location,
            "slug must be a non-empty single printable line",
          ),
        )
        return
      }
      match @model.RepoPath::parse(raw) {
        Err(e) =>
          errors.push(
            ValidationIssue::make(
              FrontmatterInvalidValue,
              location,
              e.message(),
            ),
          )
        Ok(_) =>
          match context {
            Some(ctx) =>
              if raw != ctx.slug().to_string() {
                errors.push(
                  ValidationIssue::make(
                    FrontmatterSystemOverride,
                    location,
                    "system-owned field must equal the injected value",
                  ),
                )
              }
            None => ()
          }
      }
    }
  }
}

///|
/// Validate the `order` field: a non-negative integer equal to the system order
/// when a context exists.
fn validate_order_field(
  errors : Array[ValidationIssue],
  value : String?,
  context : RenderContext?,
) -> Unit {
  let location = "frontmatter.order"
  match value {
    None =>
      errors.push(
        ValidationIssue::make(
          FrontmatterMissingField,
          location,
          "required field is missing",
        ),
      )
    Some(raw) =>
      match parse_int_token(raw) {
        None =>
          errors.push(
            ValidationIssue::make(
              FrontmatterTypeMismatch,
              location,
              "order must be an integer",
            ),
          )
        Some(order) =>
          if order < 0 {
            errors.push(
              ValidationIssue::make(
                FrontmatterInvalidValue,
                location,
                "order must not be negative",
              ),
            )
          } else {
            match context {
              Some(ctx) =>
                if order != ctx.order() {
                  errors.push(
                    ValidationIssue::make(
                      FrontmatterSystemOverride,
                      location,
                      "system-owned field must equal the injected value",
                    ),
                  )
                }
              None => ()
            }
          }
      }
  }
}

///|
/// Validate the `generated_at` field: RFC 3339 UTC, equal to the system value
/// when a context exists.
fn validate_generated_at_field(
  errors : Array[ValidationIssue],
  value : String?,
  context : RenderContext?,
) -> Unit {
  let location = "frontmatter.generated_at"
  match value {
    None =>
      errors.push(
        ValidationIssue::make(
          FrontmatterMissingField,
          location,
          "required field is missing",
        ),
      )
    Some(raw) =>
      if !is_rfc3339_utc(raw) {
        errors.push(
          ValidationIssue::make(
            FrontmatterInvalidValue,
            location,
            "generated_at must be YYYY-MM-DDTHH:MM:SSZ",
          ),
        )
      } else {
        match context {
          Some(ctx) =>
            if raw != ctx.generated_at() {
              errors.push(
                ValidationIssue::make(
                  FrontmatterSystemOverride,
                  location,
                  "system-owned field must equal the injected value",
                ),
              )
            }
          None => ()
        }
      }
  }
}

///|
/// Validate the `confidence` field: one of the canonical values, equal to the
/// system confidence when a context exists.
fn validate_confidence_field(
  errors : Array[ValidationIssue],
  value : String?,
  context : RenderContext?,
) -> Unit {
  let location = "frontmatter.confidence"
  match value {
    None =>
      errors.push(
        ValidationIssue::make(
          FrontmatterMissingField,
          location,
          "required field is missing",
        ),
      )
    Some(raw) =>
      match Confidence::parse(raw) {
        Err(e) =>
          errors.push(
            ValidationIssue::make(
              FrontmatterInvalidValue,
              location,
              e.message(),
            ),
          )
        Ok(confidence) =>
          match context {
            Some(ctx) =>
              if confidence != ctx.confidence() {
                errors.push(
                  ValidationIssue::make(
                    FrontmatterSystemOverride,
                    location,
                    "system-owned field must equal the injected value",
                  ),
                )
              }
            None => ()
          }
      }
  }
}

///|
/// Validate the `sources` field: present, canonical (sorted, unique), valid
/// repository paths on a single printable line, equal to the system sources
/// when a context exists.
fn validate_sources_field(
  errors : Array[ValidationIssue],
  value : Array[String]?,
  context : RenderContext?,
) -> Unit {
  let location = "frontmatter.sources"
  match value {
    None =>
      errors.push(
        ValidationIssue::make(
          FrontmatterMissingField,
          location,
          "required field is missing",
        ),
      )
    Some(sources) => {
      let mut index = 0
      let mut invalid = false
      for source in sources {
        let item_location = location + "[" + index.to_string() + "]"
        if source.length() == 0 || has_control_char(source) {
          errors.push(
            ValidationIssue::make(
              FrontmatterInvalidValue,
              item_location,
              "source must be a non-empty single printable line",
            ),
          )
          invalid = true
        } else {
          match @model.RepoPath::parse(source) {
            Err(e) => {
              errors.push(
                ValidationIssue::make(
                  FrontmatterInvalidValue,
                  item_location,
                  e.message(),
                ),
              )
              invalid = true
            }
            Ok(_) => ()
          }
        }
        index = index + 1
      }
      if invalid {
        return
      }
      if !is_canonical_sources(sources) {
        errors.push(
          ValidationIssue::make(
            FrontmatterSourcesNotCanonical,
            location,
            "sources must be sorted and de-duplicated",
          ),
        )
        return
      }
      match context {
        Some(ctx) =>
          if !sources_match_context(sources, ctx) {
            errors.push(
              ValidationIssue::make(
                FrontmatterSystemOverride,
                location,
                "system-owned field must equal the injected value",
              ),
            )
          }
        None => ()
      }
    }
  }
}

// ---------------------------------------------------------------------------
// Rendered frontmatter parser
// ---------------------------------------------------------------------------

///|
/// Shape of the leading frontmatter block in a rendered Markdown page.
priv enum RenderedFrontmatterBlock {
  /// The document does not start with a `---` line.
  Absent
  /// The opening `---` line has no closing `---` line.
  Unterminated
  /// The lines strictly between the two `---` markers.
  Block(Array[String])
}

///|
/// Remove a single trailing carriage return so CRLF input parses like LF.
fn strip_trailing_cr(line : String) -> String {
  let n = line.length()
  if n > 0 && line.at(n - 1).to_int() == 13 {
    line[0:n - 1].to_owned()
  } else {
    line
  }
}

///|
/// Split a rendered page into its leading `---` ... `---` frontmatter block.
fn split_rendered_frontmatter(markdown : String) -> RenderedFrontmatterBlock {
  let lines : Array[String] = []
  for raw in markdown.split("\n") {
    lines.push(strip_trailing_cr(raw.to_owned()))
  }
  if lines.length() == 0 || lines[0] != "---" {
    return Absent
  }
  let body : Array[String] = []
  let mut i = 1
  while i < lines.length() {
    if lines[i] == "---" {
      return Block(body)
    }
    body.push(lines[i])
    i = i + 1
  }
  Unterminated
}

///|
/// Parse one double-quoted scalar exactly as `yaml_quote` emits it: only
/// `\"` and `\\` escapes are accepted and no unescaped quote may appear.
fn parse_quoted_scalar(raw : String) -> Result[String, String] {
  let trimmed = raw.trim()
  let n = trimmed.length()
  if n < 2 || trimmed.at(0).to_int() != 34 || trimmed.at(n - 1).to_int() != 34 {
    return Err("expected a double-quoted scalar")
  }
  let mut out = ""
  let mut seg = 1
  let mut i = 1
  while i < n - 1 {
    let code = trimmed.at(i).to_int()
    if code == 92 {
      if i + 1 >= n - 1 {
        return Err("unterminated escape in quoted scalar")
      }
      out = out + trimmed[seg:i].to_owned()
      let next = trimmed.at(i + 1).to_int()
      if next == 34 {
        out = out + "\""
      } else if next == 92 {
        out = out + "\\"
      } else {
        return Err("unsupported escape in quoted scalar")
      }
      i = i + 2
      seg = i
    } else if code == 34 {
      return Err("unescaped quote in quoted scalar")
    } else {
      i = i + 1
    }
  }
  out = out + trimmed[seg:n - 1].to_owned()
  Ok(out)
}

///|
/// Find the first colon in a frontmatter line.
fn find_frontmatter_colon(line : String) -> Int32? {
  let mut i = 0
  while i < line.length() {
    if line.at(i).to_int() == 58 {
      return Some(i)
    }
    i = i + 1
  }
  None
}

///|
/// Parse rendered frontmatter lines into a draft. Malformed shape (missing
/// colon, duplicate field, bad quoting/escape, malformed sources list) is a
/// blocking `Err(detail)` string; unknown keys are preserved in extra_fields
/// for the schema validator to report.
fn parse_rendered_frontmatter_draft(
  lines : Array[String],
) -> Result[FrontmatterDraft, String] {
  let mut title : String? = None
  let mut slug : String? = None
  let mut order : String? = None
  let mut generated_at : String? = None
  let mut commit : String? = None
  let mut model : String? = None
  let mut language : String? = None
  let mut confidence : String? = None
  let mut sources : Array[String]? = None
  let extra : Array[String] = []
  let seen : Array[String] = []
  let mut i = 0
  while i < lines.length() {
    let line = lines[i]
    if line.trim().length() == 0 {
      return Err("frontmatter contains a blank line")
    }
    let colon = match find_frontmatter_colon(line) {
      Some(v) => v
      None => return Err("frontmatter line is not a key/value pair")
    }
    let key = line[0:colon].to_owned()
    if key.length() == 0 || key.trim() != key {
      return Err("frontmatter key is malformed")
    }
    for existing in seen {
      if existing == key {
        return Err("duplicate frontmatter field: " + key)
      }
    }
    seen.push(key)
    let raw_value = line[colon + 1:line.length()].trim().to_owned()
    if key == "title" {
      match parse_quoted_scalar(raw_value) {
        Ok(v) => title = Some(v)
        Err(e) => return Err("frontmatter.title: " + e)
      }
    } else if key == "slug" {
      match parse_quoted_scalar(raw_value) {
        Ok(v) => slug = Some(v)
        Err(e) => return Err("frontmatter.slug: " + e)
      }
    } else if key == "order" {
      if raw_value.length() == 0 {
        return Err("frontmatter.order must not be empty")
      }
      order = Some(raw_value)
    } else if key == "generated_at" {
      match parse_quoted_scalar(raw_value) {
        Ok(v) => generated_at = Some(v)
        Err(e) => return Err("frontmatter.generated_at: " + e)
      }
    } else if key == "commit" {
      match parse_quoted_scalar(raw_value) {
        Ok(v) => commit = Some(v)
        Err(e) => return Err("frontmatter.commit: " + e)
      }
    } else if key == "model" {
      match parse_quoted_scalar(raw_value) {
        Ok(v) => model = Some(v)
        Err(e) => return Err("frontmatter.model: " + e)
      }
    } else if key == "language" {
      match parse_quoted_scalar(raw_value) {
        Ok(v) => language = Some(v)
        Err(e) => return Err("frontmatter.language: " + e)
      }
    } else if key == "confidence" {
      match parse_quoted_scalar(raw_value) {
        Ok(v) => confidence = Some(v)
        Err(e) => return Err("frontmatter.confidence: " + e)
      }
    } else if key == "sources" {
      if raw_value == "[]" {
        sources = Some([])
      } else if raw_value.length() == 0 {
        let items : Array[String] = []
        let mut j = i + 1
        while j < lines.length() && lines[j].has_prefix("  - ") {
          let item_raw = lines[j][4:lines[j].length()].to_owned()
          match parse_quoted_scalar(item_raw) {
            Ok(v) => items.push(v)
            Err(e) => return Err("frontmatter.sources: " + e)
          }
          j = j + 1
        }
        if items.length() == 0 {
          return Err("frontmatter.sources must be [] or a non-empty list")
        }
        sources = Some(items)
        i = j - 1
      } else {
        return Err("frontmatter.sources must be [] or a list")
      }
    } else {
      extra.push(key)
    }
    i = i + 1
  }
  Ok(FrontmatterDraft::{
    title,
    slug,
    order,
    generated_at,
    commit,
    model,
    language,
    confidence,
    sources,
    extra_fields: extra,
  })
}

///|
/// Validate parsed rendered frontmatter lines against an optional context.
fn validate_rendered_frontmatter_lines(
  lines : Array[String],
  context : RenderContext?,
) -> ValidationReport {
  match parse_rendered_frontmatter_draft(lines) {
    Err(detail) =>
      ValidationReport::{
        errors: [
          ValidationIssue::make(FrontmatterMalformed, "frontmatter", detail),
        ],
        warnings: [],
        source_exemption: None,
      }
    Ok(draft) => validate_frontmatter_opt(draft, context)
  }
}

///|
/// Validate the rendered frontmatter block of a Markdown page against the
/// system `RenderContext`. A missing or unterminated block, malformed shape and
/// any disagreement with the injected values are blocking.
pub fn validate_rendered_frontmatter(
  markdown : String,
  context : RenderContext,
) -> ValidationReport {
  match split_rendered_frontmatter(markdown) {
    Absent =>
      ValidationReport::{
        errors: [
          ValidationIssue::make(
            FrontmatterMalformed,
            "frontmatter",
            "frontmatter block is missing",
          ),
        ],
        warnings: [],
        source_exemption: None,
      }
    Unterminated =>
      ValidationReport::{
        errors: [
          ValidationIssue::make(
            FrontmatterMalformed,
            "frontmatter",
            "frontmatter block is unterminated",
          ),
        ],
        warnings: [],
        source_exemption: None,
      }
    Block(lines) => validate_rendered_frontmatter_lines(lines, Some(context))
  }
}

///|
/// Validate the rendered frontmatter block shape without a system context.
/// Missing or unterminated blocks are blocking `FrontmatterMalformed`.
pub fn validate_rendered_frontmatter_shape(
  markdown : String,
) -> ValidationReport {
  match split_rendered_frontmatter(markdown) {
    Absent =>
      ValidationReport::{
        errors: [
          ValidationIssue::make(
            FrontmatterMalformed,
            "frontmatter",
            "frontmatter block is missing",
          ),
        ],
        warnings: [],
        source_exemption: None,
      }
    Unterminated =>
      ValidationReport::{
        errors: [
          ValidationIssue::make(
            FrontmatterMalformed,
            "frontmatter",
            "frontmatter block is unterminated",
          ),
        ],
        warnings: [],
        source_exemption: None,
      }
    Block(lines) => validate_rendered_frontmatter_lines(lines, None)
  }
}

///|
/// Validate the rendered frontmatter block only when the document has one.
/// Pages without a leading `---` block produce an empty report; this is the
/// normal `mw validate` behavior (frontmatter is optional on hand-authored
/// pages, mandatory under `--strict`).
pub fn validate_rendered_frontmatter_if_present_shape(
  markdown : String,
) -> ValidationReport {
  match split_rendered_frontmatter(markdown) {
    Absent => ValidationReport::empty()
    Unterminated =>
      ValidationReport::{
        errors: [
          ValidationIssue::make(
            FrontmatterMalformed,
            "frontmatter",
            "frontmatter block is unterminated",
          ),
        ],
        warnings: [],
        source_exemption: None,
      }
    Block(lines) => validate_rendered_frontmatter_lines(lines, None)
  }
}
