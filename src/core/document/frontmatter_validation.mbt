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
    if sources[i - 1] >= sources[i] {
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
  let errors : Array[ValidationIssue] = []
  validate_text_field(errors, "title", draft.title, Some(context.title()), true)
  validate_slug_field(errors, draft.slug, context)
  validate_order_field(errors, draft.order, context)
  validate_generated_at_field(errors, draft.generated_at, context)
  validate_text_field(
    errors,
    "commit",
    draft.commit,
    Some(context.commit()),
    true,
  )
  validate_text_field(errors, "model", draft.model, Some(context.model()), true)
  validate_text_field(
    errors,
    "language",
    draft.language,
    Some(context.language()),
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
/// repository-relative path, equal to the system slug.
fn validate_slug_field(
  errors : Array[ValidationIssue],
  value : String?,
  context : RenderContext,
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
          if raw != context.slug().to_string() {
            errors.push(
              ValidationIssue::make(
                FrontmatterSystemOverride,
                location,
                "system-owned field must equal the injected value",
              ),
            )
          }
      }
    }
  }
}

///|
/// Validate the `order` field: a non-negative integer equal to the system order.
fn validate_order_field(
  errors : Array[ValidationIssue],
  value : String?,
  context : RenderContext,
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
          } else if order != context.order() {
            errors.push(
              ValidationIssue::make(
                FrontmatterSystemOverride,
                location,
                "system-owned field must equal the injected value",
              ),
            )
          }
      }
  }
}

///|
/// Validate the `generated_at` field: RFC 3339 UTC, equal to the system value.
fn validate_generated_at_field(
  errors : Array[ValidationIssue],
  value : String?,
  context : RenderContext,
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
      } else if raw != context.generated_at() {
        errors.push(
          ValidationIssue::make(
            FrontmatterSystemOverride,
            location,
            "system-owned field must equal the injected value",
          ),
        )
      }
  }
}

///|
/// Validate the `confidence` field: one of the canonical values, equal to the
/// system confidence.
fn validate_confidence_field(
  errors : Array[ValidationIssue],
  value : String?,
  context : RenderContext,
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
          if confidence != context.confidence() {
            errors.push(
              ValidationIssue::make(
                FrontmatterSystemOverride,
                location,
                "system-owned field must equal the injected value",
              ),
            )
          }
      }
  }
}

///|
/// Validate the `sources` field: present, canonical (sorted, unique), valid
/// repository paths on a single printable line, equal to the system sources.
fn validate_sources_field(
  errors : Array[ValidationIssue],
  value : Array[String]?,
  context : RenderContext,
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
      if !sources_match_context(sources, context) {
        errors.push(
          ValidationIssue::make(
            FrontmatterSystemOverride,
            location,
            "system-owned field must equal the injected value",
          ),
        )
      }
    }
  }
}
