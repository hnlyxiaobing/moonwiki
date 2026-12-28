///|
priv enum DepRef {
  ByName(String)
  ByRelative(String)
  MoonImport(String)
  ByRepoPath(String)
}

///|
priv enum JsonDialect {
  NpmDialect
  ComposerDialect
}

///|
priv struct DepParse {
  refs : Array[DepRef]
  externals : Int32
  malformed : String?
}

///|
priv struct NameEntry {
  name : String
  root : String
}

///|
priv enum DepOutcome {
  Target(String)
  SelfRef
  External
  Unresolved
}

///|
fn is_json_dep_header(dialect : JsonDialect, line : String) -> Bool {
  match dialect {
    NpmDialect =>
      line.has_prefix("\"dependencies\"") ||
      line.has_prefix("\"devDependencies\"") ||
      line.has_prefix("\"peerDependencies\"") ||
      line.has_prefix("\"optionalDependencies\"")
    ComposerDialect =>
      line.has_prefix("\"require\"") || line.has_prefix("\"require-dev\"")
  }
}

///|
fn quoted_pair(line : String) -> (String, String)? {
  let n = line.length()
  let mut i = 0
  while i < n {
    if line.at(i).to_int() == '"'.to_int() {
      let name_start = i + 1
      let mut j = name_start
      while j < n && line.at(j).to_int() != '"'.to_int() {
        j = j + 1
      }
      if j >= n {
        return None
      }
      let name = line[name_start:j].to_owned()
      let mut k = j + 1
      while k < n && line.at(k).to_int() != ':'.to_int() {
        k = k + 1
      }
      if k >= n {
        return None
      }
      let mut v = k + 1
      while v < n &&
            (
              line.at(v).to_int() == ' '.to_int() ||
              line.at(v).to_int() == '\t'.to_int()
            ) {
        v = v + 1
      }
      if v >= n || line.at(v).to_int() != '"'.to_int() {
        return None
      }
      let mut w = v + 1
      while w < n && line.at(w).to_int() != '"'.to_int() {
        w = w + 1
      }
      if w >= n {
        return None
      }
      return Some((name, line[v + 1:w].to_owned()))
    }
    i = i + 1
  }
  None
}

///|
fn json_dependency_ref(name : String, value : String) -> DepRef {
  if value.has_prefix("file:") {
    ByRelative(value[5:].to_owned())
  } else if value.has_prefix("link:") {
    ByRelative(value[5:].to_owned())
  } else if value.has_prefix(".") {
    ByRelative(value)
  } else {
    ByName(name)
  }
}

///|
fn parse_json_dependencies(text : String, dialect : JsonDialect) -> DepParse {
  let refs : Array[DepRef] = []
  let mut in_deps = false
  let mut depth = 0
  for line in text.split("\n") {
    let trimmed = line.trim().to_owned()
    if trimmed.length() == 0 {
      continue
    }
    if !in_deps {
      if is_json_dep_header(dialect, trimmed) {
        in_deps = true
        depth = brace_delta(trimmed)
        if depth <= 0 {
          in_deps = false
        }
      }
    } else {
      match quoted_pair(trimmed) {
        Some((name, value)) => refs.push(json_dependency_ref(name, value))
        None => ()
      }
      depth = depth + brace_delta(trimmed)
      if depth <= 0 {
        in_deps = false
      }
    }
  }
  DepParse::{ refs, externals: 0, malformed: None, }
}

///|
fn toml_key(line : String) -> String? {
  let idx = find_char(line, '=')
  if idx <= 0 {
    return None
  }
  let key = line[:idx].trim().to_owned()
  if key.length() == 0 {
    None
  } else {
    Some(key)
  }
}

///|
fn parse_cargo_dependencies(text : String) -> DepParse {
  let refs : Array[DepRef] = []
  let mut section = ""
  for line in text.split("\n") {
    let trimmed = line.trim().to_owned()
    if trimmed.length() == 0 || trimmed.has_prefix("#") {
      continue
    }
    if trimmed.has_prefix("[") && trimmed.has_suffix("]") {
      section = trimmed
      continue
    }
    if section.contains("dependencies") {
      match toml_key(trimmed) {
        Some(name) =>
          match after_first_equal(trimmed) {
            Some(value) =>
              if value.contains("path") {
                match first_quoted(value) {
                  Some(path) => refs.push(ByRelative(path))
                  None => refs.push(ByName(name))
                }
              } else {
                refs.push(ByName(name))
              }
            None => ()
          }
        None => ()
      }
    }
  }
  DepParse::{ refs, externals: 0, malformed: None, }
}

///|
fn parse_go_replace(refs : Array[DepRef], body : String) -> Unit {
  let arrow = find_substring(body, "=>")
  if arrow < 0 {
    return
  }
  let rhs = body[arrow + 2:].trim().to_owned()
  if rhs.length() == 0 {
    return
  }
  if rhs.has_prefix(".") || rhs.has_prefix("/") || rhs.contains("\\") {
    refs.push(ByRelative(rhs))
  } else {
    let name = first_token(rhs)
    if name.length() > 0 {
      refs.push(ByName(name))
    }
  }
}

///|
fn parse_go_dependencies(text : String) -> DepParse {
  let refs : Array[DepRef] = []
  let mut in_require = false
  let mut in_replace = false
  for line in text.split("\n") {
    let trimmed = line.trim().to_owned()
    if trimmed.length() == 0 || trimmed.has_prefix("//") {
      continue
    }
    if trimmed == "require (" {
      in_require = true
      continue
    }
    if trimmed == "replace (" {
      in_replace = true
      continue
    }
    if trimmed == ")" {
      in_require = false
      in_replace = false
      continue
    }
    if trimmed.has_prefix("require ") {
      let name = first_token(trimmed[8:].trim().to_owned())
      if name.length() > 0 {
        refs.push(ByName(name))
      }
    } else if trimmed.has_prefix("replace ") {
      parse_go_replace(refs, trimmed[8:].trim().to_owned())
    } else if in_require {
      let name = first_token(trimmed)
      if name.length() > 0 {
        refs.push(ByName(name))
      }
    } else if in_replace {
      parse_go_replace(refs, trimmed)
    }
  }
  DepParse::{ refs, externals: 0, malformed: None, }
}

