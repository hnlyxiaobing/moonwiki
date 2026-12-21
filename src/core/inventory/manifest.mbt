///|
/// Build a deterministic, explainable manifest from raw upstream metadata.
///
/// The pipeline is fixed and documented so the same policy and input always
/// produce the same output:
/// 1. reject negative sizes;
/// 2. parse every path with `RepoPath` and reject write-out hazards
///    (`check_path_safety`: reserved names, trailing space/dot);
/// 3. enforce the repository-wide policy caps over **all** reported files:
///    file count, then summed bytes;
/// 4. reject case-insensitive path collisions;
/// 5. deduplicate exact paths (identical metadata collapses to one entry;
///    conflicting metadata is an error);
/// 6. classify each remaining entry with a fixed skip-reason priority:
///    sensitive path, binary, build artifact, dependency directory, lock file,
///    archive, media, exclude glob, include whitelist;
/// 7. enforce the per-file read cap (`max_file_bytes`) only on entries that
///    classification kept eligible: skipped or excluded files are never read,
///    so their size cannot reject the whole repository (ADR-025);
/// 8. sort by `RepoPath::compare` and assemble a `Snapshot` via
///    `@model.Snapshot::make`.
///
/// Filtered entries are still recorded with `eligible = false` and a non-empty
/// `skip_reason`, so no file is silently dropped. Eligible entries never carry
/// a skip reason; both invariants are enforced by `FileEntry::make`.
pub fn build_manifest(
  policy : InventoryPolicy,
  input : InventoryInput,
) -> Result[ManifestResult, InventoryError] {
  let files = input.files
  for file in files {
    if file.size < 0 {
      return Err(InvalidSize(file.path))
    }
  }
  let parsed : Array[(@model.RepoPath, RawFileEntry)] = []
  for file in files {
    let path = match @model.RepoPath::parse(file.path) {
      Ok(p) => p
      Err(e) => return Err(InvalidPath(file.path, e.message()))
    }
    match check_path_safety(path.to_string()) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    parsed.push((path, file))
  }
  if files.length() > policy.max_files {
    return Err(TooManyFiles(files.length(), policy.max_files))
  }
  let mut total_bytes : Int64 = 0
  for file in files {
    total_bytes = total_bytes + file.size.to_int64()
  }
  if total_bytes > policy.max_total_bytes.to_int64() {
    return Err(RepositoryTooLarge(total_bytes, policy.max_total_bytes))
  }
  let path_strings : Array[String] = []
  for item in parsed {
    path_strings.push(item.0.to_string())
  }
  match check_case_insensitive_collisions(path_strings) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let sorted = parsed.copy()
  sorted.sort_by(fn(a, b) { a.0.compare(b.0) })
  let unique : Array[(@model.RepoPath, RawFileEntry)] = []
  for item in sorted {
    let last = unique.length() - 1
    if last >= 0 && unique[last].0 == item.0 {
      if !same_metadata(unique[last].1, item.1) {
        return Err(DuplicatePath(item.0.to_string()))
      }
    } else {
      unique.push(item)
    }
  }
  let entries : Array[@model.FileEntry] = []
  let mut eligible_count = 0
  for item in unique {
    let (eligible, reason, sensitivity) = classify(policy, item.0, item.1)
    // ADR-025: `max_file_bytes` is a read cap, not a repository guard. Skipped
    // or excluded files are never read, so only eligible entries are bounded;
    // the sorted unique order keeps the first offending path deterministic.
    if eligible && item.1.size > policy.max_file_bytes {
      return Err(
        FileTooLarge(item.0.to_string(), item.1.size, policy.max_file_bytes),
      )
    }
    let entry = match
      @model.FileEntry::make(
        item.0,
        item.1.size,
        item.1.language,
        item.1.kind,
        item.1.content_hash,
        eligible,
        reason,
        sensitivity,
      ) {
      Ok(e) => e
      Err(e) => return Err(Model(e))
    }
    if eligible {
      eligible_count = eligible_count + 1
    }
    entries.push(entry)
  }
  let snapshot = match
    @model.Snapshot::make(
      input.snapshot_id,
      input.commit,
      input.source_kind,
      input.subdir,
      input.policy_hash,
      input.manifest_hash,
      entries,
    ) {
    Ok(s) => s
    Err(e) => return Err(Model(e))
  }
  Ok(ManifestResult::{
    snapshot,
    eligible_count,
    skipped_count: entries.length() - eligible_count,
  })
}

///|
/// Whether two raw entries for the same path carry identical metadata. A path
/// repeated with different metadata is ambiguous and rejected, never silently
/// collapsed.
fn same_metadata(a : RawFileEntry, b : RawFileEntry) -> Bool {
  a.size == b.size &&
  a.language == b.language &&
  a.kind == b.kind &&
  a.content_hash == b.content_hash &&
  a.is_binary == b.is_binary &&
  a.sensitive == b.sensitive
}

