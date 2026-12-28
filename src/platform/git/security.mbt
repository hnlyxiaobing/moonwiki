///|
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
pub const MAX_DIAGNOSTIC : Int32 = 512

///|
fn sanitize_diagnostic(text : String) -> String {
  // Bound by Unicode scalar characters and iterate `Char`s: indexing UTF-16
  // units and slicing `text[i:i+1]` would erase non-BMP characters and could
  // truncate inside a surrogate pair.
  let out = StringBuilder()
  let mut count = 0
  for c in text {
    if count >= MAX_DIAGNOSTIC {
      break
    }
    let code = c.to_int()
    if code < 32 || code == 127 {
      out.write_char(' ')
    } else {
      out.write_char(c)
    }
    count = count + 1
  }
  out.to_string().trim().to_owned()
}