///|
fn strip_toml_comment(line : String) -> String {
  let n = line.length()
  let mut i = 0
  let mut quote = 0
  while i < n {
    let code = line.at(i).to_int()
    if quote != 0 {
      if quote == 34 && code == 92 {
        i = i + 2
        continue
      }
      if code == quote {
        quote = 0
      }
    } else if code == 34 || code == 39 {
      quote = code
    } else if code == 35 {
      return line[:i].to_owned()
    }
    i = i + 1
  }
  line
}

///|
fn toml_assignment(line : String) -> (String, String)? {
  let n = line.length()
  let mut i = 0
  let mut quote = 0
  while i < n {
    let code = line.at(i).to_int()
    if quote != 0 {
      if quote == 34 && code == 92 {
        i = i + 2
        continue
      }
      if code == quote {
        quote = 0
      }
    } else if code == 34 || code == 39 {
      quote = code
    } else if code == 61 {
      let key = line[:i].trim().to_owned()
      let value = line[i + 1:].trim().to_owned()
      return Some((key, value))
    }
    i = i + 1
  }
  None
}

///|
fn toml_quoted_string(text : String) -> String? {
  let n = text.length()
  if n < 2 {
    return None
  }
  let quote = text.at(0).to_int()
  if quote != 34 && quote != 39 {
    return None
  }
  let mut i = 1
  while i < n {
    let code = text.at(i).to_int()
    if quote == 34 && code == 92 {
      i = i + 2
      continue
    }
    if code == quote {
      if text[i + 1:].trim().length() == 0 {
        return Some(text[1:i].to_owned())
      }
      return None
    }
    i = i + 1
  }
  None
}

///|
fn toml_key_name(key : String) -> String {
  let k = key.trim().to_owned()
  if k.length() >= 2 && (k.at(0).to_int() == 34 || k.at(0).to_int() == 39) {
    match toml_quoted_string(k) {
      Some(value) => value
      None => ""
    }
  } else {
    k
  }
}

///|
fn is_relative_local_path(path : String) -> Bool {
  let p = path.trim().to_owned()
  if p.length() == 0 {
    return false
  }
  if p.has_prefix("/") || p.has_prefix("\\") {
    return false
  }
  if p.length() >= 2 && p.at(1).to_int() == 58 {
    return false
  }
  if p.contains("://") {
    return false
  }
  true
}

///|
fn dep_ref_key(reference : DepRef) -> String {
  match reference {
    ByName(name) => "name:" + name
    ByRelative(path) => "path:" + path
    MoonImport(name) => "import:" + name
    ByRepoPath(path) => "repo:" + path
  }
}

///|
fn push_unique_dep_ref(refs : Array[DepRef], reference : DepRef) -> Unit {
  let key = dep_ref_key(reference)
  for existing in refs {
    if dep_ref_key(existing) == key {
      return
    }
  }
  refs.push(reference)
}

///|
fn is_toml_space_code(code : Int32) -> Bool {
  code == 32 || code == 9 || code == 10 || code == 13
}

///|
fn is_toml_key_char(code : Int32) -> Bool {
  (code >= 48 && code <= 57) ||
  (code >= 65 && code <= 90) ||
  (code >= 97 && code <= 122) ||
  code == 45 ||
  code == 95
}

///|
fn collect_toml_balanced_value(
  lines : Array[String],
  start : Int32,
  initial : String,
  open_code : Int32,
  close_code : Int32,
  unterminated_reason : String,
) -> (String, Int32, String?) {
  let buf = StringBuilder()
  let mut line_index = start
  let mut fragment = initial
  let mut depth = 0
  let mut quote = 0
  let mut malformed : String? = None
  let mut done = false
  while !done {
    buf.write_string(fragment)
    buf.write_string("\n")
    let n = fragment.length()
    let mut j = 0
    while j < n && !done {
      let code = fragment.at(j).to_int()
      if quote != 0 {
        if quote == 34 && code == 92 {
          j = j + 2
          continue
        }
        if code == quote {
          quote = 0
        }
      } else if code == 34 || code == 39 {
        quote = code
      } else if code == open_code {
        depth = depth + 1
      } else if code == close_code {
        depth = depth - 1
        if depth <= 0 {
          done = true
        } else if depth < 0 {
          malformed = Some("unexpected closing delimiter in dependency value")
        }
      }
      j = j + 1
    }
    if malformed is Some(_) {
      break
    }
    if done {
      break
    }
    if quote != 0 {
      malformed = Some("unterminated string in dependency value")
      break
    }
    line_index = line_index + 1
    if line_index >= lines.length() {
      malformed = Some(unterminated_reason)
      break
    }
    fragment = strip_toml_comment(lines[line_index])
  }
  (buf.to_string(), line_index, malformed)
}

///|
fn parse_toml_array_items(raw : String) -> (Array[String], String?) {
  let items : Array[String] = []
  let mut started = false
  let mut depth = 0
  let mut brace_depth = 0
  let mut quote = 0
  let mut current = StringBuilder()
  let mut malformed : String? = None
  // Iterate Unicode scalar values. The previous UTF-16-unit slicing turned
  // surrogate halves into empty strings and silently deleted non-BMP chars.
  let mut escape_next = false
  let mut in_comment = false
  for c in raw {
    let code = c.to_int()
    if in_comment {
      if code == 10 {
        in_comment = false
        current.write_char(c)
      }
      continue
    }
    if quote != 0 {
      if escape_next {
        current.write_char(c)
        escape_next = false
        continue
      }
      current.write_char(c)
      if quote == 34 && code == 92 {
        // Keep the escaped next character verbatim (raw escape preservation).
        escape_next = true
      } else if code == quote {
        quote = 0
      }
      continue
    }
    if code == 34 || code == 39 {
      quote = code
      current.write_char(c)
      continue
    }
    if code == 35 {
      in_comment = true
      continue
    }
    if !started {
      if code == 91 {
        started = true
        depth = 1
      }
      continue
    }
    if code == 91 {
      depth = depth + 1
      current.write_char(c)
      continue
    }
    if code == 93 {
      depth = depth - 1
      if depth == 0 {
        let item = current.to_string().trim().to_owned()
        if item.length() > 0 {
          items.push(item)
        }
        break
      }
      current.write_char(c)
      continue
    }
    if code == 123 {
      brace_depth = brace_depth + 1
      current.write_char(c)
      continue
    }
    if code == 125 {
      brace_depth = brace_depth - 1
      if brace_depth < 0 {
        malformed = Some("unexpected closing brace in dependency array")
        break
      }
      current.write_char(c)
      continue
    }
    if code == 44 && depth == 1 && brace_depth == 0 {
      let item = current.to_string().trim().to_owned()
      if item.length() > 0 {
        items.push(item)
      }
      current = StringBuilder()
      continue
    }
    current.write_char(c)
  }
  if quote != 0 || escape_next {
    malformed = first_problem(
      malformed, "unterminated string in dependency array",
    )
  }
  if !started {
    malformed = first_problem(malformed, "malformed dependency array")
  } else if depth != 0 {
    malformed = first_problem(malformed, "unterminated dependency array")
  }
  (items, malformed)
}

