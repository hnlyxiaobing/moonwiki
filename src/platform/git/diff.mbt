///|
/// `compare` / `churn` parsing for the git adapter.
///
/// Both methods are candidate-only: the manifest / fingerprint remains the
/// correctness authority (architecture redline). Outputs are parsed from
/// NUL-separated plumbing (`-z`) so repository paths are never re-quoted.

///|
/// Candidate changes between two prepared snapshots via
/// `git diff --name-status -z`.
///
/// Renames are reported as (removed old, added new); copies as added. Snapshots
/// from different repositories are rejected: there is nothing meaningful to
/// diff across repositories.
pub fn GitCliAccess::compare(
  self : GitCliAccess,
  previous : @spi.SnapshotHandle,
  current : @spi.SnapshotHandle,
) -> Result[@spi.ChangeCandidates?, @spi.SpiError] {
  let prev = match lookup(self, previous.snapshot_id()) {
    Some(p) => p
    None => return Err(@spi.SnapshotNotFound(previous.snapshot_id()))
  }
  let cur = match lookup(self, current.snapshot_id()) {
    Some(p) => p
    None => return Err(@spi.SnapshotNotFound(current.snapshot_id()))
  }
  if prev.repo_dir != cur.repo_dir {
    return Err(
      @spi.Provider("compare requires snapshots from the same repository"),
    )
  }
  let (prev_commit, cur_commit) = match (prev.commit, cur.commit) {
    (Some(a), Some(b)) => (a, b)
    _ =>
      return Err(
        @spi.Provider(
          "compare requires git commits; a local directory snapshot has none",
        ),
      )
  }
  let out = match
    run_git(self.runner, [
      "-C",
      prev.repo_dir,
      "diff",
      "--name-status",
      "-z",
      prev_commit,
      cur_commit,
    ]) {
    Ok(o) => o
    Err(e) => return Err(e)
  }
  if out.exit_code() != 0 {
    return Err(git_error("git diff", out))
  }
  if out.stdout_truncated() {
    return Err(@spi.Provider("git diff output exceeded the capture limit"))
  }
  let text = match out.stdout_text() {
    Ok(t) => t
    Err(e) => return Err(e)
  }
  match parse_name_status(text) {
    Ok(changes) => Ok(Some(changes))
    Err(e) => Err(e)
  }
}

///|
/// Parse `diff --name-status -z` output.
///
/// Tokens are NUL-separated: a status token followed by one path, or by two
/// paths for renames. Unknown status letters are treated as modifications.
fn parse_name_status(
  text : String,
) -> Result[@spi.ChangeCandidates, @spi.SpiError] {
  let tokens = text.split("\u{0}").collect()
  let added : Array[String] = []
  let removed : Array[String] = []
  let modified : Array[String] = []
  let mut i = 0
  while i < tokens.length() {
    let status = tokens[i].to_owned()
    if status.length() == 0 {
      i = i + 1
      continue
    }
    let letter = status.at(0)
    i = i + 1
    if letter == 82 {
      // R: rename -> removed old, added new
      if i + 1 >= tokens.length() {
        return Err(
          @spi.Provider("malformed git diff output (rename without paths)"),
        )
      }
      let old = tokens[i].to_owned()
      let new = tokens[i + 1].to_owned()
      if old.length() == 0 || new.length() == 0 {
        return Err(
          @spi.Provider("malformed git diff output (empty rename path)"),
        )
      }
      removed.push(old)
      added.push(new)
      i = i + 2
    } else {
      if i >= tokens.length() {
        return Err(
          @spi.Provider("malformed git diff output (status without path)"),
        )
      }
      let path = tokens[i].to_owned()
      if path.length() == 0 {
        return Err(@spi.Provider("malformed git diff output (empty path)"))
      }
      i = i + 1
      if letter == 65 {
        added.push(path)
      } else if letter == 68 {
        removed.push(path)
      } else if letter == 67 {
        added.push(path)
      } else {
        modified.push(path)
      }
    }
  }
  sort_strings(added)
  sort_strings(removed)
  sort_strings(modified)
  Ok(@spi.ChangeCandidates::{ added, removed, modified, })
}

