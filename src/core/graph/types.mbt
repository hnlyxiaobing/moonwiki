///|
/// How a package node was recognised.
#derive(Eq, Debug)
pub(all) enum PackageKind {
  /// Recognised from a manifest file located at the node root.
  Manifest
  /// Degraded fallback: a top-level directory used as a scope unit because no
  /// manifest could be recognised anywhere in the snapshot.
  Directory
}

///|
/// Confidence attached to a package node.
///
/// `High` means a manifest was recognised and an entry point was found,
/// `Medium` that a manifest was recognised without an entry point, and `Low`
/// that the node is a degraded directory fallback.
#derive(Eq, Debug)
pub(all) enum Confidence {
  /// Manifest plus entry point.
  High
  /// Manifest without entry point.
  Medium
  /// Degraded directory fallback (no manifest).
  Low
}

///|
/// The role of a detected entry point.
#derive(Eq, Debug)
pub(all) enum EntryKind {
  /// `main` / manifest main field.
  Main
  /// `index`.
  Index
  /// `server`.
  Server
  /// `app`.
  App
  /// `cli` / manifest bin field.
  Cli
}

///|
/// A deterministic entry point of a package.
///
/// `path` is the repository-relative file path exactly as recorded in the
/// snapshot, so it can be used as an evidence path without further mapping.
#derive(Eq, Debug)
pub struct EntryPoint {
  kind : EntryKind
  path : String
}

///|
/// The entry role.
pub fn EntryPoint::kind(self : EntryPoint) -> EntryKind {
  self.kind
}

///|
/// The repository-relative entry file path (as recorded in the snapshot).
pub fn EntryPoint::path(self : EntryPoint) -> String {
  self.path
}

///|
/// One recognised package (or degraded scope unit).
///
/// `root` is the package root, `manifest` names the dialect that produced the
/// node (`None` for degraded directory nodes), `workspace` is the nearest
/// enclosing workspace root when a workspace marker exists, `module_id` is the
/// enclosing MoonBit module name for `moon.mod` / `moon.pkg` packages (all
/// packages of one module share it), and `entry` is the single
/// deterministically chosen entry point.
#derive(Eq, Debug)
pub struct PackageNode {
  root : PackagePath
  kind : PackageKind
  manifest : ManifestKind?
  confidence : Confidence
  entry : EntryPoint?
  workspace : PackagePath?
  module_id : String?
}

///|
/// The package root.
pub fn PackageNode::root(self : PackageNode) -> PackagePath {
  self.root
}

///|
/// Whether the node came from a manifest or a degraded directory fallback.
pub fn PackageNode::kind(self : PackageNode) -> PackageKind {
  self.kind
}

///|
/// The recognised manifest dialect, or `None` for degraded nodes.
pub fn PackageNode::manifest(self : PackageNode) -> ManifestKind? {
  self.manifest
}

///|
/// The node confidence.
pub fn PackageNode::confidence(self : PackageNode) -> Confidence {
  self.confidence
}

///|
/// The detected entry point, if any.
pub fn PackageNode::entry(self : PackageNode) -> EntryPoint? {
  self.entry
}

///|
/// The nearest enclosing workspace root, if a workspace marker applies.
pub fn PackageNode::workspace(self : PackageNode) -> PackagePath? {
  self.workspace
}

///|
/// The enclosing MoonBit module name for `moon.mod` / `moon.pkg` packages.
/// Packages of the same module share this identity; other dialects carry
/// `None`.
pub fn PackageNode::module_id(self : PackageNode) -> String? {
  self.module_id
}

///|
/// A directed internal dependency edge between two recognised packages.
///
/// Only edges whose target is a recognised package in the same snapshot are
/// emitted; duplicate `(from, to)` pairs are collapsed to one edge.
#derive(Eq, Debug)
pub struct DependencyEdge {
  from : PackagePath
  to : PackagePath
}

///|
/// The depending package root.
pub fn DependencyEdge::from(self : DependencyEdge) -> PackagePath {
  self.from
}

///|
/// The depended-on package root.
pub fn DependencyEdge::to(self : DependencyEdge) -> PackagePath {
  self.to
}

///|
/// The number of distinct packages that depend on one package.
#derive(Eq, Debug)
pub struct FanIn {
  root : PackagePath
  count : Int32
}

///|
/// The package root.
pub fn FanIn::root(self : FanIn) -> PackagePath {
  self.root
}

///|
/// The number of distinct incoming dependency edges.
pub fn FanIn::count(self : FanIn) -> Int32 {
  self.count
}

