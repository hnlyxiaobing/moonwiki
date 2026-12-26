///|
fn find_char(text : String, target : Char) -> Int32 {
  let mut i = 0
  while i < text.length() {
    if text.at(i).to_int() == target.to_int() {
      return i
    }
    i = i + 1
  }
  -1
}

///|
fn find_substring(text : String, needle : String) -> Int32 {
  let n = text.length()
  let m = needle.length()
  if m == 0 {
    return 0
  }
  let mut i = 0
  while i + m <= n {
    let mut j = 0
    let mut matched = true
    while j < m {
      if text.at(i + j) != needle.at(j) {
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
fn first_quoted(text : String) -> String? {
  let n = text.length()
  let mut i = 0
  while i < n && text.at(i).to_int() != '"'.to_int() {
    i = i + 1
  }
  if i >= n {
    return None
  }
  let start = i + 1
  let mut j = start
  while j < n && text.at(j).to_int() != '"'.to_int() {
    j = j + 1
  }
  if j >= n {
    return None
  }
  Some(text[start:j].to_owned())
}

///|
fn quoted_after(text : String, marker : String) -> String? {
  let idx = find_substring(text, marker)
  if idx < 0 {
    return None
  }
  first_quoted(text[idx + marker.length():].to_owned())
}

///|
fn after_first_colon(text : String) -> String? {
  let idx = find_char(text, ':')
  if idx < 0 {
    return None
  }
  Some(text[idx + 1:].trim().to_owned())
}

///|
fn after_first_equal(text : String) -> String? {
  let idx = find_char(text, '=')
  if idx < 0 {
    return None
  }
  Some(text[idx + 1:].trim().to_owned())
}

///|
fn first_token(text : String) -> String {
  for part in text.split(" ") {
    let token = part.trim().to_owned()
    if token.length() > 0 {
      return token
    }
  }
  ""
}

///|
fn brace_delta(line : String) -> Int32 {
  let mut delta = 0
  for ch in line {
    if ch == '{' {
      delta = delta + 1
    } else if ch == '}' {
      delta = delta - 1
    }
  }
  delta
}
