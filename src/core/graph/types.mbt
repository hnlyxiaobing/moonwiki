///|
#derive(Eq, Debug)
pub(all) enum PackageKind {
  Manifest
  Directory
}

///|
#derive(Eq, Debug)
pub(all) enum Confidence {
  High
  Medium
  Low
}

///|
#derive(Eq, Debug)
pub(all) enum EntryKind {
  Main
  Index
  Server
  App
  Cli
}

///|
#derive(Eq, Debug)
pub struct EntryPoint {
  kind : EntryKind
  path : String
}

///|
pub fn EntryPoint::kind(self : EntryPoint) -> EntryKind {
  self.kind
}

///|
pub fn EntryPoint::path(self : EntryPoint) -> String {
  self.path
}

///|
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
pub fn PackageNode::root(self : PackageNode) -> PackagePath {
  self.root
}

///|
pub fn PackageNode::kind(self : PackageNode) -> PackageKind {
  self.kind
}

///|
pub fn PackageNode::manifest(self : PackageNode) -> ManifestKind? {
  self.manifest
}

///|
pub fn PackageNode::confidence(self : PackageNode) -> Confidence {
  self.confidence
}

///|
pub fn PackageNode::entry(self : PackageNode) -> EntryPoint? {
  self.entry
}

///|
pub fn PackageNode::workspace(self : PackageNode) -> PackagePath? {
  self.workspace
}

///|
pub fn PackageNode::module_id(self : PackageNode) -> String? {
  self.module_id
}

///|
#derive(Eq, Debug)
pub struct DependencyEdge {
  from : PackagePath
  to : PackagePath
}

///|
pub fn DependencyEdge::from(self : DependencyEdge) -> PackagePath {
  self.from
}

///|
pub fn DependencyEdge::to(self : DependencyEdge) -> PackagePath {
  self.to
}

///|
#derive(Eq, Debug)
pub struct FanIn {
  root : PackagePath
  count : Int32
}

///|
pub fn FanIn::root(self : FanIn) -> PackagePath {
  self.root
}

///|
pub fn FanIn::count(self : FanIn) -> Int32 {
  self.count
}

///|
#derive(Eq, Debug)
pub enum GraphWarning {
  DegradedScope
  EmptySnapshot
  MissingManifestText(String)
  UnresolvedDependency(String, String)
  ExternalDependencies(String, Int32)
  MalformedManifest(String, String)
}

///|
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
#derive(Eq, Debug)
pub struct PackageGraph {
  nodes : Array[PackageNode]
  edges : Array[DependencyEdge]
  fan_in : Array[FanIn]
  warnings : Array[GraphWarning]
}

///|
pub fn PackageGraph::nodes(self : PackageGraph) -> ArrayView[PackageNode] {
  self.nodes.clamped_view()
}

///|
pub fn PackageGraph::edges(self : PackageGraph) -> ArrayView[DependencyEdge] {
  self.edges.clamped_view()
}

///|
pub fn PackageGraph::fan_in(self : PackageGraph) -> ArrayView[FanIn] {
  self.fan_in.clamped_view()
}

///|
pub fn PackageGraph::warnings(self : PackageGraph) -> ArrayView[GraphWarning] {
  self.warnings.clamped_view()
}

///|
pub fn PackageGraph::node_count(self : PackageGraph) -> Int32 {
  self.nodes.length()
}

///|
pub fn PackageGraph::edge_count(self : PackageGraph) -> Int32 {
  self.edges.length()
}

///|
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
