///|
/// Snapshot construction for local / bare git repositories.
///
/// Plumbing output is parsed here; no business rule (page planning, chunking)
/// lives in this package. Object content hashes are the git blob object ids
/// reported by `ls-tree`, so the manifest identity is exactly what git itself
/// recorded for the commit.

///|
/// Hard cap on captured command output (8 MiB). Reaching it is reported as a
/// truncated stream, never silently truncated data.
pub const CAPTURE_LIMIT : Int32 = 8388608

///|
/// One `ls-tree -r -l -z` record.
priv struct TreeEntry {
  mode : String
  oid : String
  size : Int32
  path : String
}

///|
/// One repository file as the adapter sees it. `eligible` mirrors the snapshot
/// entry so `read` can reject excluded / non-followed paths.
priv struct BlobRecord {
  path : String
  oid : String
  size : Int32
  eligible : Bool
}

///|
/// Parse `git ls-tree -r -l -z --full-tree <commit>` output.
///
/// Records are NUL-separated; each record is `<mode> <type> <oid> <size>\t<path>`
/// where `<size>` is `-` for gitlinks. Quoting cannot occur because `-z` was
/// used, so paths are taken verbatim.
fn parse_ls_tree(text : String) -> Result[Array[TreeEntry], @spi.SpiError] {
  let rows : Array[TreeEntry] = []
  for record in text.split("\u{0}") {
    let line = record.to_owned()
    if line.length() == 0 {
      continue
    }
    let tab = match line.find("\t") {
      Some(i) => i
      None => return Err(@spi.Provider("unexpected ls-tree record (no tab)"))
    }
    let left = line[:tab].to_owned()
    let path = line[tab + 1:].to_owned()
    let tokens : Array[String] = []
    for part in left.split(" ") {
      let token = part.to_owned()
      if token.length() > 0 {
        tokens.push(token)
      }
    }
    if tokens.length() < 4 {
      return Err(
        @spi.Provider("unexpected ls-tree record (fewer than 4 fields)"),
      )
    }
    let mode = tokens[0]
    let kind = tokens[1]
    let oid = tokens[2]
    let size_text = tokens[3]
    if kind != "blob" && kind != "commit" {
      return Err(@spi.Provider("ls-tree returned an unsupported object type"))
    }
    let size = if size_text == "-" {
      0
    } else {
      match parse_decimal(size_text) {
        Some(n) => n
        None =>
          return Err(@spi.Provider("ls-tree returned an invalid object size"))
      }
    }
    rows.push(TreeEntry::{ mode, oid, size, path, })
  }
  Ok(rows)
}

///|
/// Parse a non-negative decimal `Int32`; `None` for empty / non-digit input.
fn parse_decimal(text : String) -> Int32? {
  if text.length() == 0 {
    return None
  }
  let mut acc : Int64 = 0
  let mut i = 0
  while i < text.length() {
    let c = text.at(i)
    if c < 48 || c > 57 {
      return None
    }
    acc = acc * 10 + (c.to_int() - 48).to_int64()
    if acc > 2147483647 {
      return None
    }
    i = i + 1
  }
  Some(acc.to_int())
}

