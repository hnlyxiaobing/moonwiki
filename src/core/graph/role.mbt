// L1-7 path/package role classification.
//
// Roles partition repository paths so the planner and evidence builder can
// distinguish product code from tests, fixtures, generated output, archives,
// tooling, config and docs:
//   * only `product` packages produce module pages;
//   * `test` files may be cited as evidence but are never page topics;
//   * `fixture` files are neither page topics nor evidence.

///|
/// Repository path role.
#derive(Eq, Debug)
pub(all) enum Role {
  Product
  Test
  Fixture
  Generated
  Archive
  Tooling
  Config
  Doc
}

///|
/// Stable lowercase role label (`product`, `test`, `fixture`, `generated`,
/// `archive`, `tooling`, `config`, `doc`).
pub fn Role::label(self : Role) -> String {
  match self {
    Product => "product"
    Test => "test"
    Fixture => "fixture"
    Generated => "generated"
    Archive => "archive"
    Tooling => "tooling"
    Config => "config"
    Doc => "doc"
  }
}

///|
/// Whether a role may be a page topic (only product code).
pub fn Role::is_page_topic(self : Role) -> Bool {
  self is Product
}

///|
/// Whether a role may be handed to the model as evidence. Tests are allowed
/// (tests document behavior); fixtures, generated output and archives are not.
pub fn Role::is_evidence(self : Role) -> Bool {
  match self {
    Fixture | Generated | Archive => false
    _ => true
  }
}

///|
/// Classify a repository-relative file path.
pub fn classify_path_role(path : String) -> Role {
  let segments = role_segments(path)
  let n = segments.length()
  if n == 0 {
    return Product
  }
  let file = _lower(segments[n - 1])
  let dirs = n - 1
  let mut has_doc_dir = false
  let mut has_tooling_dir = false
  let mut has_config_dir = false
  let mut i = 0
  while i < dirs {
    let seg = _lower(segments[i])
    if seg == "fixtures" ||
      seg == "fixture" ||
      seg == "testdata" ||
      seg == "__fixtures__" ||
      seg == "snapshots" ||
      seg == "__snapshots__" {
      return Fixture
    }
    if seg == "tests" || seg == "test" || seg == "__tests__" || seg == "testing" {
      return Test
    }
    if seg == "generated" ||
      seg == "gen" ||
      seg == "__generated__" ||
      seg == "node_modules" ||
      seg == "vendor" ||
      seg == "dist" ||
      seg == "build" ||
      seg == "target" ||
      seg == "out" ||
      seg == "_build" {
      return Generated
    }
    if seg == "archive" ||
      seg == "archived" ||
      seg == "deprecated" ||
      seg == "legacy" {
      return Archive
    }
    if seg == "archive" || seg == "archives" {
      return Archive
    }
    if seg == ".dsh" || seg == ".trae" || seg == ".github" || seg == ".qoder" {
      return Tooling
    }
    if seg == "scripts" || seg == "tools" || seg == "benchmarks" {
      has_tooling_dir = true
    }
    if seg == "docs" {
      if i + 1 < dirs && _lower(segments[i + 1]) == "tasks" {
        return Archive
      }
      has_doc_dir = true
    }
    if seg == "config" || seg == "configs" || seg == ".config" {
      has_config_dir = true
    }
    i = i + 1
  }
  if has_config_dir {
    return Config
  }
  if has_tooling_dir {
    return Tooling
  }
  if has_doc_dir || is_doc_filename(file) {
    return Doc
  }
  if is_generated_filename(file) {
    return Generated
  }
  if is_test_filename(file) {
    return Test
  }
  if is_config_filename(file) {
    return Config
  }
  Product
}

