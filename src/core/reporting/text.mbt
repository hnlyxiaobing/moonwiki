///|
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
fn is_blank(text : String) -> Bool {
  text.trim().length() == 0
}

///|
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
fn require_optional_text(
  text : String?,
  field : String,
) -> Result[Unit, ReportingError] {
  match text {
    None => Ok(())
    Some(value) => require_text(value, field)
  }
}