///|
/// Build a validated snapshot plus the blob records used by `read`.
///
/// Every git object under `subdir` becomes a manifest entry: regular blobs are
/// eligible when the inventory policy includes them; symlinks, submodules and
/// policy-excluded paths are recorded as ineligible with a non-empty reason so
/// exclusions are never silent. `max_files` / `max_bytes` bound only eligible
/// files; exceeding either is an explicit provider error.
fn build_snapshot(
  rows : Array[TreeEntry],
  subdir : String,
  policy : @spi.InventoryPolicy,
  snapshot_id : String,
  commit : String,
) -> Result[(Array[BlobRecord], @model.Snapshot), @spi.SpiError] {
  let blobs : Array[BlobRecord] = []
  let entries : Array[@model.FileEntry] = []
  let mut eligible_count : Int32 = 0
  let mut eligible_bytes : Int64 = 0
  for row in rows {
    if !under_subdir(row.path, subdir) {
      continue
    }
    let reason = classify(row, policy)
    let eligible = match reason {
      None => true
      Some(_) => false
    }
    if eligible {
      eligible_count = eligible_count + 1
      if eligible_count > policy.max_files() {
        return Err(
          @spi.Provider(
            "snapshot exceeds max_files=" + policy.max_files().to_string(),
          ),
        )
      }
      eligible_bytes = eligible_bytes + row.size.to_int64()
      if eligible_bytes > policy.max_bytes().to_int64() {
        return Err(
          @spi.Provider(
            "snapshot exceeds max_bytes=" + policy.max_bytes().to_string(),
          ),
        )
      }
    }
    let repo_path = match @model.RepoPath::parse(row.path) {
      Ok(p) => p
      Err(e) =>
        return Err(
          @spi.Provider(
            "git returned an invalid repository path: " + e.message(),
          ),
        )
    }
    let entry = match
      @model.FileEntry::make(
        repo_path,
        row.size,
        language_of(row.path),
        file_kind_of(row.path),
        row.oid,
        eligible,
        reason,
        @model.Sensitivity::Normal,
      ) {
      Ok(e) => e
      Err(e) => return Err(@spi.Provider(e.message()))
    }
    entries.push(entry)
    blobs.push(BlobRecord::{
      path: row.path,
      oid: row.oid,
      size: row.size,
      eligible,
    })
  }
  // Snapshot::make sorts and rejects duplicates; hash the same sorted order.
  let closing = match
    @model.Snapshot::make(
      snapshot_id,
      Some(commit),
      @model.SourceKind::Git,
      subdir,
      policy.policy_hash(),
      manifest_fingerprint(entries),
      entries,
    ) {
    Ok(s) => s
    Err(e) => return Err(@spi.Provider(e.message()))
  }
  Ok((blobs, closing))
}

///|
/// `true` when a repository-relative path is inside `subdir` (root = `""`).
fn under_subdir(path : String, subdir : String) -> Bool {
  if subdir.length() == 0 {
    true
  } else {
    path.has_prefix(subdir + "/")
  }
}

///|
/// Why a file is ineligible, or `None` when it is eligible.
fn classify(row : TreeEntry, policy : @spi.InventoryPolicy) -> String? {
  if row.mode == "120000" {
    return Some("symlink not followed")
  }
  if row.mode == "160000" {
    return Some("submodule not followed")
  }
  if !policy_includes(policy, row.path) {
    return Some("not matched by inventory policy")
  }
  if policy_excludes(policy, row.path) {
    return Some("excluded by inventory policy")
  }
  None
}

///|
/// `true` when the include patterns accept `path`; empty includes accept all.
fn policy_includes(policy : @spi.InventoryPolicy, path : String) -> Bool {
  let includes = policy.includes()
  if includes.length() == 0 {
    return true
  }
  for pattern in includes {
    if glob_match(pattern, path) {
      return true
    }
  }
  false
}

///|
/// `true` when any exclude pattern matches `path`.
fn policy_excludes(policy : @spi.InventoryPolicy, path : String) -> Bool {
  for pattern in policy.exclude() {
    if glob_match(pattern, path) {
      return true
    }
  }
  false
}

///|
/// Maximum accepted glob pattern length. Bounds the memo table of
/// `glob_match` to `(256 + 1) * (path_len + 1)`; longer patterns are rejected
/// by `validate_policy_patterns` instead of being silently truncated.
pub const MAX_GLOB_PATTERN : Int32 = 256

///|
/// Glob match against a whole repository-relative path.
///
/// Supported: `?` (one non-`/` code unit), `*` (zero or more non-`/` code
/// units), `**` (zero or more code units including `/`). No implicit anchoring
/// beyond the pattern itself; matching is case-sensitive.
///
/// Each `(pattern_pos, path_pos)` state is evaluated once (memoized), so the
/// worst case is O(pattern_len * path_len) instead of exponential backtracking.
fn glob_match(pattern : String, path : String) -> Bool {
  let cols = path.length() + 1
  let memo : Array[Int32] = Array::make((pattern.length() + 1) * cols, 0)
  glob_at(pattern, 0, path, 0, memo, cols)
}

