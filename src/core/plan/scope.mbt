///|
#derive(Eq, Debug)
pub struct ScopeResult {
  included : Array[@graph.PackagePath]
  excluded : Array[@graph.PackagePath]
}

///|
pub fn ScopeResult::included(
  self : ScopeResult,
) -> ArrayView[@graph.PackagePath] {
  self.included.clamped_view()
}

///|
pub fn ScopeResult::excluded(
  self : ScopeResult,
) -> ArrayView[@graph.PackagePath] {
  self.excluded.clamped_view()
}

///|
fn pattern_matches(pattern : String, root : @graph.PackagePath) -> Bool {
  if scope_pattern_has_glob(pattern) {
    matches_package_glob(pattern, root.to_string())
  } else {
    match @graph.PackagePath::parse(pattern) {
      Ok(p) => p == root
      Err(_) => false
    }
  }
}

///|
fn any_pattern_matches(
  patterns : Array[String],
  root : @graph.PackagePath,
) -> Bool {
  for pattern in patterns {
    if pattern_matches(pattern, root) {
      return true
    }
  }
  false
}

///|
pub fn apply_scope(
  graph : @graph.PackageGraph,
  scope : ScopePolicy,
) -> ScopeResult {
  let all : Array[@graph.PackagePath] = []
  for node in graph.nodes() {
    all.push(node.root())
  }
  let included : Array[@graph.PackagePath] = []
  let excluded : Array[@graph.PackagePath] = []
  match scope {
    Auto =>
      for root in all {
        included.push(root)
      }
    IncludeList(names) =>
      for root in all {
        if any_pattern_matches(names, root) {
          included.push(root)
        } else {
          excluded.push(root)
        }
      }
    ExcludeList(names) =>
      for root in all {
        if any_pattern_matches(names, root) {
          excluded.push(root)
        } else {
          included.push(root)
        }
      }
    Filtered(base, includes, excludes) =>
      for root in all {
        let in_base = if base.length() == 0 {
          true
        } else {
          any_pattern_matches(base, root)
        }
        let keep = (in_base || any_pattern_matches(includes, root)) &&
          !any_pattern_matches(excludes, root)
        if keep {
          included.push(root)
        } else {
          excluded.push(root)
        }
      }
  }
  ScopeResult::{ included, excluded, }
}