///|
fn inline_table_value_after_key(
  body : String,
  after_key : Int32,
  end : Int32,
) -> (Bool, String?) {
  let mut k = after_key
  while k < end && is_toml_space_code(body.at(k).to_int()) {
    k = k + 1
  }
  if k >= end || body.at(k).to_int() != 61 {
    return (false, None)
  }
  k = k + 1
  while k < end && is_toml_space_code(body.at(k).to_int()) {
    k = k + 1
  }
  if k >= end {
    return (true, None)
  }
  let quote = body.at(k).to_int()
  if quote != 34 && quote != 39 {
    return (true, None)
  }
  let value_start = k + 1
  let mut value_end = value_start
  while value_end < end {
    let code = body.at(value_end).to_int()
    if quote == 34 && code == 92 {
      value_end = value_end + 2
      continue
    }
    if code == quote {
      return (true, Some(body[value_start:value_end].to_owned()))
    }
    value_end = value_end + 1
  }
  (true, None)
}

///|
fn inline_table_string_field(body : String, key : String) -> String? {
  let mut start = 0
  let mut end = body.length()
  if end > start && body.at(start).to_int() == 123 {
    start = start + 1
  }
  if end > start && body.at(end - 1).to_int() == 125 {
    end = end - 1
  }
  let mut i = start
  while i < end {
    let code = body.at(i).to_int()
    if code == 34 || code == 39 {
      let quote = code
      let token_start = i + 1
      let mut j = token_start
      let mut closed = false
      while j < end {
        let cj = body.at(j).to_int()
        if quote == 34 && cj == 92 {
          j = j + 2
          continue
        }
        if cj == quote {
          closed = true
          break
        }
        j = j + 1
      }
      if !closed {
        return None
      }
      let token = body[token_start:j].to_owned()
      if token == key {
        let (matched, value) = inline_table_value_after_key(body, j + 1, end)
        if matched {
          return value
        }
      }
      i = j + 1
      continue
    }
    if is_toml_key_char(code) {
      let token_start = i
      while i < end && is_toml_key_char(body.at(i).to_int()) {
        i = i + 1
      }
      let token = body[token_start:i].to_owned()
      if token == key {
        let (matched, value) = inline_table_value_after_key(body, i, end)
        if matched {
          return value
        }
      }
      continue
    }
    i = i + 1
  }
  None
}

///|
fn inline_table_path(body : String) -> String? {
  inline_table_string_field(body, "path")
}

///|
fn pyproject_requirement_name(text : String) -> String {
  let n = text.length()
  let mut i = 0
  while i < n {
    let code = text.at(i).to_int()
    let ok = (code >= 48 && code <= 57) ||
      (code >= 65 && code <= 90) ||
      (code >= 97 && code <= 122) ||
      code == 45 ||
      code == 46 ||
      code == 95
    if ok {
      i = i + 1
    } else {
      break
    }
  }
  text[:i].trim().to_owned()
}

///|
fn requirement_url_token(text : String) -> String {
  let n = text.length()
  let mut i = 0
  while i < n {
    let code = text.at(i).to_int()
    if code <= 32 || code == 59 {
      break
    }
    i = i + 1
  }
  text[:i].trim().to_owned()
}

///|
fn pyproject_requirement_ref(raw : String) -> DepRef? {
  let s = raw.trim().to_owned()
  if s.length() == 0 {
    return None
  }
  if s.has_prefix("./") ||
    s.has_prefix("../") ||
    s.has_prefix(".\\") ||
    s.has_prefix("..\\") {
    let path = requirement_url_token(s)
    if is_relative_local_path(path) {
      return Some(ByRelative(path))
    }
    return None
  }
  let at = find_char(s, '@')
  if at > 0 {
    let left = s[:at].trim().to_owned()
    let right = s[at + 1:].trim().to_owned()
    let name = pyproject_requirement_name(left)
    if right.length() == 0 {
      if name.length() > 0 {
        return Some(ByName(name))
      }
      return None
    }
    let lowered = right.to_lower()
    if lowered.has_prefix("file://") {
      return None
    }
    if lowered.has_prefix("file:") {
      let path = requirement_url_token(right[5:].to_owned())
      if is_relative_local_path(path) {
        return Some(ByRelative(path))
      }
      return None
    }
    if name.length() > 0 {
      Some(ByName(name))
    } else {
      None
    }
  } else {
    let name = pyproject_requirement_name(s)
    if name.length() > 0 {
      Some(ByName(name))
    } else {
      None
    }
  }
}

///|
fn pyproject_array_items_refs(
  refs : Array[DepRef],
  items : Array[String],
) -> String? {
  let mut problem : String? = None
  for item in items {
    let s = item.trim().to_owned()
    if s.length() == 0 {
      continue
    }
    let first = s.at(0).to_int()
    if first == 34 || first == 39 {
      match toml_quoted_string(s) {
        Some(value) =>
          match pyproject_requirement_ref(value) {
            Some(reference) => push_unique_dep_ref(refs, reference)
            None => ()
          }
        None =>
          problem = first_problem(
            problem, "malformed dependency string in array",
          )
      }
    } else if first == 123 {
      match inline_table_path(s) {
        Some(path) =>
          if is_relative_local_path(path) {
            push_unique_dep_ref(refs, ByRelative(path))
          }
        None => ()
      }
    } else {
      problem = first_problem(problem, "malformed dependency entry in array")
    }
  }
  problem
}

