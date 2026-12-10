///|
/// Manifest text supplied by the caller for one repository-relative path.
///
/// This package never reads the file system; the caller (typically the
/// platform inventory layer) provides the text, and a missing text is reported
/// as a `GraphWarning` rather than an error.
#derive(Eq, Debug)
pub struct ManifestText {
  path : @model.RepoPath
  text : String
}

///|
/// Pair a manifest path with its text. The path is already validated by
/// `RepoPath::parse`; the text is stored verbatim.
pub fn ManifestText::make(
  path : @model.RepoPath,
  text : String,
) -> ManifestText {
  ManifestText::{ path, text, }
}

///|
/// The manifest path.
pub fn ManifestText::path(self : ManifestText) -> @model.RepoPath {
  self.path
}

///|
/// The manifest text.
pub fn ManifestText::text(self : ManifestText) -> String {
  self.text
}

///|
/// The complete, pure input of graph analysis.
///
/// The snapshot supplies the file inventory; `manifests` maps manifest paths
/// to text. Construction sorts manifests by path and rejects duplicate paths,
/// so downstream lookups and warnings are deterministic.
#derive(Eq, Debug)
pub struct GraphInput {
  snapshot : @model.Snapshot
  manifests : Array[ManifestText]
}

///|
/// Build a graph input. Manifests are copied, sorted by path (case-sensitive
/// code-unit order) and validated to be unique; the caller's array is not
/// mutated.
pub fn GraphInput::make(
  snapshot : @model.Snapshot,
  manifests : Array[ManifestText],
) -> Result[GraphInput, GraphError] {
  let sorted = manifests.copy()
  sorted.sort_by(fn(a, b) { a.path.compare(b.path) })
  let mut i = 1
  while i < sorted.length() {
    if sorted[i].path == sorted[i - 1].path {
      return Err(DuplicateManifestPath(sorted[i].path.to_string()))
    }
    i = i + 1
  }
  Ok(GraphInput::{ snapshot, manifests: sorted, })
}

///|
/// The snapshot under analysis.
pub fn GraphInput::snapshot(self : GraphInput) -> @model.Snapshot {
  self.snapshot
}

///|
/// Caller-supplied manifest texts, sorted by path.
pub fn GraphInput::manifests(self : GraphInput) -> ArrayView[ManifestText] {
  self.manifests.clamped_view()
}
