///|
/// A discovered package root together with the manifest that produced it.
priv struct Candidate {
  root : String
  kind : ManifestKind
  manifest_path : String
}

///|
/// A MoonBit module declaration found in the snapshot.
priv struct MoonModule {
  root : String
  name : String
}

///|
/// Deterministic precedence when several manifests share one directory.
fn manifest_precedence(kind : ManifestKind) -> Int32 {
  match kind {
    Cargo => 0
    Npm => 1
    GoMod => 2
    MoonPkg => 3
    MoonMod => 4
    Pyproject => 5
    Maven => 6
    Gradle => 7
    Csproj => 8
    Composer => 9
    Gemfile => 10
    Mix => 11
  }
}

///|
/// The first `count` elements of an array.
fn take_prefix(items : Array[String], count : Int32) -> Array[String] {
  let out : Array[String] = []
  let mut i = 0
  while i < count && i < items.length() {
    out.push(items[i])
    i = i + 1
  }
  out
}

///|
/// Index of the candidate with this root, or `None`.
fn find_candidate_index(candidates : Array[Candidate], root : String) -> Int32? {
  let mut i = 0
  while i < candidates.length() {
    if candidates[i].root == root {
      return Some(i)
    }
    i = i + 1
  }
  None
}

///|
/// Recognise package roots from snapshot entries.
///
/// A manifest deeper than 4 directory levels or below a skipped directory
/// (`node_modules`, `vendor`, `dist`, build output) never creates a package.
/// When several manifests share a directory, `manifest_precedence` decides the
/// dialect stored in the node. The result is sorted by root path.
fn discover_packages(entries : ArrayView[@model.FileEntry]) -> Array[Candidate] {
  let candidates : Array[Candidate] = []
  for entry in entries {
    let path = entry.path().to_string()
    let segments = split_path(path)
    if segments.length() == 0 {
      continue
    }
    let name = segments[segments.length() - 1]
    match ManifestKind::from_file_name(name) {
      Some(kind) => {
        let dir_count = segments.length() - 1
        if dir_count > 4 {
          continue
        }
        if has_skipped_directory(segments, dir_count) {
          continue
        }
        let root = join_path(take_prefix(segments, dir_count))
        match find_candidate_index(candidates, root) {
          Some(index) =>
            if manifest_precedence(kind) <
              manifest_precedence(candidates[index].kind) {
              candidates[index] = Candidate::{
                root,
                kind,
                manifest_path: path,
              }
            }
          None =>
            candidates.push(Candidate::{ root, kind, manifest_path: path, })
        }
      }
      None => ()
    }
  }
  candidates.sort_by(fn(a, b) { compare_path_strings(a.root, b.root) })
  candidates
}

///|
/// Discover the MoonBit module declarations in the snapshot (recognised
/// `moon.mod` / `moon.mod.json` manifests with readable text). Manifests in
/// skipped test/fixture/archive directories never become module identities.
fn discover_moon_modules(texts : ArrayView[ManifestText]) -> Array[MoonModule] {
  let modules : Array[MoonModule] = []
  for manifest in texts {
    let path = manifest.path.to_string()
    let segments = split_path(path)
    if segments.length() == 0 {
      continue
    }
    let name = segments[segments.length() - 1]
    if name != "moon.mod" && name != "moon.mod.json" {
      continue
    }
    let dir_count = segments.length() - 1
    if dir_count > 4 || has_skipped_directory(segments, dir_count) {
      continue
    }
    let root = join_path(take_prefix(segments, dir_count))
    let mut seen = false
    for existing in modules {
      if existing.root == root {
        seen = true
        break
      }
    }
    if seen {
      continue
    }
    match manifest_name(MoonMod, manifest.text) {
      Some(module_name) =>
        if module_name.length() > 0 {
          modules.push(MoonModule::{ root, name: module_name, })
        }
      None => ()
    }
  }
  modules.sort_by(fn(a, b) { compare_path_strings(a.root, b.root) })
  modules
}

///|
/// The nearest enclosing MoonBit module declaration (longest matching root).
fn nearest_moon_module(
  root : String,
  modules : Array[MoonModule],
) -> MoonModule? {
  let mut best : MoonModule? = None
  for moon_mod in modules {
    let inside = if moon_mod.root.length() == 0 {
      true
    } else {
      root == moon_mod.root || root.has_prefix(moon_mod.root + "/")
    }
    if inside {
      match best {
        None => best = Some(moon_mod)
        Some(current) =>
          if moon_mod.root.length() > current.root.length() {
            best = Some(moon_mod)
          }
      }
    }
  }
  best
}