///|
fn parse_pyproject_dependencies(text : String) -> DepParse {
  let refs : Array[DepRef] = []
  let mut problem : String? = None
  let lines : Array[String] = []
  for raw in text.split("\n") {
    lines.push(raw.to_owned())
  }
  let mut section = ""
  let mut i = 0
  while i < lines.length() {
    let stripped = strip_toml_comment(lines[i])
    let trimmed = stripped.trim().to_owned()
    if trimmed.length() == 0 {
      i = i + 1
      continue
    }
    if trimmed.has_prefix("[") && trimmed.has_suffix("]") {
      section = trimmed[1:trimmed.length() - 1].trim().to_owned()
      i = i + 1
      continue
    }
    if section == "project" || section == "project.optional-dependencies" {
      match toml_assignment(trimmed) {
        Some((key, value)) => {
          let is_dependency = if section == "project" {
            key == "dependencies"
          } else {
            true
          }
          if is_dependency {
            if value.has_prefix("[") {
              let (raw, next_index, malformed) = collect_toml_balanced_value(
                lines, i, value, 91, 93, "unterminated dependencies array",
              )
              match malformed {
                Some(reason) => problem = first_problem(problem, reason)
                None =>
                  match parse_toml_array_items(raw) {
                    (_, Some(reason)) =>
                      problem = first_problem(problem, reason)
                    (items, None) =>
                      match pyproject_array_items_refs(refs, items) {
                        Some(reason) => problem = first_problem(problem, reason)
                        None => ()
                      }
                  }
              }
              i = next_index + 1
              continue
            } else if value.length() == 0 {
              problem = first_problem(problem, "dependencies value is missing")
            } else {
              problem = first_problem(
                problem, "dependencies must be a TOML array",
              )
            }
          }
        }
        None => ()
      }
    } else if section == "tool.poetry.dependencies" {
      match toml_assignment(trimmed) {
        Some((raw_key, value)) => {
          let key = toml_key_name(raw_key)
          if key.length() > 0 && key != "python" {
            if value.has_prefix("{") {
              let (raw, next_index, malformed) = collect_toml_balanced_value(
                lines, i, value, 123, 125, "unterminated poetry dependency table",
              )
              match malformed {
                Some(reason) => problem = first_problem(problem, reason)
                None =>
                  match inline_table_path(raw) {
                    Some(path) =>
                      if is_relative_local_path(path) {
                        push_unique_dep_ref(refs, ByRelative(path))
                      }
                    None => push_unique_dep_ref(refs, ByName(key))
                  }
              }
              i = next_index + 1
              continue
            } else if value.length() == 0 {
              problem = first_problem(
                problem, "poetry dependency value is missing",
              )
            } else {
              let first = value.at(0).to_int()
              if first == 34 || first == 39 {
                match toml_quoted_string(value) {
                  Some(_) => push_unique_dep_ref(refs, ByName(key))
                  None =>
                    problem = first_problem(
                      problem, "unterminated string in poetry dependency value",
                    )
                }
              } else {
                push_unique_dep_ref(refs, ByName(key))
              }
            }
          }
        }
        None =>
          problem = first_problem(problem, "malformed poetry dependency entry")
      }
    }
    i = i + 1
  }
  DepParse::{ refs, externals: 0, malformed: problem, }
}

///|
fn parse_maven_dependencies(text : String) -> DepParse {
  let refs : Array[DepRef] = []
  let mut externals : Int32 = 0
  let open_module = "<module>"
  let close_module = "</module>"
  for line in text.split("\n") {
    let trimmed = line.trim().to_owned()
    if trimmed.contains(open_module) {
      let start = find_substring(trimmed, open_module) + open_module.length()
      let end = find_substring(trimmed, close_module)
      if end > start {
        refs.push(ByRelative(trimmed[start:end].trim().to_owned()))
      }
    }
    if trimmed.contains("<dependency>") {
      externals = externals + 1
    }
  }
  DepParse::{ refs, externals, malformed: None, }
}

///|
fn parse_csproj_dependencies(text : String) -> DepParse {
  let refs : Array[DepRef] = []
  for line in text.split("\n") {
    let trimmed = line.trim().to_owned()
    if trimmed.contains("ProjectReference") && trimmed.contains("Include") {
      match quoted_after(trimmed, "Include") {
        Some(path) => refs.push(ByRelative(path))
        None => ()
      }
    }
  }
  DepParse::{ refs, externals: 0, malformed: None, }
}

///|
fn parse_gemfile_dependencies(text : String) -> DepParse {
  let refs : Array[DepRef] = []
  let mut externals : Int32 = 0
  for line in text.split("\n") {
    let trimmed = line.trim().to_owned()
    if trimmed.has_prefix("gem ") {
      let name = match first_quoted(trimmed) {
        Some(value) => value
        None => ""
      }
      if trimmed.contains("path:") {
        match quoted_after(trimmed, "path:") {
          Some(path) => refs.push(ByRelative(path))
          None => externals = externals + 1
        }
      } else if trimmed.contains("git:") || trimmed.contains("github:") {
        externals = externals + 1
      } else if name.length() > 0 {
        refs.push(ByName(name))
      }
    }
  }
  DepParse::{ refs, externals, malformed: None, }
}

///|
fn mix_dependency_name(line : String) -> String? {
  let colon = find_char(line, ':')
  if colon < 0 {
    return None
  }
  let n = line.length()
  let mut end = colon + 1
  while end < n &&
        line.at(end).to_int() != ','.to_int() &&
        line.at(end).to_int() != '}'.to_int() {
    end = end + 1
  }
  let name = line[colon + 1:end].trim().to_owned()
  if name.length() == 0 {
    None
  } else {
    Some(name)
  }
}

///|
fn parse_mix_dependencies(text : String) -> DepParse {
  let refs : Array[DepRef] = []
  let mut externals : Int32 = 0
  for line in text.split("\n") {
    let trimmed = line.trim().to_owned()
    if trimmed.contains("path:") {
      match quoted_after(trimmed, "path:") {
        Some(path) => refs.push(ByRelative(path))
        None => ()
      }
    } else if trimmed.has_prefix("{:") {
      match mix_dependency_name(trimmed) {
        Some(name) => refs.push(ByName(name))
        None => externals = externals + 1
      }
    }
  }
  DepParse::{ refs, externals, malformed: None, }
}