///|
/// A non-fatal anomaly found while analysing a snapshot.
///
/// Warnings never interrupt analysis and never contain timestamps, absolute
/// paths or host-specific data, so repeated runs are equal.
#derive(Eq, Debug)
pub enum GraphWarning {
  /// No manifest was recognised; top-level directories were used instead.
  DegradedScope
  /// The snapshot has no entries at all, so no scope unit can be produced.
  EmptySnapshot
  /// A recognised manifest has no caller-supplied text.
  MissingManifestText(String)
  /// A dependency reference points outside the snapshot or at no recognised
  /// package.
  UnresolvedDependency(String, String)
  /// A package references registry/version dependencies that are not part of
  /// this snapshot; recorded as a per-package count.
  ExternalDependencies(String, Int32)
  /// A recognised manifest could not be parsed for dependencies; the payload is
  /// `(manifest path, reason)`.
  MalformedManifest(String, String)
}

///|
/// A stable machine-readable warning code.
pub fn GraphWarning::code(self : GraphWarning) -> String {
  match self {
    DegradedScope => "degraded_scope"
    EmptySnapshot => "empty_snapshot"
    MissingManifestText(_) => "missing_manifest_text"
    UnresolvedDependency(_, _) => "unresolved_dependency"
    ExternalDependencies(_, _) => "external_dependencies"
    MalformedManifest(_, _) => "malformed_manifest"
  }
}

///|
/// The package or manifest path the warning belongs to, when applicable.
pub fn GraphWarning::path(self : GraphWarning) -> String? {
  match self {
    DegradedScope => None
    EmptySnapshot => None
    MissingManifestText(path) => Some(path)
    UnresolvedDependency(root, _) => Some(root)
    ExternalDependencies(root, _) => Some(root)
    MalformedManifest(path, _) => Some(path)
  }
}

///|
/// A stable, human-readable message for diagnostics.
pub fn GraphWarning::message(self : GraphWarning) -> String {
  match self {
    DegradedScope =>
      "no manifest recognised; degraded to top-level directories with low confidence"
    EmptySnapshot => "snapshot has no entries; no scope unit can be produced"
    MissingManifestText(path) => "manifest text is missing for `" + path + "`"
    UnresolvedDependency(root, reference) =>
      "dependency `" +
      reference +
      "` of `" +
      root +
      "` does not resolve to a recognised package in this snapshot"
    ExternalDependencies(root, count) =>
      count.to_string() +
      " external dependency reference(s) in `" +
      root +
      "` were not turned into internal edges"
    MalformedManifest(path, reason) =>
      "manifest `" + path + "` could not be parsed for dependencies: " + reason
  }
}

///|
/// The structural graph produced from one snapshot.
///
/// All arrays are deterministically ordered: nodes and fan-in by package path
/// (code-unit lexicographic, root first), edges by `(from, to)`, and warnings
/// by traversal order of the sorted nodes.
#derive(Eq, Debug)
pub struct PackageGraph {
  nodes : Array[PackageNode]
  edges : Array[DependencyEdge]
  fan_in : Array[FanIn]
  warnings : Array[GraphWarning]
}

///|
/// Package nodes sorted by root path.
pub fn PackageGraph::nodes(self : PackageGraph) -> ArrayView[PackageNode] {
  self.nodes.clamped_view()
}

///|
/// Dependency edges sorted by `(from, to)`.
pub fn PackageGraph::edges(self : PackageGraph) -> ArrayView[DependencyEdge] {
  self.edges.clamped_view()
}

///|
/// Fan-in counts, one entry per node in node order (including zero counts).
pub fn PackageGraph::fan_in(self : PackageGraph) -> ArrayView[FanIn] {
  self.fan_in.clamped_view()
}

///|
/// Non-fatal anomalies, in deterministic traversal order.
pub fn PackageGraph::warnings(self : PackageGraph) -> ArrayView[GraphWarning] {
  self.warnings.clamped_view()
}

///|
/// Number of package nodes.
pub fn PackageGraph::node_count(self : PackageGraph) -> Int32 {
  self.nodes.length()
}

///|
/// Number of dependency edges.
pub fn PackageGraph::edge_count(self : PackageGraph) -> Int32 {
  self.edges.length()
}

///|
/// Look up a node by exact package root.
pub fn PackageGraph::find_node(
  self : PackageGraph,
  root : PackagePath,
) -> PackageNode? {
  for node in self.nodes {
    if node.root == root {
      return Some(node)
    }
  }
  None
}
