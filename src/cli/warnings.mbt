// Warning classification and single-render ownership (plan SF-04/SF-05,
// §7.4/§7.5). Pure functions plus one `emit` entry point:
//
//   * `classify_warning` separates actionable user warnings from
//     internal-only sensitive-finding lines and verbose-only diagnostics;
//   * `visible_warnings` applies the classification, drops blank/control
//     lines and de-duplicates keeping the first occurrence;
//   * `emit_warnings` is the ONLY place a warning string reaches stderr;
//     every terminal path (generate / update / persist / --json) funnels
//     through it, so a warning is printed exactly once;
//   * `emit_sensitive_verbose_line` prints the aggregated scan statistics
//     under `--verbose` (counts only — never evidence ids/paths/offsets).
//
// Red line: the exit-code classifier (`classify_generate_outcome`) reads the
// RAW warning list for the `budget exhausted` prefix; this filter must never
// be applied before classification (plan §10.3).

///|
/// Visibility class of one warning line.
pub enum WarningClass {
  /// Actionable: printed once by default, kept in report/JSON warnings.
  Actionable
  /// Diagnostic detail: printed only under `--verbose`.
  VerboseOnly
  /// Internal/safety detail: never printed (the report carries the aggregate).
  InternalOnly
}

///|
/// Blank or control-character line (never a user-actionable warning).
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
/// The current per-finding sensitive report line shape: the scan granularity
/// moved to the report's `sensitive_scan` aggregate, so these lines are
/// dropped at the CLI boundary as a defensive net (plan §7.4.3: even if a
/// future change pushes `report_line()` back into warnings, the terminal and
/// JSON channels stay free of them).
fn warning_is_sensitive_finding(w : String) -> Bool {
  if w.has_prefix("sensitive kind=") {
    return true
  }
  // Old-format defence: any line carrying the finding-specific
  // `evidence=` token together with a path/offset label.
  w.contains(" evidence=") && (w.contains(" path=") || w.contains(" offset="))
}

///|
/// Diagnostics that only make sense with `--verbose` (pricing/config
/// provenance lines routed through the warnings channel).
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
/// Filter a raw warning list: drop internal-only and (unless `verbose`)
/// verbose-only lines, drop blanks/control characters, de-duplicate keeping
/// the first occurrence.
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
/// The single stderr warning emitter. Every terminal path calls this exactly
/// once per run.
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
/// One `--verbose` aggregate line for the sensitive scan: counts only, keyed
/// by kind label, no evidence ids / paths / offsets / secret values. Silent
/// when the scan is absent (`None`) or found nothing.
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
