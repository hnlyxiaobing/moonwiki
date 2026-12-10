///|
/// Credential hygiene helpers for the git adapter.
///
/// Git is never given a URL for local/bare snapshots, but error text or command
/// output may still echo a URL a caller put into a message. Any diagnostics the
/// adapter surfaces pass through `redact_userinfo` first so `user:secret@host`
/// can never leak into logs, reports or error messages.

///|
/// Replace any URL userinfo (the `user[:password]` part before `@`) with
/// `***`, leaving the scheme and host intact.
///
/// Only the authority of `scheme://...` URLs is rewritten; SCP-style references
/// (`git@host:path`) are usernames, not secrets, and are left untouched.
/// The function is pure: no I/O, no clock, no configuration.
pub fn redact_userinfo(text : String) -> String {
  let n = text.length()
  let mut out = ""
  let mut i = 0
  while i < n {
    match find_from(text, i, "://") {
      None => {
        out = out + text[i:].to_owned()
        i = n
      }
      Some(marker) => {
        out = out + text[i:marker + 3].to_owned()
        let start = marker + 3
        let mut end = start
        while end < n {
          let c = text.at(end).to_int()
          if c == 47 || c == 63 || c == 35 {
            break
          }
          end = end + 1
        }
        let mut at = -1
        let mut k = start
        while k < end {
          if text.at(k).to_int() == 64 {
            at = k
          }
          k = k + 1
        }
        if at >= 0 {
          out = out + "***" + text[at:end].to_owned()
        } else {
          out = out + text[start:end].to_owned()
        }
        i = end
      }
    }
  }
  out
}

///|
/// Find `needle` in `text` at or after `from`; returns the start offset.
fn find_from(text : String, from : Int32, needle : String) -> Int32? {
  let n = text.length()
  let m = needle.length()
  if m == 0 {
    return Some(from)
  }
  let mut i = from
  while i + m <= n {
    if text[i:i + m].to_owned() == needle {
      return Some(i)
    }
    i = i + 1
  }
  None
}

///|
/// Flatten repository-controlled diagnostics into one bounded line: control
/// characters (including ANSI escapes and embedded newlines) become spaces and
/// the result is capped at `MAX_DIAGNOSTIC` code units. This keeps error text
/// from forging log / CLI lines; `redact_userinfo` must run first.
pub const MAX_DIAGNOSTIC : Int32 = 512

///|
fn sanitize_diagnostic(text : String) -> String {
  let limit = if text.length() > MAX_DIAGNOSTIC {
    MAX_DIAGNOSTIC
  } else {
    text.length()
  }
  let mut out = ""
  let mut i = 0
  while i < limit {
    let c = text.at(i).to_int()
    if c < 32 || c == 127 {
      out = out + " "
    } else {
      out = out + text[i:i + 1].to_owned()
    }
    i = i + 1
  }
  out.trim().to_owned()
}