///|
priv enum MoonPkgToken {
  MoonWord(String)
  MoonString(String)
  MoonLBrace
  MoonRBrace
  MoonAt
  MoonComma
}

///|
fn first_problem(current : String?, reason : String) -> String? {
  match current {
    Some(_) => current
    None => Some(reason)
  }
}

///|
fn moon_token_is_word(token : MoonPkgToken) -> Bool {
  match token {
    MoonWord(_) => true
    _ => false
  }
}

///|
fn tokenize_moon_pkg(text : String) -> (Array[MoonPkgToken], String?) {
  let tokens : Array[MoonPkgToken] = []
  let n = text.length()
  let mut i = 0
  let mut problem : String? = None
  while i < n {
    let c = text.at(i).to_int()
    if c == 32 || c == 9 || c == 10 || c == 13 {
      i = i + 1
      continue
    }
    if c == 47 && i + 1 < n {
      let next = text.at(i + 1).to_int()
      if next == 47 {
        i = i + 2
        while i < n && text.at(i).to_int() != 10 {
          i = i + 1
        }
        continue
      }
      if next == 42 {
        i = i + 2
        let mut closed = false
        while i + 1 < n {
          if text.at(i).to_int() == 42 && text.at(i + 1).to_int() == 47 {
            i = i + 2
            closed = true
            break
          }
          i = i + 1
        }
        if !closed {
          problem = first_problem(problem, "unterminated block comment")
          i = n
        }
        continue
      }
    }
    if c == 34 {
      i = i + 1
      let start = i
      let mut closed = false
      while i < n {
        let ch = text.at(i).to_int()
        if ch == 92 {
          i = i + 2
          continue
        }
        if ch == 34 {
          closed = true
          break
        }
        if ch == 10 {
          break
        }
        i = i + 1
      }
      if !closed {
        problem = first_problem(problem, "unterminated string literal")
        i = n
      } else {
        tokens.push(MoonString(text[start:i].to_owned()))
        i = i + 1
      }
      continue
    }
    if c == 123 {
      tokens.push(MoonLBrace)
      i = i + 1
      continue
    }
    if c == 125 {
      tokens.push(MoonRBrace)
      i = i + 1
      continue
    }
    if c == 64 {
      tokens.push(MoonAt)
      i = i + 1
      continue
    }
    if c == 44 {
      tokens.push(MoonComma)
      i = i + 1
      continue
    }
    let start = i
    while i < n {
      let ch = text.at(i).to_int()
      if ch == 32 ||
        ch == 9 ||
        ch == 10 ||
        ch == 13 ||
        ch == 123 ||
        ch == 125 ||
        ch == 64 ||
        ch == 44 ||
        ch == 34 {
        break
      }
      if ch == 47 && i + 1 < n {
        let next = text.at(i + 1).to_int()
        if next == 47 || next == 42 {
          break
        }
      }
      i = i + 1
    }
    if i == start {
      i = i + 1
    } else {
      tokens.push(MoonWord(text[start:i].to_owned()))
    }
  }
  (tokens, problem)
}

///|
fn parse_moon_pkg_imports(text : String) -> DepParse {
  let (tokens, token_problem) = tokenize_moon_pkg(text)
  let refs : Array[DepRef] = []
  let mut problem = token_problem
  let n = tokens.length()
  let mut i = 0
  while i < n {
    match tokens[i] {
      MoonWord(word) =>
        if word == "import" {
          i = i + 1
          if i >= n {
            problem = first_problem(problem, "import block is missing `{`")
          } else {
            match tokens[i] {
              MoonLBrace => {
                i = i + 1
                let paths : Array[String] = []
                let mut closed = false
                while i < n {
                  match tokens[i] {
                    MoonRBrace => {
                      closed = true
                      i = i + 1
                      break
                    }
                    MoonComma => i = i + 1
                    MoonString(path) => {
                      paths.push(path)
                      i = i + 1
                      if i < n {
                        match tokens[i] {
                          MoonAt =>
                            if i + 1 < n && moon_token_is_word(tokens[i + 1]) {
                              i = i + 2
                            } else {
                              problem = first_problem(
                                problem, "import alias is missing a name",
                              )
                              i = i + 1
                            }
                          MoonComma => ()
                          MoonRBrace => ()
                          _ => {
                            problem = first_problem(
                              problem, "unexpected token after import path",
                            )
                            i = i + 1
                          }
                        }
                      }
                    }
                    _ => {
                      problem = first_problem(
                        problem, "unexpected token in import block",
                      )
                      i = i + 1
                    }
                  }
                }
                if !closed {
                  problem = first_problem(problem, "unterminated import block")
                } else {
                  let mut conditional = false
                  if i < n {
                    match tokens[i] {
                      MoonWord(after) =>
                        if after == "for" {
                          conditional = true
                          i = i + 1
                          if i < n {
                            match tokens[i] {
                              MoonString(_) => i = i + 1
                              _ =>
                                problem = first_problem(
                                  problem, "conditional import is missing its target",
                                )
                            }
                          } else {
                            problem = first_problem(
                              problem, "conditional import is missing its target",
                            )
                          }
                        }
                      _ => ()
                    }
                  }
                  if !conditional {
                    for path in paths {
                      if path.length() > 0 {
                        refs.push(MoonImport(path))
                      } else {
                        problem = first_problem(
                          problem, "import path must not be empty",
                        )
                      }
                    }
                  }
                }
              }
              _ => {
                problem = first_problem(
                  problem, "import must be followed by `{`",
                )
                i = i + 1
              }
            }
          }
        } else {
          i = i + 1
        }
      _ => i = i + 1
    }
  }
  DepParse::{ refs, externals: 0, malformed: problem, }
}

///|
fn strip_moon_mod_version(raw : String) -> String {
  let at = find_char(raw, '@')
  if at >= 0 {
    raw[:at].trim().to_owned()
  } else {
    raw.trim().to_owned()
  }
}

