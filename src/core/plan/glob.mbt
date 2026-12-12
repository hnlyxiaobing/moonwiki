// Package-root glob matching for `--scope packages:<glob>` and
// `--package` / `--exclude-package` (product-spec §5.6 / §6.2).
//
// Syntax (matched against the whole canonical package-root string):
//   * `?`  one code unit except `/`
//   * `*`  zero or more code units except `/`
//   * `**` zero or more code units including `/` (a `**/` prefix may match
//     zero directory levels)
//
// Every `(pattern_pos, path_pos)` state is memoized, so the worst case is
// O(pattern_len * path_len) — never exponential backtracking. Patterns longer
// than `MAX_SCOPE_GLOB_PATTERN` are rejected (return `false`) so the memo table
// stays bounded; the cli validates the length up front for an actionable
// error.

///|
/// Maximum accepted package-glob pattern length. Keeps the memo table bounded
/// to `(257) * (path_len + 1)` integers.
pub const MAX_SCOPE_GLOB_PATTERN : Int32 = 256

///|
/// Match a package-root glob pattern against a package-root string.
///
/// Deterministic and case-sensitive; performs no Unicode normalization (raw
/// code units), matching the inventory glob semantics.
pub fn matches_package_glob(pattern : String, root : String) -> Bool {
  if pattern.length() > MAX_SCOPE_GLOB_PATTERN {
    return false
  }
  let cols = root.length() + 1
  let memo : Array[Int32] = Array::make((pattern.length() + 1) * cols, 0)
  glob_at(pattern, 0, root, 0, memo, cols)
}

///|
/// Memoized worker: 0 = unseen, 1 = match, 2 = no match.
fn glob_at(
  pattern : String,
  pi : Int32,
  root : String,
  si : Int32,
  memo : Array[Int32],
  cols : Int32,
) -> Bool {
  let idx = pi * cols + si
  let cached = memo[idx]
  if cached != 0 {
    return cached == 1
  }
  let result = glob_step(pattern, pi, root, si, memo, cols)
  memo[idx] = if result { 1 } else { 2 }
  result
}

///|
/// One memoized matcher step; `42` = '*', `63` = '?', `47` = '/'.
fn glob_step(
  pattern : String,
  pi : Int32,
  root : String,
  si : Int32,
  memo : Array[Int32],
  cols : Int32,
) -> Bool {
  let plen = pattern.length()
  if pi >= plen {
    return si >= root.length()
  }
  let c = pattern.at(pi)
  if c == 42 {
    // '*' / '**': collapse a star run, then try the empty match first.
    let mut next = pi + 1
    let mut double_star = false
    if next < plen && pattern.at(next) == 42 {
      double_star = true
      while next < plen && pattern.at(next) == 42 {
        next = next + 1
      }
    }
    // A `**/` prefix may match zero directory levels.
    if double_star && next < plen && pattern.at(next) == 47 {
      if glob_at(pattern, next + 1, root, si, memo, cols) {
        return true
      }
    }
    if glob_at(pattern, next, root, si, memo, cols) {
      return true
    }
    if si < root.length() {
      if double_star {
        return glob_at(pattern, pi, root, si + 1, memo, cols)
      }
      if root.at(si) != 47 {
        return glob_at(pattern, pi, root, si + 1, memo, cols)
      }
    }
    false
  } else if c == 63 {
    // '?': exactly one non-'/' code unit.
    si < root.length() &&
    root.at(si) != 47 &&
    glob_at(pattern, pi + 1, root, si + 1, memo, cols)
  } else {
    si < root.length() &&
    c == root.at(si) &&
    glob_at(pattern, pi + 1, root, si + 1, memo, cols)
  }
}

///|
/// Whether `pattern` contains a glob metacharacter (`*` or `?`).
pub fn scope_pattern_has_glob(pattern : String) -> Bool {
  let mut i = 0
  while i < pattern.length() {
    let c = pattern.at(i)
    if c == 42 || c == 63 {
      return true
    }
    i = i + 1
  }
  false
}
