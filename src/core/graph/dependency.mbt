///|
priv enum DepRef {
  ByName(String)
  ByRelative(String)
  MoonImport(String)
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
fn parse_pyproject_dependencies(text : String) -> DepParse {
  let refs : Array[DepRef] = []
  for line in text.split("\n") {
    let trimmed = line.trim().to_owned()
    if trimmed.length() == 0 || trimmed.has_prefix("#") {
      continue
    }
    if trimmed.contains("path") {
      let candidate = match quoted_after(trimmed, "path") {
        Some(value) => Some(value)
        None => first_quoted(trimmed)
      }
      match candidate {
        Some(value) =>
          if value.has_prefix(".") || value.has_prefix("/") {
            refs.push(ByRelative(value))
          }
        None => ()
      }
    }
  }
  DepParse::{ refs, externals: 0, malformed: None, }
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
fn parse_dependencies(kind : ManifestKind, text : String) -> DepParse {
  match kind {
    Npm => parse_json_dependencies(text, NpmDialect)
    Cargo => parse_cargo_dependencies(text)
    GoMod => parse_go_dependencies(text)
    Pyproject => parse_pyproject_dependencies(text)
    Maven => parse_maven_dependencies(text)
    Gradle => DepParse::{ refs: [], externals: 0, malformed: None, }
    Csproj => parse_csproj_dependencies(text)
    MoonMod => DepParse::{ refs: [], externals: 0, malformed: None, }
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
        let parsed = parse_dependencies(candidate.kind, text)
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