///|
/// Memoized matcher: 0 = unseen, 1 = match, 2 = no match.
fn glob_at(
  pattern : String,
  pi : Int32,
  path : String,
  si : Int32,
  memo : Array[Int32],
  cols : Int32,
) -> Bool {
  let idx = pi * cols + si
  let cached = memo[idx]
  if cached != 0 {
    return cached == 1
  }
  let result = glob_step(pattern, pi, path, si, memo, cols)
  memo[idx] = if result { 1 } else { 2 }
  result
}

///|
fn glob_step(
  pattern : String,
  pi : Int32,
  path : String,
  si : Int32,
  memo : Array[Int32],
  cols : Int32,
) -> Bool {
  if pi >= pattern.length() {
    return si >= path.length()
  }
  let c = pattern.at(pi)
  if c == 42 {
    // '*'
    let mut next = pi + 1
    let mut double_star = false
    if next < pattern.length() && pattern.at(next) == 42 {
      double_star = true
      while next < pattern.length() && pattern.at(next) == 42 {
        next = next + 1
      }
    }
    if glob_at(pattern, next, path, si, memo, cols) {
      return true
    }
    if si < path.length() {
      if double_star {
        return glob_at(pattern, pi, path, si + 1, memo, cols)
      }
      if path.at(si) != 47 {
        return glob_at(pattern, pi, path, si + 1, memo, cols)
      }
    }
    false
  } else if c == 63 {
    // '?'
    si < path.length() &&
    path.at(si) != 47 &&
    glob_at(pattern, pi + 1, path, si + 1, memo, cols)
  } else {
    si < path.length() &&
    c == path.at(si) &&
    glob_at(pattern, pi + 1, path, si + 1, memo, cols)
  }
}

///|
/// Reject over-long glob patterns before any plumbing runs, so pattern cost is
/// bounded (see `MAX_GLOB_PATTERN`).
fn validate_policy_patterns(
  policy : @spi.InventoryPolicy,
) -> Result[Unit, @spi.SpiError] {
  for pattern in policy.includes() {
    if pattern.length() > MAX_GLOB_PATTERN {
      return Err(
        @spi.InvalidPolicy(
          "include pattern is longer than " +
          MAX_GLOB_PATTERN.to_string() +
          " characters",
        ),
      )
    }
  }
  for pattern in policy.exclude() {
    if pattern.length() > MAX_GLOB_PATTERN {
      return Err(
        @spi.InvalidPolicy(
          "exclude pattern is longer than " +
          MAX_GLOB_PATTERN.to_string() +
          " characters",
        ),
      )
    }
  }
  Ok(())
}

///|
/// Deterministic manifest fingerprint over the (sorted) entries.
///
/// Fields are exactly the ones the architecture defines for `manifest_hash`:
/// path, kind, size and content hash, separated by NUL so concatenation cannot
/// collide across field boundaries. The `mh2-` prefix versions the input
/// format (kind was added in v2), so cached identities from v1 are invalidated.
///
/// Not cryptographic: this is a 31-based rolling hash modulo 1_000_000_007.
/// It is an identity/incremental marker, never a security hash; a deliberate
/// collision is outside the threat model.
pub fn manifest_fingerprint(entries : Array[@model.FileEntry]) -> String {
  let sorted = entries.copy()
  sorted.sort_by(fn(a, b) {
    compare_code_units(a.path().to_string(), b.path().to_string())
  })
  let mut h : Int32 = 7
  for e in sorted {
    h = fold_string(h, e.path().to_string())
    h = fold_string(h, "\u{0}")
    h = fold_string(h, kind_label(e.kind()))
    h = fold_string(h, "\u{0}")
    h = fold_string(h, e.size().to_string())
    h = fold_string(h, "\u{0}")
    h = fold_string(h, e.content_hash())
    h = fold_string(h, "\n")
  }
  "mh2-" + h.to_string()
}

