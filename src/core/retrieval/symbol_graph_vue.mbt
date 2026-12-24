// Vue SFC (`.vue`) `<script>` / `<script setup>` extraction (ADR-053).
//
// Deliberately a line-oriented subset: template/style and every line outside
// `<script ...>` ... `</script>` blocks are replaced with empty lines so the
// original 1-based line numbers stay intact, then the existing JS/TS extractor
// runs on the masked lines. Template expressions and style blocks are never
// parsed; an SFC without a script block yields zero symbols and no warning.

///|
fn sg_vue_starts_script(trimmed_lower : String) -> Bool {
  if !trimmed_lower.has_prefix("<script") {
    return false
  }
  let rest = trimmed_lower[7:].to_owned()
  if rest.length() == 0 {
    return true
  }
  rest[0] == '>' || rest[0] == ' ' || rest[0] == '\t' || rest[0] == '/'
}

///|
fn sg_vue_mask_lines(lines : Array[String]) -> Array[String] {
  let out : Array[String] = []
  let mut in_script = false
  let mut in_open_tag = false
  for line in lines {
    if in_script {
      let lower = line.to_lower()
      match lower.find("</script") {
        Some(pos) => {
          out.push(line[:pos].to_owned())
          in_script = false
        }
        None => out.push(line)
      }
    } else if in_open_tag {
      let lower = line.to_lower()
      match lower.find(">") {
        Some(pos) => {
          in_open_tag = false
          let rest = line[pos + 1:].to_owned()
          let rest_lower = rest.to_lower()
          match rest_lower.find("</script") {
            Some(close_pos) => out.push(rest[:close_pos].to_owned())
            None => {
              out.push(rest)
              in_script = true
            }
          }
        }
        None => out.push("")
      }
    } else {
      let trimmed = line.trim().to_owned()
      let lower = trimmed.to_lower()
      if sg_vue_starts_script(lower) {
        match lower.find(">") {
          Some(pos) => {
            let rest = trimmed[pos + 1:].to_owned()
            let rest_lower = rest.to_lower()
            match rest_lower.find("</script") {
              Some(close_pos) => out.push(rest[:close_pos].to_owned())
              None => {
                out.push(rest)
                in_script = true
              }
            }
          }
          None => {
            out.push("")
            in_open_tag = true
          }
        }
      } else {
        out.push("")
      }
    }
  }
  out
}

///|
fn sg_extract_vue(
  path : String,
  lines : Array[String],
) -> (Array[SymbolEntry], Array[SgRawRef]) {
  let masked = sg_vue_mask_lines(lines)
  let (raw_symbols, refs) = sg_extract_js(masked)
  (sg_finalize_symbols(path, raw_symbols, lines.length()), refs)
}
