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

///| In-scope package roots (deterministic graph order).
pub fn ScopeResult::included(self : ScopeResult) -> ArrayView[@graph.PackagePath] {
  self.included.clamped_view()
}

///| Out-of-scope package roots (deterministic graph order).
pub fn ScopeResult::excluded(self : ScopeResult) -> ArrayView[@graph.PackagePath] {
  self.excluded.clamped_view()
}

///|
/// Apply a `ScopePolicy` to a `PackageGraph` and produce the list of
/// candidate package roots that should enter the planning phase.
///
/// Missing roots in an `IncludeList` are silently dropped; an
/// `ExcludeList` ignores entries not present in the graph. Order is the
/// deterministic graph node order (code-unit lexicographic by package
/// root), which is stable across equal inputs.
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
    Auto => {
      for root in all {
        included.push(root)
      }
    }
    IncludeList(names) => {
      for root in all {
        let wanted : Bool = (fn() {
          for name in names {
            match @graph.PackagePath::parse(name) {
              Ok(p) => if p == root { return true } else { () }
              Err(_) => ()
            }
          }
          false
        })()
        if wanted {
          included.push(root)
        } else {
          excluded.push(root)
        }
      }
    }
    ExcludeList(names) => {
      for root in all {
        let drop : Bool = (fn() {
          for name in names {
            match @graph.PackagePath::parse(name) {
              Ok(p) => if p == root { return true } else { () }
              Err(_) => ()
            }
          }
          false
        })()
        if drop {
          excluded.push(root)
        } else {
          included.push(root)
        }
      }
    }
  }
  ScopeResult::{ included, excluded, }
}
