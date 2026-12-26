///|
#derive(Eq, Debug)
pub struct ManifestText {
  path : @model.RepoPath
  text : String
}

///|
pub fn ManifestText::make(
  path : @model.RepoPath,
  text : String,
) -> ManifestText {
  ManifestText::{ path, text, }
}

///|
pub fn ManifestText::path(self : ManifestText) -> @model.RepoPath {
  self.path
}

///|
pub fn ManifestText::text(self : ManifestText) -> String {
  self.text
}

///|
#derive(Eq, Debug)
pub struct GraphInput {
  snapshot : @model.Snapshot
  manifests : Array[ManifestText]
}

///|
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
pub fn GraphInput::snapshot(self : GraphInput) -> @model.Snapshot {
  self.snapshot
}

///|
pub fn GraphInput::manifests(self : GraphInput) -> ArrayView[ManifestText] {
  self.manifests.clamped_view()
}
