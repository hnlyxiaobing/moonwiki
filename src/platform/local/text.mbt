///|
pub fn normalize_newlines(text : String) -> String {
  if is_lf_only(text) {
    return text
  }
  let n = text.length()
  let buf = StringBuilder(capacity=n)
  let mut run_start = 0
  let mut i = 0
  while i < n {
    if text.at(i) == '\r' {
      if run_start < i {
        buf.write_view(text[run_start:i])
      }
      buf.write_char('\n')
      if i + 1 < n && text.at(i + 1) == '\n' {
        i = i + 2
      } else {
        i = i + 1
      }
      run_start = i
    } else {
      i = i + 1
    }
  }
  if run_start < n {
    buf.write_view(text[run_start:n])
  }
  buf.to_string()
}

///|
pub fn is_lf_only(text : String) -> Bool {
  for c in text {
    if c == '\r' {
      return false
    }
  }
  true
}

///|
pub async fn read_text_normalized(
  path : String,
  max_bytes : Int32,
) -> Result[String, FsError] {
  match read_text_bounded(path, max_bytes) {
    Ok(text) => Ok(normalize_newlines(text))
    Err(e) => Err(e)
  }
}
