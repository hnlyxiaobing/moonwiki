// Internal text predicates shared by the reporting validators.
//
// Reporting accepts identifiers, messages and reasons from its caller. Pure
// predicates keep the validation rules in one place so every public constructor
// rejects the same malformed text.

///|
/// Whether a string contains a C0 control character (U+0000..U+001F) or DEL
/// (U+007F). Such characters are not valid in single-line identifiers and are
/// rejected instead of being silently stripped.
fn has_control_chars(text : String) -> Bool {
  for c in text {
    let code = c.to_int()
    if code < 32 || code == 127 {
      return true
    }
  }
  false
}

///|
/// Whether a string is empty or whitespace-only.
fn is_blank(text : String) -> Bool {
  text.trim().length() == 0
}

///|
/// Validate a required single-line field: non-blank and free of control
/// characters.
fn require_text(text : String, field : String) -> Result[Unit, ReportingError] {
  if is_blank(text) {
    return Err(EmptyField(field))
  }
  if has_control_chars(text) {
    return Err(InvalidText(field))
  }
  Ok(())
}

///|
/// Validate an optional single-line field: `None` is accepted, `Some` must be
/// non-blank and free of control characters.
fn require_optional_text(
  text : String?,
  field : String,
) -> Result[Unit, ReportingError] {
  match text {
    None => Ok(())
    Some(value) => require_text(value, field)
  }
}