///|
/// Classify a package root directory (empty string = repository root).
pub fn classify_package_role(root : String) -> Role {
  let segments = role_segments(root)
  let n = segments.length()
  let mut i = 0
  let mut has_doc_dir = false
  let mut has_tooling_dir = false
  let mut has_config_dir = false
  while i < n {
    let seg = _lower(segments[i])
    if seg == "fixtures" ||
      seg == "fixture" ||
      seg == "testdata" ||
      seg == "__fixtures__" {
      return Fixture
    }
    if seg == "tests" || seg == "test" || seg == "__tests__" || seg == "testing" {
      return Test
    }
    if seg == "generated" ||
      seg == "gen" ||
      seg == "__generated__" ||
      seg == "node_modules" ||
      seg == "vendor" ||
      seg == "dist" ||
      seg == "build" ||
      seg == "target" ||
      seg == "out" ||
      seg == "_build" {
      return Generated
    }
    if seg == "archive" ||
      seg == "archives" ||
      seg == "archived" ||
      seg == "deprecated" ||
      seg == "legacy" {
      return Archive
    }
    if seg == ".dsh" || seg == ".trae" || seg == ".github" || seg == ".qoder" {
      return Tooling
    }
    if seg == "scripts" || seg == "tools" || seg == "benchmarks" {
      has_tooling_dir = true
    }
    if seg == "docs" {
      if i + 1 < n && _lower(segments[i + 1]) == "tasks" {
        return Archive
      }
      has_doc_dir = true
    }
    if seg == "config" || seg == "configs" || seg == ".config" {
      has_config_dir = true
    }
    i = i + 1
  }
  if has_config_dir {
    Config
  } else if has_doc_dir {
    Doc
  } else if has_tooling_dir {
    Tooling
  } else {
    Product
  }
}

///|
fn _lower(text : String) -> String {
  let buf = StringBuilder()
  for c in text {
    let code = c.to_int()
    if code >= 65 && code <= 90 {
      buf.write_char((code + 32).unsafe_to_char())
    } else {
      buf.write_char(c)
    }
  }
  buf.to_string()
}

///|
fn role_segments(path : String) -> Array[String] {
  let out : Array[String] = []
  let normalized = path.replace_all(old="\\", new="/")
  for raw in normalized.split("/") {
    let seg = raw.trim().to_owned()
    if seg.length() > 0 && seg != "." {
      out.push(seg)
    }
  }
  out
}

///|
fn is_doc_filename(file : String) -> Bool {
  file.has_suffix(".md") ||
  file.has_suffix(".mdx") ||
  file.has_suffix(".rst") ||
  file.has_suffix(".adoc") ||
  file.has_suffix(".txt")
}

///|
fn is_generated_filename(file : String) -> Bool {
  file.has_suffix(".generated.mbti") ||
  file.has_suffix(".generated.mbt") ||
  file.has_suffix(".g.dart") ||
  file.contains(".generated.") ||
  file.contains("_generated.")
}

///|
fn is_test_filename(file : String) -> Bool {
  file.has_suffix("_test.mbt") ||
  file.has_suffix("_test.go") ||
  file.has_suffix("_test.rs") ||
  file.has_suffix("_test.py") ||
  file.has_suffix(".test.ts") ||
  file.has_suffix(".test.js") ||
  file.has_suffix(".spec.ts") ||
  file.has_suffix(".spec.js") ||
  file.has_prefix("test_")
}

///|
fn is_config_filename(file : String) -> Bool {
  file == "moon.mod" ||
  file == "moon.mod.json" ||
  file == "moon.pkg" ||
  file == "moon.pkg.json" ||
  file == "package.json" ||
  file == "Cargo.toml" ||
  file == "go.mod" ||
  file == "pyproject.toml" ||
  file == "Makefile" ||
  file == "Dockerfile" ||
  file.has_suffix(".toml") ||
  file.has_suffix(".yaml") ||
  file.has_suffix(".yml") ||
  file.has_suffix(".json") ||
  file.has_suffix(".ini") ||
  file.has_suffix(".cfg") ||
  file.has_suffix(".lock")
}

///|
/// Whether a file path is allowed into page evidence under role rules.
pub fn is_role_evidence_allowed(path : String) -> Bool {
  classify_path_role(path).is_evidence()
}

///|
/// Whether a package root can own a module page under role rules.
pub fn is_role_page_topic(root : String) -> Bool {
  classify_package_role(root).is_page_topic()
}
