///|
/// Deterministic glob matcher used by inventory include/exclude patterns and
/// sensitive-path rules.
///
/// Supported syntax (matched against the whole repository-relative path):
/// - `*` matches zero or more characters except `/`.
/// - `**` matches zero or more characters including `/`; a `**/` prefix may
///   also match no directory level at all.
/// - `?` matches exactly one character except `/`.
/// - Any other character matches itself, case-sensitively.
///
/// Matching works on raw code units. It performs no Unicode normalization, so
/// two canonically equivalent paths (NFC vs NFD) are not treated as equal; see
/// `check_path_safety` for that documented limitation.
pub fn matches_glob(pattern : String, path : String) -> Bool {
  glob_at(pattern, 0, path, 0)
}

///|
/// Recursive worker for `matches_glob`; `pi` / `si` are pattern / path offsets.
fn glob_at(pattern : String, pi : Int32, path : String, si : Int32) -> Bool {
  let plen = pattern.length()
  if pi >= plen {
    return si >= path.length()
  }
  let c = pattern.at(pi)
  // '*'
  if c == 42 {
    // '**'
    if pi + 1 < plen && pattern.at(pi + 1) == 42 {
      let mut next = pi + 2
      while next < plen && pattern.at(next) == 42 {
        next = next + 1
      }
      // A `**/` prefix may match zero directory levels.
      if next < plen && pattern.at(next) == 47 {
        if glob_at(pattern, next + 1, path, si) {
          return true
        }
      }
      let mut k = si
      while k <= path.length() {
        if glob_at(pattern, next, path, k) {
          return true
        }
        k = k + 1
      }
      return false
    }
    let mut k = si
    while k <= path.length() {
      if glob_at(pattern, pi + 1, path, k) {
        return true
      }
      if k < path.length() && path.at(k) == 47 {
        return false
      }
      k = k + 1
    }
    return false
  }
  if si >= path.length() {
    return false
  }
  // '?'
  if c == 63 {
    if path.at(si) == 47 {
      return false
    }
    return glob_at(pattern, pi + 1, path, si + 1)
  }
  if c == path.at(si) {
    glob_at(pattern, pi + 1, path, si + 1)
  } else {
    false
  }
}