///|
fn parse_moon_mod_dependencies(text : String) -> DepParse {
  let parsed = parse_moon_pkg_imports(text)
  let refs : Array[DepRef] = []
  let mut problem = parsed.malformed
  for reference in parsed.refs {
    match reference {
      MoonImport(raw) => {
        let name = strip_moon_mod_version(raw)
        if name.length() == 0 {
          problem = first_problem(
            problem, "import module name must not be empty",
          )
        } else {
          push_unique_dep_ref(refs, MoonImport(name))
        }
      }
      _ => ()
    }
  }
  DepParse::{ refs, externals: parsed.externals, malformed: problem, }
}

///|
priv enum GradleToken {
  GradleWord(String)
  GradleString(String)
  GradleLParen
  GradleRParen
  GradleComma
}

///|
fn gradle_is_space_code(code : Int32) -> Bool {
  code == 32 || code == 9 || code == 10 || code == 13
}

///|
fn gradle_is_symbol_code(code : Int32) -> Bool {
  code == 40 ||
  code == 41 ||
  code == 123 ||
  code == 125 ||
  code == 46 ||
  code == 58 ||
  code == 61 ||
  code == 44 ||
  code == 59 ||
  code == 91 ||
  code == 93 ||
  code == 34 ||
  code == 39 ||
  code == 47
}

///|
fn tokenize_gradle(text : String) -> Array[GradleToken] {
  let tokens : Array[GradleToken] = []
  let n = text.length()
  let mut i = 0
  while i < n {
    let code = text.at(i).to_int()
    if gradle_is_space_code(code) {
      i = i + 1
      continue
    }
    if code == 47 && i + 1 < n {
      let next = text.at(i + 1).to_int()
      if next == 47 {
        i = i + 2
        while i < n && text.at(i).to_int() != 10 {
          i = i + 1
        }
        continue
      }
      if next == 42 {
        i = i + 2
        while i + 1 < n &&
              !(text.at(i).to_int() == 42 && text.at(i + 1).to_int() == 47) {
          i = i + 1
        }
        if i + 1 < n {
          i = i + 2
        } else {
          i = n
        }
        continue
      }
    }
    if code == 34 || code == 39 {
      let quote = code
      let start = i + 1
      let mut j = start
      let mut closed = false
      while j < n {
        let cj = text.at(j).to_int()
        if cj == 10 || cj == 13 {
          break
        }
        if cj == 92 {
          j = j + 2
          continue
        }
        if cj == quote {
          closed = true
          break
        }
        j = j + 1
      }
      if closed {
        tokens.push(GradleString(text[start:j].to_owned()))
        i = j + 1
      } else {
        i = j + 1
      }
      continue
    }
    if code == 40 {
      tokens.push(GradleLParen)
      i = i + 1
      continue
    }
    if code == 41 {
      tokens.push(GradleRParen)
      i = i + 1
      continue
    }
    if code == 44 {
      tokens.push(GradleComma)
      i = i + 1
      continue
    }
    if gradle_is_symbol_code(code) {
      i = i + 1
      continue
    }
    let start = i
    while i < n {
      let ci = text.at(i).to_int()
      if gradle_is_space_code(ci) || gradle_is_symbol_code(ci) {
        break
      }
      i = i + 1
    }
    if i == start {
      i = i + 1
    } else {
      tokens.push(GradleWord(text[start:i].to_owned()))
    }
  }
  tokens
}

///|
fn gradle_valid_segment(seg : String) -> Bool {
  if seg.length() == 0 || seg == "." || seg == ".." {
    return false
  }
  for c in seg {
    let code = c.to_int()
    let ok = (code >= 48 && code <= 57) ||
      (code >= 65 && code <= 90) ||
      (code >= 97 && code <= 122) ||
      code == 45 ||
      code == 46 ||
      code == 95
    if !ok {
      return false
    }
  }
  true
}

///|
fn gradle_normalize_spec(raw : String) -> String? {
  let s = raw.trim().to_owned()
  if s.length() == 0 || s.contains("/") || s.contains("\\") {
    return None
  }
  let parts : Array[String] = []
  let mut seg = ""
  for c in s {
    if c == ':' {
      if seg.length() > 0 {
        parts.push(seg)
        seg = ""
      }
    } else {
      seg = seg + c.to_string()
    }
  }
  if seg.length() > 0 {
    parts.push(seg)
  }
  if parts.length() == 0 {
    return None
  }
  let mut out = ""
  for part in parts {
    if !gradle_valid_segment(part) {
      return None
    }
    out = out + ":" + part
  }
  Some(out)
}

///|
fn gradle_module_dir(spec : String) -> String {
  let mut out = ""
  let mut first = true
  for raw in spec.split(":") {
    let seg = raw.to_owned()
    if seg.length() == 0 {
      continue
    }
    if !first {
      out = out + "/"
    }
    out = out + seg
    first = false
  }
  out
}

///|
priv struct GradleSettings {
  includes : Array[String]
  uncertain : Bool
}

///|
fn parse_gradle_settings(text : String) -> GradleSettings {
  let tokens = tokenize_gradle(text)
  let includes : Array[String] = []
  let mut uncertain = false
  let n = tokens.length()
  let mut i = 0
  while i < n {
    match tokens[i] {
      GradleWord(word) =>
        if word == "projectDir" {
          uncertain = true
          i = i + 1
        } else if word == "include" {
          i = i + 1
          if i < n {
            match tokens[i] {
              GradleLParen => {
                i = i + 1
                while i < n {
                  match tokens[i] {
                    GradleRParen => {
                      i = i + 1
                      break
                    }
                    GradleString(s) => {
                      match gradle_normalize_spec(s) {
                        Some(spec) =>
                          if !contains_string(includes, spec) {
                            includes.push(spec)
                          }
                        None => ()
                      }
                      i = i + 1
                    }
                    _ => i = i + 1
                  }
                }
              }
              GradleString(_) => {
                let mut expecting = true
                while i < n {
                  match tokens[i] {
                    GradleString(s) =>
                      if expecting {
                        match gradle_normalize_spec(s) {
                          Some(spec) =>
                            if !contains_string(includes, spec) {
                              includes.push(spec)
                            }
                          None => ()
                        }
                        expecting = false
                        i = i + 1
                      } else {
                        break
                      }
                    GradleComma =>
                      if expecting {
                        break
                      } else {
                        expecting = true
                        i = i + 1
                      }
                    _ => break
                  }
                }
              }
              _ => i = i + 1
            }
          }
        } else {
          i = i + 1
        }
      _ => i = i + 1
    }
  }
  GradleSettings::{ includes, uncertain, }
}

