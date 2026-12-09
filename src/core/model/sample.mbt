/// Fixed, in-memory sample values for `core:model@v1`.
///
/// Every sample is built exclusively through the validated public
/// constructors from literal, compile-time constants. No file, network,
/// environment variable, clock or random source is consulted, so repeated
/// construction yields equal values and downstream L0 tests need no real
/// repository. Samples return `Result` so an impossible invariant violation
/// surfaces as `Err` rather than a panic.

///|
/// Build the sample file entries (passed to `Snapshot::make` unsorted; the
/// snapshot constructor sorts and de-duplicates them).
pub fn sample_entries() -> Result[Array[FileEntry], ModelError] {
  let readme = match RepoPath::parse("README.md") {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  let notes = match RepoPath::parse("docs/notes.md") {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  let util = match RepoPath::parse("src/Util.mbt") {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  let lib = match RepoPath::parse("src/lib.mbt") {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  let utest = match RepoPath::parse("src/util_test.mbt") {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  let e_readme = match
    FileEntry::make(
      readme,
      120,
      "markdown",
      Documentation,
      "h-readme",
      true,
      None,
      Normal,
    ) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let e_notes = match
    FileEntry::make(
      notes,
      80,
      "markdown",
      Documentation,
      "h-notes",
      false,
      Some("out of scope"),
      Unknown,
    ) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let e_util = match
    FileEntry::make(util, 200, "moonbit", Source, "h-util", true, None, Normal) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let e_lib = match
    FileEntry::make(lib, 350, "moonbit", Source, "h-lib", true, None, Normal) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let e_utest = match
    FileEntry::make(
      utest,
      90,
      "moonbit",
      Test,
      "h-utest",
      true,
      None,
      Sensitive,
    ) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  Ok([e_readme, e_notes, e_util, e_lib, e_utest])
}

///|
/// A sample Git snapshot (root subdir, commit present).
pub fn sample_snapshot() -> Result[Snapshot, ModelError] {
  let entries = match sample_entries() {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  Snapshot::make(
    "snap-1",
    Some("abc123def456"),
    Git,
    "",
    "pol-1",
    "man-1",
    entries,
  )
}

///|
/// A sample `LocalDirectory` snapshot (commit absent, non-root subdir).
pub fn sample_snapshot_local() -> Result[Snapshot, ModelError] {
  let entries = match sample_entries() {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  Snapshot::make(
    "snap-local",
    None,
    LocalDirectory,
    "pkg",
    "pol-1",
    "man-local",
    entries,
  )
}

///|
/// A sample evidence anchored on the eligible `src/lib.mbt` entry of
/// `sample_snapshot`, with a matching content hash.
pub fn sample_evidence() -> Result[Evidence, ModelError] {
  let path = match RepoPath::parse("src/lib.mbt") {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  Evidence::make("ev-1", path, 1, 5, "h-lib", "ex-1")
}
