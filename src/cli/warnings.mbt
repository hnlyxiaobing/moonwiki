///|
pub enum WarningClass {
  Actionable
  VerboseOnly
  InternalOnly
}

///|
fn warning_is_noise(w : String) -> Bool {
  if w.length() == 0 {
    return true
  }
  for c in w {
    let code = c.to_int()
    if code < 32 || code == 127 {
      return true
    }
  }
  false
}

///|
fn warning_is_sensitive_finding(w : String) -> Bool {
  if w.has_prefix("sensitive kind=") {
    return true
  }
  w.contains(" evidence=") && (w.contains(" path=") || w.contains(" offset="))
}

///|
fn warning_is_verbose_only(w : String) -> Bool {
  w.has_prefix("pricing: ") ||
  w.has_prefix("config: ") ||
  (w.has_prefix("sensitive content in ") && w.contains("severity=info)")) ||
  (
    w.contains("truncated-output at max_output_tokens=") &&
    w.contains("; retrying")
  ) ||
  (
    w.contains("model output withheld (") &&
    w.contains("; retrying once with a correction instruction")
  ) ||
  w.has_prefix("malformed-json diagnostic ") ||
  (
    w.contains("documented coverage ") &&
    w.contains("below configured threshold")
  )
}

///|
pub fn classify_warning(w : String) -> WarningClass {
  if warning_is_noise(w) || warning_is_sensitive_finding(w) {
    return InternalOnly
  }
  if warning_is_verbose_only(w) {
    return VerboseOnly
  }
  Actionable
}

///|
pub fn visible_warnings(
  warnings : Array[String],
  verbose : Bool,
) -> Array[String] {
  let out : Array[String] = []
  for w in warnings {
    match classify_warning(w) {
      InternalOnly => continue
      VerboseOnly => if !verbose { continue } else { () }
      Actionable => ()
    }
    let mut seen = false
    for existing in out {
      if existing == w {
        seen = true
        break
      }
    }
    if !seen {
      out.push(w)
    }
  }
  out
}

///|
pub fn emit_warnings(
  warnings : Array[String],
  verbose : Bool,
  io : Stdio,
) -> Unit {
  for w in visible_warnings(warnings, verbose) {
    io.err("warning: " + w)
  }
}

///|
pub fn emit_sensitive_verbose_line(
  scan : (Int32, Array[(String, Int32)])?,
  io : Stdio,
) -> Unit {
  match scan {
    None => ()
    Some(pair) => {
      let (total, by_kind) = pair
      if total == 0 {
        return
      }
      let mut kinds = ""
      let mut first = true
      for kv in by_kind {
        if !first {
          kinds = kinds + ", "
        }
        first = false
        kinds = kinds + kv.0 + "=" + kv.1.to_string()
      }
      io.err(
        "sensitive scan: " +
        total.to_string() +
        " findings sanitized" +
        (if kinds.length() > 0 { " (" + kinds + ")" } else { "" }),
      )
    }
  }
}
