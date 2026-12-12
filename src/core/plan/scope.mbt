///|
/// Result of applying a `ScopePolicy` to a package graph.
///
/// `included` carries every package root that entered the planning phase;
/// `excluded` carries every root that was skipped by scope (never by
/// shrinking). Order of both arrays matches deterministic graph node order.
#derive(Eq, Debug)
pub struct ScopeResult {
  /// Package roots that pass scope filtering.
  included : Array[@graph.PackagePath]
  /// Package roots excluded by scope policy.
  excluded : Array[@graph.PackagePath]
}

///|
/// In-scope package roots (deterministic graph order).
pub fn ScopeResult::included(
  self : ScopeResult,
) -> ArrayView[@graph.PackagePath] {
  self.included.clamped_view()
}

///|
/// Out-of-scope package roots (deterministic graph order).
pub fn ScopeResult::excluded(
  self : ScopeResult,
) -> ArrayView[@graph.PackagePath] {
  self.excluded.clamped_view()
}

///|
/// Whether one pattern selects `root`.
///
/// A pattern containing `*` or `?` is a package glob (see
/// `matches_package_glob`); any other pattern keeps the exact-root semantics
/// and is parsed by `@graph.PackagePath::parse` (invalid patterns select
/// nothing).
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
/// Whether any pattern in `patterns` selects `root`.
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
/// Apply a `ScopePolicy` to a `PackageGraph` and produce the list of
/// candidate package roots that should enter the planning phase.
///
/// Missing roots in an `IncludeList` are silently dropped; an
/// `ExcludeList` ignores entries not present in the graph. `Filtered` starts
/// from its base selection (empty = every recognised package), adds matching
/// `includes`, then removes matching `excludes` (exclusion wins). Order is the
/// deterministic graph node order (code-unit lexicographic by package root),
/// which is stable across equal inputs; ties are therefore always resolved by
/// the package path itself.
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
