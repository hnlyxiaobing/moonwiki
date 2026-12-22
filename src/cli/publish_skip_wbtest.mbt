// Whitebox tests for the ADR-033 Phase 1 publish write-skip optimization.

///|
struct CountingFs {
  inner : FakeFileSystem
  publish_counts : Array[Int32]
  published_paths : Array[String]
}

///|
impl FileSystem for CountingFs with fn read_file(
  self : CountingFs,
  path : String,
) -> Result[String, FsError] {
  FileSystem::read_file(self.inner, path)
}

///|
impl FileSystem for CountingFs with fn write_file(
  self : CountingFs,
  path : String,
  content : String,
) -> Result[Unit, FsError] {
  FileSystem::write_file(self.inner, path, content)
}

///|
impl FileSystem for CountingFs with fn list_dir(
  self : CountingFs,
  path : String,
) -> Result[Array[String], FsError] {
  FileSystem::list_dir(self.inner, path)
}

///|
impl FileSystem for CountingFs with fn exists(self : CountingFs, path : String) -> Bool {
  FileSystem::exists(self.inner, path)
}

///|
impl FileSystem for CountingFs with fn mkdir_p(self : CountingFs, path : String) -> Result[
  Unit,
  FsError,
] {
  FileSystem::mkdir_p(self.inner, path)
}

///|
impl FileSystem for CountingFs with fn recover_publish(
  self : CountingFs,
  root : String,
) -> Result[PublishRecoveryView, @session.SessionError] {
  FileSystem::recover_publish(self.inner, root)
}

///|
impl FileSystem for CountingFs with fn publish_artifacts(
  self : CountingFs,
  root : String,
  run_id : String,
  artifacts : Array[@session.PublishArtifact],
  state_relative : String,
) -> Result[PublishReceipt, @session.SessionError] {
  self.publish_counts.push(artifacts.length())
  for artifact in artifacts {
    self.published_paths.push(artifact.relative)
  }
  FileSystem::publish_artifacts(
    self.inner,
    root,
    run_id,
    artifacts,
    state_relative,
  )
}

///|
impl FileSystem for CountingFs with fn read_workspace_state(
  self : CountingFs,
  root : String,
) -> Result[@session.WorkspaceState?, @session.SessionError] {
  FileSystem::read_workspace_state(self.inner, root)
}

///|
test "publish seam skips byte-identical artifacts and always keeps state" {
  let (inner, _files, _dirs) = fake_file_system()
  let _ = FileSystem::write_file(inner, "wiki/a.md", "same bytes")
  let _ = FileSystem::write_file(inner, ".moonwiki/state.json", "same state")
  let fs = CountingFs::{ inner, publish_counts: [], published_paths: [], }
  let (io, _out, _err) = capturing_stdio()
  let artifacts : Array[@session.PublishArtifact] = [
    @session.PublishArtifact::{ relative: "wiki/a.md", content: "same bytes", },
    @session.PublishArtifact::{ relative: "wiki/b.md", content: "new bytes", },
    @session.PublishArtifact::{
      relative: ".moonwiki/state.json",
      content: "same state",
    },
  ]
  let result = publish_artifacts_seam(
    fs, ".", "run-skip", artifacts, ".moonwiki/state.json", io,
  )
  match result {
    Ok(_) => ()
    Err(_) => abort("publish seam succeeds")
  }
  assert_eq(fs.publish_counts[0], 2)
  assert_eq(fs.published_paths.length(), 2)
  assert_eq(fs.published_paths[0], "wiki/b.md")
  assert_eq(fs.published_paths[1], ".moonwiki/state.json")
}

///|
test "publish seam writes changed bytes for a previously identical page" {
  let (inner, _files, _dirs) = fake_file_system()
  let _ = FileSystem::write_file(inner, "wiki/a.md", "old bytes")
  let fs = CountingFs::{ inner, publish_counts: [], published_paths: [], }
  let (io, _out, _err) = capturing_stdio()
  let artifacts : Array[@session.PublishArtifact] = [
    @session.PublishArtifact::{ relative: "wiki/a.md", content: "new bytes", },
    @session.PublishArtifact::{
      relative: ".moonwiki/state.json",
      content: "state",
    },
  ]
  let result = publish_artifacts_seam(
    fs, ".", "run-change", artifacts, ".moonwiki/state.json", io,
  )
  match result {
    Ok(_) => ()
    Err(_) => abort("publish seam succeeds")
  }
  assert_eq(fs.publish_counts[0], 2)
}