///|
/// The module-qualified package identity used by `moon.pkg` import paths
/// (`<module>/<relative package directory>`; the module root package is just
/// `<module>`).
fn moon_package_identity(root : String, moon_mod : MoonModule) -> String {
  if root == moon_mod.root {
    moon_mod.name
  } else if moon_mod.root.length() == 0 {
    moon_mod.name + "/" + root
  } else {
    moon_mod.name + "/" + root[moon_mod.root.length() + 1:].to_owned()
  }
}

///|
/// Whether a `moon.pkg` import path names a package of a module present in this
/// snapshot, whether or not that package root was recognised.
fn is_snapshot_module_path(path : String, modules : Array[MoonModule]) -> Bool {
  for moon_mod in modules {
    if path == moon_mod.name || path.has_prefix(moon_mod.name + "/") {
      return true
    }
  }
  false
}

///|
/// Detect workspace roots from marker files and Cargo `[workspace]` tables.
///
/// The result is sorted and de-duplicated, so a directory carrying several
/// markers is counted once.
fn detect_workspace_roots(
  entries : ArrayView[@model.FileEntry],
  texts : ArrayView[ManifestText],
) -> Array[String] {
  let roots : Array[String] = []
  for entry in entries {
    let path = entry.path().to_string()
    let segments = split_path(path)
    if segments.length() == 0 {
      continue
    }
    let name = segments[segments.length() - 1]
    let dir_count = segments.length() - 1
    if dir_count > 4 || has_skipped_directory(segments, dir_count) {
      continue
    }
    let root = join_path(take_prefix(segments, dir_count))
    let is_marker = if is_workspace_marker_file(name) {
      true
    } else if name == "Cargo.toml" {
      match find_manifest_text(texts, path) {
        Some(text) => cargo_declares_workspace(text)
        None => false
      }
    } else {
      false
    }
    if is_marker && !contains_string(roots, root) {
      roots.push(root)
    }
  }
  sort_dedup(roots)
}

///|
/// The nearest enclosing workspace root (longest matching marker directory).
fn nearest_workspace(
  root : String,
  workspace_roots : Array[String],
) -> PackagePath? {
  let mut best : String? = None
  for workspace in workspace_roots {
    let inside = if workspace.length() == 0 {
      true
    } else {
      root == workspace || root.has_prefix(workspace + "/")
    }
    if inside {
      match best {
        None => best = Some(workspace)
        Some(current) =>
          if workspace.length() > current.length() {
            best = Some(workspace)
          }
      }
    }
  }
  match best {
    Some(workspace) => Some(package_path_unchecked(workspace))
    None => None
  }
}

///|
/// Build manifest-backed package nodes.
///
/// Entry selection prefers a manifest declaration that exists in the snapshot
/// and falls back to deterministic file naming. Confidence is `High` with an
/// entry point and `Medium` without one.
fn build_nodes(
  candidates : Array[Candidate],
  entries : ArrayView[@model.FileEntry],
  texts : ArrayView[ManifestText],
  workspace_roots : Array[String],
  modules : Array[MoonModule],
) -> Array[PackageNode] {
  let nodes : Array[PackageNode] = []
  for candidate in candidates {
    let declared = match find_manifest_text(texts, candidate.manifest_path) {
      Some(text) =>
        declared_entry(candidate.kind, text, candidate.root, entries)
      None => None
    }
    let entry = match declared {
      Some(point) => Some(point)
      None => detect_entry_by_name(entries, candidate.root)
    }
    let confidence = match entry {
      Some(_) => High
      None => Medium
    }
    let module_id = match candidate.kind {
      MoonPkg | MoonMod =>
        match nearest_moon_module(candidate.root, modules) {
          Some(moon_mod) => Some(moon_mod.name)
          None => None
        }
      _ => None
    }
    nodes.push(PackageNode::{
      root: package_path_unchecked(candidate.root),
      kind: Manifest,
      manifest: Some(candidate.kind),
      confidence,
      entry,
      workspace: nearest_workspace(candidate.root, workspace_roots),
      module_id,
    })
  }
  nodes
}

///|
/// Scope units used when no manifest can be recognised: the top-level
/// directories of the snapshot. A snapshot with only root-level files degrades
/// to the repository root itself, and an empty snapshot yields no unit.
fn top_level_scopes(entries : ArrayView[@model.FileEntry]) -> Array[String] {
  let scopes : Array[String] = []
  let mut has_root_files = false
  for entry in entries {
    let segments = split_path(entry.path().to_string())
    if segments.length() < 2 {
      has_root_files = true
      continue
    }
    let top = segments[0]
    if is_skipped_segment(top) {
      continue
    }
    if !contains_string(scopes, top) {
      scopes.push(top)
    }
  }
  let sorted = sort_dedup(scopes)
  if sorted.length() == 0 && has_root_files {
    sorted.push("")
  }
  sorted
}