///|
/// Stable wire label for a `FileKind` (never localized, never reordered).
fn kind_label(kind : @model.FileKind) -> String {
  match kind {
    @model.FileKind::Source => "source"
    @model.FileKind::Documentation => "documentation"
    @model.FileKind::Config => "config"
    @model.FileKind::Manifest => "manifest"
    @model.FileKind::Test => "test"
    @model.FileKind::Other => "other"
  }
}

///|
/// Fold one string into a small non-cryptographic 31-based hash.
fn fold_string(h : Int32, text : String) -> Int32 {
  let mut acc = h
  let mut i = 0
  while i < text.length() {
    acc = (acc * 31 + text.at(i).to_int()) % 1000000007
    i = i + 1
  }
  acc
}

///|
/// Code-unit lexicographic compare (so ordering does not depend on length).
fn compare_code_units(a : String, b : String) -> Int32 {
  let n = if a.length() < b.length() { a.length() } else { b.length() }
  let mut i = 0
  while i < n {
    let ca = a.at(i)
    let cb = b.at(i)
    if ca < cb {
      return -1
    }
    if ca > cb {
      return 1
    }
    i = i + 1
  }
  if a.length() < b.length() {
    -1
  } else if a.length() > b.length() {
    1
  } else {
    0
  }
}

///|
/// Classify a repository path into the frozen `FileKind`.
fn file_kind_of(path : String) -> @model.FileKind {
  if path.has_suffix("_test.mbt") ||
    path.has_prefix("test/") ||
    path.contains("/tests/") {
    @model.FileKind::Test
  } else if path.has_suffix(".mbt") {
    @model.FileKind::Source
  } else if path.has_suffix(".md") ||
    path.has_suffix(".markdown") ||
    path.has_suffix(".rst") {
    @model.FileKind::Documentation
  } else if path == "moon.mod" ||
    path == "moon.pkg" ||
    path.has_suffix("/moon.pkg") {
    @model.FileKind::Manifest
  } else if path.has_suffix(".json") ||
    path.has_suffix(".toml") ||
    path.has_suffix(".yaml") ||
    path.has_suffix(".yml") ||
    path.has_suffix(".ini") ||
    path.has_suffix(".cfg") {
    @model.FileKind::Config
  } else {
    @model.FileKind::Other
  }
}

///|
/// A deterministic language label derived from the file extension only.
///
/// ADR-019 C0: unknown extensions return the deterministic `text` label rather
/// than an empty string. An empty language made `ChunkInput::make` fail with
/// `EmptyLanguage`, which the index export counted as skipped (`partial=true`)
/// and silently dropped eligible files such as `.txt`.
fn language_of(path : String) -> String {
  if path.has_suffix(".mbt") {
    "moonbit"
  } else if path.has_suffix(".md") || path.has_suffix(".markdown") {
    "markdown"
  } else if path.has_suffix(".json") {
    "json"
  } else if path.has_suffix(".toml") {
    "toml"
  } else if path.has_suffix(".yaml") || path.has_suffix(".yml") {
    "yaml"
  } else if path.has_suffix(".rs") {
    "rust"
  } else if path.has_suffix(".py") {
    "python"
  } else if path.has_suffix(".java") {
    "java"
  } else if path.has_suffix(".js") ||
    path.has_suffix(".jsx") ||
    path.has_suffix(".mjs") ||
    path.has_suffix(".cjs") {
    "javascript"
  } else if path.has_suffix(".ts") ||
    path.has_suffix(".tsx") ||
    path.has_suffix(".mts") ||
    path.has_suffix(".cts") {
    "typescript"
  } else if path.has_suffix(".vue") {
    "vue"
  } else if path.has_suffix(".go") {
    "go"
  } else if path.has_suffix(".c") {
    "c"
  } else if path.has_suffix(".h") {
    "c-header"
  } else {
    "text"
  }
}
