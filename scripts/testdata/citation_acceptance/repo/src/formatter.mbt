// Deterministic text formatting for Ledger reports.

///|
pub fn heading(title : String) -> String {
  "## " + title
}

///|
pub fn bullet(text : String) -> String {
  "- " + text
}

///|
pub fn join_lines(lines : Array[String]) -> String {
  let mut out = ""
  let mut first = true
  for line in lines {
    if !first {
      out = out + "\n"
    }
    out = out + line
    first = false
  }
  out
}

///|
pub fn one_line(text : String) -> String {
  text.replace_all(old="\n", new=" ")
}