///|
/// Apply the fixed skip-reason priority and derive the sensitivity class.
fn classify(
  policy : InventoryPolicy,
  path : @model.RepoPath,
  raw : RawFileEntry,
) -> (Bool, String?, @model.Sensitivity) {
  let text = path.to_string()
  if raw.sensitive || matches_any(policy.sensitive_paths, text) {
    return (false, Some("sensitive path"), @model.Sensitivity::Sensitive)
  }
  let skip = policy.skip
  if skip.binary && raw.is_binary {
    return (false, Some("binary file"), @model.Sensitivity::Normal)
  }
  if skip.build_artifacts && is_build_artifact(text) {
    return (false, Some("build artifact"), @model.Sensitivity::Normal)
  }
  if skip.dependency_dirs && is_in_dependency_dir(text) {
    return (false, Some("dependency directory"), @model.Sensitivity::Normal)
  }
  if skip.lock_files && is_lock_file(text) {
    return (false, Some("lock file"), @model.Sensitivity::Normal)
  }
  if skip.archives && is_archive(text) {
    return (false, Some("archive file"), @model.Sensitivity::Normal)
  }
  if skip.media && is_media(text) {
    return (false, Some("media file"), @model.Sensitivity::Normal)
  }
  if matches_any(policy.excludes, text) {
    return (false, Some("excluded by policy"), @model.Sensitivity::Normal)
  }
  if policy.includes.length() > 0 && !matches_any(policy.includes, text) {
    return (false, Some("not included by policy"), @model.Sensitivity::Normal)
  }
  (true, None, @model.Sensitivity::Normal)
}

///|
/// Whether any glob in `patterns` matches `path`.
fn matches_any(patterns : Array[String], path : String) -> Bool {
  for pattern in patterns {
    if matches_glob(pattern, path) {
      return true
    }
  }
  false
}

///|
/// Lowercased path segments, used for name-based skip classification.
fn segments_lower(path : String) -> Array[String] {
  let out : Array[String] = []
  for segment in path.split("/") {
    out.push(segment.to_owned().to_lower())
  }
  out
}

///|
/// Lowercased final path segment (the file name).
fn file_name_lower(path : String) -> String {
  match path.rev_find("/") {
    Some(i) => path[i + 1:].to_owned().to_lower()
    None => path.to_lower()
  }
}

///|
/// Build artifacts: output directories and compiled object/library suffixes.
fn is_build_artifact(path : String) -> Bool {
  for segment in segments_lower(path) {
    if is_build_dir_name(segment) {
      return true
    }
  }
  let name = file_name_lower(path)
  name.has_suffix(".o") ||
  name.has_suffix(".obj") ||
  name.has_suffix(".class") ||
  name.has_suffix(".pyc") ||
  name.has_suffix(".pyo") ||
  name.has_suffix(".so") ||
  name.has_suffix(".dll") ||
  name.has_suffix(".dylib") ||
  name.has_suffix(".a") ||
  name.has_suffix(".lib") ||
  name.has_suffix(".exe") ||
  name.has_suffix(".wasm") ||
  name.has_suffix(".pdb") ||
  name.has_suffix(".ilk") ||
  name.has_suffix(".gcda") ||
  name.has_suffix(".gcno")
}

///|
/// Directory names that are build output, never source.
fn is_build_dir_name(segment : String) -> Bool {
  match segment {
    "build"
    | "dist"
    | "out"
    | "target"
    | "_build"
    | ".gradle"
    | ".next"
    | ".nuxt"
    | ".cache"
    | "coverage"
    | ".moon" => true
    _ => false
  }
}

///|
/// Whether the path lies inside a dependency directory (any segment).
fn is_in_dependency_dir(path : String) -> Bool {
  for segment in segments_lower(path) {
    match segment {
      "node_modules"
      | "vendor"
      | "third_party"
      | "third-party"
      | ".venv"
      | "venv"
      | "site-packages"
      | ".pnp"
      | "bower_components"
      | "jspm_packages"
      | ".mooncakes" => return true
      _ => ()
    }
  }
  false
}

///|
/// Dependency lock files, matched by final file name.
fn is_lock_file(path : String) -> Bool {
  let name = file_name_lower(path)
  name.has_suffix(".lock") ||
  name.has_suffix(".lockb") ||
  name == "package-lock.json" ||
  name == "npm-shrinkwrap.json" ||
  name == "go.sum"
}

///|
/// Archive containers, matched by extension.
fn is_archive(path : String) -> Bool {
  let name = file_name_lower(path)
  name.has_suffix(".zip") ||
  name.has_suffix(".tar") ||
  name.has_suffix(".gz") ||
  name.has_suffix(".tgz") ||
  name.has_suffix(".bz2") ||
  name.has_suffix(".tbz2") ||
  name.has_suffix(".xz") ||
  name.has_suffix(".txz") ||
  name.has_suffix(".7z") ||
  name.has_suffix(".rar") ||
  name.has_suffix(".jar") ||
  name.has_suffix(".war") ||
  name.has_suffix(".zst") ||
  name.has_suffix(".lz4")
}

///|
/// Media files, matched by extension.
fn is_media(path : String) -> Bool {
  let name = file_name_lower(path)
  name.has_suffix(".png") ||
  name.has_suffix(".jpg") ||
  name.has_suffix(".jpeg") ||
  name.has_suffix(".gif") ||
  name.has_suffix(".bmp") ||
  name.has_suffix(".ico") ||
  name.has_suffix(".webp") ||
  name.has_suffix(".tif") ||
  name.has_suffix(".tiff") ||
  name.has_suffix(".psd") ||
  name.has_suffix(".mp3") ||
  name.has_suffix(".wav") ||
  name.has_suffix(".flac") ||
  name.has_suffix(".aac") ||
  name.has_suffix(".ogg") ||
  name.has_suffix(".oga") ||
  name.has_suffix(".m4a") ||
  name.has_suffix(".mp4") ||
  name.has_suffix(".m4v") ||
  name.has_suffix(".mov") ||
  name.has_suffix(".avi") ||
  name.has_suffix(".mkv") ||
  name.has_suffix(".webm") ||
  name.has_suffix(".wmv") ||
  name.has_suffix(".flv")
}