///|
/// Build degraded directory nodes with `Low` confidence.
fn build_degraded_nodes(
  scopes : Array[String],
  entries : ArrayView[@model.FileEntry],
  workspace_roots : Array[String],
) -> Array[PackageNode] {
  let nodes : Array[PackageNode] = []
  for scope in scopes {
    nodes.push(PackageNode::{
      root: package_path_unchecked(scope),
      kind: Directory,
      manifest: None,
      confidence: Low,
      entry: detect_entry_by_name(entries, scope),
      workspace: nearest_workspace(scope, workspace_roots),
      module_id: None,
    })
  }
  nodes
}

///|
/// Count distinct incoming edges per node, in node order (zero included).
fn compute_fan_in(
  nodes : Array[PackageNode],
  edges : Array[DependencyEdge],
) -> Array[FanIn] {
  let fan_in : Array[FanIn] = []
  for node in nodes {
    let mut count : Int32 = 0
    for edge in edges {
      if edge.to == node.root {
        count = count + 1
      }
    }
    fan_in.push(FanIn::{ root: node.root, count, })
  }
  fan_in
}

///|
/// Analyse a snapshot into a deterministic package graph.
///
/// Recognition uses only the snapshot inventory and caller-supplied manifest
/// text; nothing is read from the file system, environment or clock. When no
/// manifest is recognised the result degrades to top-level directory scope
/// units with `Low` confidence and a `DegradedScope` warning, so an
/// unrecognised repository never yields a silent empty graph.
///
/// Package roots, entry points, dependency edges, fan-in counts and warnings
/// are all stable across repeated calls with equal input.
pub fn analyze(input : GraphInput) -> PackageGraph {
  let snapshot = input.snapshot
  let entries = snapshot.entries()
  let texts = input.manifests()
  let workspace_roots = detect_workspace_roots(entries, texts)
  let candidates = discover_packages(entries)
  if candidates.length() == 0 {
    let scopes = top_level_scopes(entries)
    let nodes = build_degraded_nodes(scopes, entries, workspace_roots)
    let warnings : Array[GraphWarning] = []
    if snapshot.entry_count() == 0 {
      warnings.push(EmptySnapshot)
    } else {
      warnings.push(DegradedScope)
    }
    let edges : Array[DependencyEdge] = []
    return PackageGraph::{
      nodes,
      edges,
      fan_in: compute_fan_in(nodes, edges),
      warnings,
    }
  }
  let modules = discover_moon_modules(texts)
  let nodes = build_nodes(candidates, entries, texts, workspace_roots, modules)
  let roots : Array[String] = []
  for candidate in candidates {
    roots.push(candidate.root)
  }
  let names = build_name_map(candidates, nodes, texts, modules)
  let warnings : Array[GraphWarning] = []
  let edges = build_edges(
    candidates, nodes, texts, roots, names, modules, warnings,
  )
  PackageGraph::{
    nodes,
    edges,
    fan_in: compute_fan_in(nodes, edges),
    warnings,
  }
}

///|
/// Manifest-bearing directories that package recognition deliberately skips
/// (test, fixture, example, build-output and archive directories), sorted by
/// root. Each pair is `(root, reason)`; the entry layer records them as
/// explicit scope exclusions so skipped fixture packages are never silently
/// dropped from the scope explanation.
pub fn skipped_package_manifests(
  snapshot : @model.Snapshot,
) -> Array[(String, String)] {
  let roots : Array[String] = []
  for entry in snapshot.entries() {
    let path = entry.path().to_string()
    let segments = split_path(path)
    if segments.length() == 0 {
      continue
    }
    let name = segments[segments.length() - 1]
    match ManifestKind::from_file_name(name) {
      None => ()
      Some(_) => {
        let dir_count = segments.length() - 1
        if dir_count <= 4 && has_skipped_directory(segments, dir_count) {
          let root = join_path(take_prefix(segments, dir_count))
          if !contains_string(roots, root) {
            roots.push(root)
          }
        }
      }
    }
  }
  let sorted = sort_dedup(roots)
  let out : Array[(String, String)] = []
  for root in sorted {
    out.push(
      (root, "test/fixture/archive directory excluded from package recognition"),
    )
  }
  out
}