///|
/// Churn for a `--since` window counted from the snapshot commit via
/// `git log --name-only -z`.
///
/// `change_count` counts every changed-path occurrence in the window (a path
/// changed in three commits counts three times); `changed_paths` is the sorted
/// unique set. The window must be a non-empty, whitespace-free git date string.
pub fn GitCliAccess::churn(
  self : GitCliAccess,
  snapshot : @spi.SnapshotHandle,
  window : String,
) -> Result[@spi.ChurnData?, @spi.SpiError] {
  match validate_window(window) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let prepared = match lookup(self, snapshot.snapshot_id()) {
    Some(p) => p
    None => return Err(@spi.SnapshotNotFound(snapshot.snapshot_id()))
  }
  let prepared_commit = match prepared.commit {
    Some(commit) => commit
    None =>
      return Err(
        @spi.Provider(
          "churn requires a git commit; a local directory snapshot has none",
        ),
      )
  }
  let out = match
    run_git(self.runner, [
      "-C",
      prepared.repo_dir,
      "log",
      "--since=" + window,
      "--name-only",
      "-z",
      "--format=",
      prepared_commit,
    ]) {
    Ok(o) => o
    Err(e) => return Err(e)
  }
  if out.exit_code() != 0 {
    return Err(git_error("git log", out))
  }
  if out.stdout_truncated() {
    return Err(@spi.Provider("git log output exceeded the capture limit"))
  }
  let text = match out.stdout_text() {
    Ok(t) => t
    Err(e) => return Err(e)
  }
  let changed : Array[String] = []
  let mut count : Int32 = 0
  for token in text.split("\u{0}") {
    let path = token.to_owned()
    if path.length() == 0 {
      continue
    }
    count = count + 1
    if !contains_string(changed, path) {
      changed.push(path)
    }
  }
  sort_strings(changed)
  Ok(
    Some(@spi.ChurnData::{
      window,
      changed_paths: changed,
      change_count: count,
    }),
  )
}

///|
/// Windows are embedded in one `--since=<window>` argument; reject empty,
/// whitespace-bearing or over-long values so a window can never smuggle flags
/// or log lines.
fn validate_window(window : String) -> Result[Unit, @spi.SpiError] {
  if window.length() == 0 {
    return Err(@spi.InvalidArgument("churn window is empty"))
  }
  if window.length() > 64 {
    return Err(
      @spi.InvalidArgument("churn window is longer than 64 characters"),
    )
  }
  let mut i = 0
  while i < window.length() {
    let c = window.at(i).to_int()
    if c < 33 || c == 127 {
      return Err(
        @spi.InvalidArgument(
          "churn window contains whitespace or a control character",
        ),
      )
    }
    i = i + 1
  }
  Ok(())
}

///|
fn contains_string(haystack : Array[String], needle : String) -> Bool {
  let mut i = 0
  while i < haystack.length() {
    if haystack[i] == needle {
      return true
    }
    i = i + 1
  }
  false
}

///|
fn sort_strings(items : Array[String]) -> Unit {
  items.sort_by(fn(a, b) { compare_code_units(a, b) })
}

///|
/// Frozen SPI implementation (`api:spi@v2`) for candidate comparison; forwards
/// to the inherent parser and never makes correctness decisions.
pub impl @spi.GitAccess for GitCliAccess with fn compare(
  self : GitCliAccess,
  previous : @spi.SnapshotHandle,
  current : @spi.SnapshotHandle,
) -> Result[@spi.ChangeCandidates?, @spi.SpiError] {
  GitCliAccess::compare(self, previous, current)
}

///|
/// Frozen SPI implementation (`api:spi@v2`) for churn; forwards to the inherent
/// parser and never makes correctness decisions.
pub impl @spi.GitAccess for GitCliAccess with fn churn(
  self : GitCliAccess,
  snapshot : @spi.SnapshotHandle,
  window : String,
) -> Result[@spi.ChurnData?, @spi.SpiError] {
  GitCliAccess::churn(self, snapshot, window)
}