///|
fn parse_gradle_project_refs(text : String) -> Array[String] {
  let tokens = tokenize_gradle(text)
  let specs : Array[String] = []
  let n = tokens.length()
  let mut i = 0
  while i < n {
    match tokens[i] {
      GradleWord(word) =>
        if word == "project" {
          let has_paren = if i + 1 < n {
            match tokens[i + 1] {
              GradleLParen => true
              _ => false
            }
          } else {
            false
          }
          if has_paren {
            let mut depth = 0
            let mut j = i + 1
            let mut found : String? = None
            let mut finished = false
            while j < n && !finished {
              match tokens[j] {
                GradleLParen => {
                  depth = depth + 1
                  j = j + 1
                }
                GradleRParen => {
                  depth = depth - 1
                  j = j + 1
                  if depth == 0 {
                    finished = true
                  }
                }
                GradleString(s) => {
                  let already = match found {
                    Some(_) => true
                    None => false
                  }
                  if !already && s.has_prefix(":") {
                    found = Some(s)
                  }
                  j = j + 1
                }
                _ => j = j + 1
              }
            }
            match found {
              Some(raw) =>
                match gradle_normalize_spec(raw) {
                  Some(spec) =>
                    if !contains_string(specs, spec) {
                      specs.push(spec)
                    }
                  None => ()
                }
              None => ()
            }
            i = j
          } else {
            i = i + 1
          }
        } else {
          i = i + 1
        }
      _ => i = i + 1
    }
  }
  specs
}

///|
fn parse_gradle_dependencies(
  text : String,
  settings_root : String,
  settings_text : String?,
) -> DepParse {
  let specs = parse_gradle_project_refs(text)
  let refs : Array[DepRef] = []
  if specs.length() > 0 {
    match settings_text {
      Some(settings) => {
        let info = parse_gradle_settings(settings)
        if !info.uncertain {
          for spec in specs {
            if contains_string(info.includes, spec) {
              let dir = gradle_module_dir(spec)
              if dir.length() > 0 {
                let target = if settings_root.length() == 0 {
                  dir
                } else {
                  settings_root + "/" + dir
                }
                push_unique_dep_ref(refs, ByRepoPath(target))
              }
            }
          }
        }
      }
      None =>
        for spec in specs {
          let dir = gradle_module_dir(spec)
          if dir.length() > 0 {
            push_unique_dep_ref(refs, ByRepoPath(dir))
          }
        }
    }
  }
  DepParse::{ refs, externals: 0, malformed: None, }
}

///|
fn gradle_settings_for(
  root : String,
  texts : ArrayView[ManifestText],
) -> (String, String?) {
  let current = split_path(root)
  let names : Array[String] = ["settings.gradle", "settings.gradle.kts"]
  let mut found_root = ""
  let mut found : String? = None
  let mut running = true
  while running {
    let dir = join_path(current)
    let mut combined : String? = None
    for name in names {
      let path = if dir.length() == 0 { name } else { dir + "/" + name }
      match find_manifest_text(texts, path) {
        Some(content) =>
          combined = match combined {
            None => Some(content)
            Some(existing) => Some(existing + "\n" + content)
          }
        None => ()
      }
    }
    match combined {
      Some(content) => {
        found_root = dir
        found = Some(content)
        running = false
      }
      None =>
        if current.length() == 0 {
          running = false
        } else {
          current.pop() |> ignore
        }
    }
  }
  (found_root, found)
}

///|
fn parse_candidate_dependencies(
  candidate : Candidate,
  text : String,
  texts : ArrayView[ManifestText],
) -> DepParse {
  match candidate.kind {
    Gradle => {
      let (settings_root, settings_text) = gradle_settings_for(
        candidate.root,
        texts,
      )
      parse_gradle_dependencies(text, settings_root, settings_text)
    }
    _ => parse_dependencies(candidate.kind, text)
  }
}

///|
fn parse_dependencies(kind : ManifestKind, text : String) -> DepParse {
  match kind {
    Npm => parse_json_dependencies(text, NpmDialect)
    Cargo => parse_cargo_dependencies(text)
    GoMod => parse_go_dependencies(text)
    Pyproject => parse_pyproject_dependencies(text)
    Maven => parse_maven_dependencies(text)
    Gradle => parse_gradle_dependencies(text, "", None)
    Csproj => parse_csproj_dependencies(text)
    MoonMod => parse_moon_mod_dependencies(text)
    MoonPkg => parse_moon_pkg_imports(text)
    Composer => {
      let parsed = parse_json_dependencies(text, ComposerDialect)
      let refs = parsed.refs
      for line in text.split("\n") {
        let trimmed = line.trim().to_owned()
        if trimmed.contains("\"url\"") {
          match quoted_after(trimmed, "\"url\"") {
            Some(url) =>
              if url.has_prefix(".") || url.has_prefix("/") {
                refs.push(ByRelative(url))
              }
            None => ()
          }
        }
      }
      DepParse::{ refs, externals: parsed.externals, malformed: None, }
    }
    Gemfile => parse_gemfile_dependencies(text)
    Mix => parse_mix_dependencies(text)
  }
}

///|
fn toml_section_value(text : String, header : String, key : String) -> String? {
  let mut section = ""
  for line in text.split("\n") {
    let trimmed = line.trim().to_owned()
    if trimmed.length() == 0 || trimmed.has_prefix("#") {
      continue
    }
    if trimmed.has_prefix("[") && trimmed.has_suffix("]") {
      section = trimmed
      continue
    }
    if section == header && trimmed.has_prefix(key) {
      if trimmed[key.length():].trim().to_owned().has_prefix("=") {
        match first_quoted(trimmed) {
          Some(value) => return Some(value)
          None => ()
        }
      }
    }
  }
  None
}

///|
fn toml_flat_value(text : String, key : String) -> String? {
  for line in text.split("\n") {
    let trimmed = line.trim().to_owned()
    if trimmed.length() == 0 || trimmed.has_prefix("#") {
      continue
    }
    if trimmed.has_prefix(key) {
      if trimmed[key.length():].trim().to_owned().has_prefix("=") {
        match first_quoted(trimmed) {
          Some(value) => return Some(value)
          None => ()
        }
      }
    }
  }
  None
}

