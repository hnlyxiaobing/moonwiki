// Shared blackbox-test fixtures for core:inventory@v1.
//
// Expected failures inside fixtures use `abort` only on unreachable branches
// (a fixture that cannot be constructed is a programming error, not a domain
// failure). Domain failures are asserted through `Result`.

///|
fn make_policy(
  max_total : Int32,
  max_files : Int32,
  max_file : Int32,
  includes : Array[String],
  excludes : Array[String],
  skip : @inventory.SkipCategories,
  sensitive : Array[String],
) -> @inventory.InventoryPolicy {
  match
    @inventory.InventoryPolicy::make(
      max_total, max_files, max_file, includes, excludes, skip, sensitive,
    ) {
    Ok(p) => p
    Err(e) => abort("fixture policy: " + e.message())
  }
}

///|
/// A valid policy with the given limits and no pattern narrowing, all skip
/// categories enabled and no sensitive paths.
fn simple_policy(
  max_total : Int32,
  max_files : Int32,
  max_file : Int32,
) -> @inventory.InventoryPolicy {
  make_policy(
    max_total,
    max_files,
    max_file,
    [],
    [],
    @inventory.SkipCategories::all(),
    [],
  )
}

///|
fn raw(path : String, size : Int32) -> @inventory.RawFileEntry {
  @inventory.RawFileEntry::make(
    path,
    size,
    "moonbit",
    @model.FileKind::Source,
    "hash:" + path,
    false,
    false,
  )
}

///|
fn raw_binary(path : String, size : Int32) -> @inventory.RawFileEntry {
  @inventory.RawFileEntry::make(
    path,
    size,
    "",
    @model.FileKind::Other,
    "hash:" + path,
    true,
    false,
  )
}

///|
fn raw_sensitive(path : String, size : Int32) -> @inventory.RawFileEntry {
  @inventory.RawFileEntry::make(
    path,
    size,
    "",
    @model.FileKind::Config,
    "hash:" + path,
    false,
    true,
  )
}

///|
fn input_of(
  files : Array[@inventory.RawFileEntry],
) -> @inventory.InventoryInput {
  @inventory.InventoryInput::make(
    "snap-1",
    Some("commit-1"),
    @model.SourceKind::Git,
    "",
    "policy-1",
    "manifest-1",
    files,
  )
}

///|
fn run(
  policy : @inventory.InventoryPolicy,
  files : Array[@inventory.RawFileEntry],
) -> Result[@inventory.ManifestResult, @inventory.InventoryError] {
  @inventory.build_manifest(policy, input_of(files))
}

///|
fn run_input(
  snapshot_id : String,
  commit : String?,
  kind : @model.SourceKind,
  subdir : String,
  policy_hash : String,
  manifest_hash : String,
  files : Array[@inventory.RawFileEntry],
) -> Result[@inventory.ManifestResult, @inventory.InventoryError] {
  @inventory.build_manifest(
    simple_policy(1_000_000, 100, 100_000),
    @inventory.InventoryInput::make(
      snapshot_id, commit, kind, subdir, policy_hash, manifest_hash, files,
    ),
  )
}

///|
/// Build and unwrap; only for tests whose input is known to be valid.
fn ok_snapshot(
  policy : @inventory.InventoryPolicy,
  files : Array[@inventory.RawFileEntry],
) -> @model.Snapshot {
  match run(policy, files) {
    Ok(r) => r.snapshot()
    Err(e) => abort("fixture build failed: " + e.message())
  }
}

///|
fn ok_result(
  policy : @inventory.InventoryPolicy,
  files : Array[@inventory.RawFileEntry],
) -> @inventory.ManifestResult {
  match run(policy, files) {
    Ok(r) => r
    Err(e) => abort("fixture build failed: " + e.message())
  }
}

///|
fn find_entry(snapshot : @model.Snapshot, path : String) -> @model.FileEntry {
  for entry in snapshot.entries() {
    if entry.path().to_string() == path {
      return entry
    }
  }
  abort("fixture: entry not found: " + path)
}

///|
fn entry_paths(snapshot : @model.Snapshot) -> Array[String] {
  let out : Array[String] = []
  for entry in snapshot.entries() {
    out.push(entry.path().to_string())
  }
  out
}

///|
/// Assert that an ineligible entry carries exactly `expected` as skip reason.
fn assert_skip(entry : @model.FileEntry, expected : String) -> Unit raise {
  assert_true(entry.eligible() == false, msg="entry must be ineligible")
  match entry.skip_reason() {
    Some(reason) => assert_eq(reason, expected)
    None => assert_true(false, msg="ineligible entry must have a skip reason")
  }
}