///|
fn go_module_name(text : String) -> String? {
  for line in text.split("\n") {
    let trimmed = line.trim().to_owned()
    if trimmed.has_prefix("module ") {
      let name = first_token(trimmed[7:].trim().to_owned())
      if name.length() > 0 {
        return Some(name)
      }
    }
  }
  None
}

///|
fn manifest_name(kind : ManifestKind, text : String) -> String? {
  match kind {
    Npm => json_string_field(text, "name")
    Cargo => toml_section_value(text, "[package]", "name")
    GoMod => go_module_name(text)
    Pyproject =>
      match toml_section_value(text, "[project]", "name") {
        Some(value) => Some(value)
        None => toml_section_value(text, "[tool.poetry]", "name")
      }
    MoonMod => toml_flat_value(text, "name")
    MoonPkg => None
    Composer => json_string_field(text, "name")
    Maven => None
    Gradle => None
    Csproj => None
    Gemfile => None
    Mix => None
  }
}

///|
fn find_manifest_text(
  texts : ArrayView[ManifestText],
  path : String,
) -> String? {
  for manifest in texts {
    if manifest.path.to_string() == path {
      return Some(manifest.text)
    }
  }
  None
}

///|
fn has_name(names : Array[NameEntry], name : String) -> Bool {
  for entry in names {
    if entry.name == name {
      return true
    }
  }
  false
}

///|
fn find_name(names : Array[NameEntry], name : String) -> String? {
  for entry in names {
    if entry.name == name {
      return Some(entry.root)
    }
  }
  None
}

///|
fn build_name_map(
  candidates : Array[Candidate],
  nodes : Array[PackageNode],
  texts : ArrayView[ManifestText],
  modules : Array[MoonModule],
) -> Array[NameEntry] {
  let names : Array[NameEntry] = []
  let mut i = 0
  while i < candidates.length() && i < nodes.length() {
    let candidate = candidates[i]
    let node = nodes[i]
    let resolved_name = match candidate.kind {
      MoonPkg =>
        match nearest_moon_module(candidate.root, modules) {
          Some(moon_mod) =>
            Some(moon_package_identity(candidate.root, moon_mod))
          None => None
        }
      MoonMod =>
        match node.module_id() {
          Some(id) => Some(id)
          None => None
        }
      _ =>
        match find_manifest_text(texts, candidate.manifest_path) {
          Some(text) => manifest_name(candidate.kind, text)
          None => None
        }
    }
    match resolved_name {
      Some(name) =>
        if name.length() > 0 && !has_name(names, name) {
          names.push(NameEntry::{ name, root: candidate.root, })
        }
      None => ()
    }
    i = i + 1
  }
  names
}

///|
fn match_package(candidate : String, roots : Array[String]) -> String? {
  let mut best : String? = None
  for root in roots {
    let hit = if root.length() == 0 {
      candidate.length() == 0
    } else {
      candidate == root || candidate.has_prefix(root + "/")
    }
    if hit {
      match best {
        None => best = Some(root)
        Some(current) =>
          if root.length() > current.length() {
            best = Some(root)
          }
      }
    }
  }
  best
}

///|
fn resolve_dep(
  from_root : String,
  reference : DepRef,
  roots : Array[String],
  names : Array[NameEntry],
  modules : Array[MoonModule],
  warnings : Array[GraphWarning],
) -> DepOutcome {
  match reference {
    ByName(name) =>
      match find_name(names, name) {
        Some(root) => if root == from_root { SelfRef } else { Target(root) }
        None => External
      }
    MoonImport(name) =>
      match find_name(names, name) {
        Some(root) => if root == from_root { SelfRef } else { Target(root) }
        None =>
          if is_snapshot_module_path(name, modules) {
            warnings.push(UnresolvedDependency(from_root, name))
            Unresolved
          } else {
            External
          }
      }
    ByRelative(spec) =>
      match resolve_relative(split_path(from_root), spec) {
        Some(candidate) =>
          match match_package(candidate, roots) {
            Some(root) => if root == from_root { SelfRef } else { Target(root) }
            None => {
              warnings.push(UnresolvedDependency(from_root, spec))
              Unresolved
            }
          }
        None => {
          warnings.push(UnresolvedDependency(from_root, spec))
          Unresolved
        }
      }
    ByRepoPath(path) =>
      match match_package(path, roots) {
        Some(root) => if root == from_root { SelfRef } else { Target(root) }
        None => Unresolved
      }
  }
}

///|
fn push_edge(
  edges : Array[DependencyEdge],
  from : PackagePath,
  to : PackagePath,
) -> Unit {
  for edge in edges {
    if edge.from == from && edge.to == to {
      return
    }
  }
  edges.push(DependencyEdge::{ from, to, })
}

///|
fn build_edges(
  candidates : Array[Candidate],
  nodes : Array[PackageNode],
  texts : ArrayView[ManifestText],
  roots : Array[String],
  names : Array[NameEntry],
  modules : Array[MoonModule],
  warnings : Array[GraphWarning],
) -> Array[DependencyEdge] {
  let edges : Array[DependencyEdge] = []
  let mut i = 0
  while i < candidates.length() && i < nodes.length() {
    let candidate = candidates[i]
    let node = nodes[i]
    match find_manifest_text(texts, candidate.manifest_path) {
      Some(text) => {
        let parsed = parse_candidate_dependencies(candidate, text, texts)
        match parsed.malformed {
          Some(reason) =>
            warnings.push(MalformedManifest(candidate.manifest_path, reason))
          None => ()
        }
        let mut external = parsed.externals
        for reference in parsed.refs {
          match
            resolve_dep(
              candidate.root,
              reference,
              roots,
              names,
              modules,
              warnings,
            ) {
            Target(target) =>
              push_edge(edges, node.root, package_path_unchecked(target))
            SelfRef => ()
            External => external = external + 1
            Unresolved => ()
          }
        }
        if external > 0 {
          warnings.push(ExternalDependencies(candidate.root, external))
        }
      }
      None => warnings.push(MissingManifestText(candidate.manifest_path))
    }
    i = i + 1
  }
  edges.sort_by(fn(a, b) {
    let order = a.from.compare(b.from)
    if order != 0 {
      order
    } else {
      a.to.compare(b.to)
    }
  })
  edges
}
