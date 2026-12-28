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
impl FileSystem for CountingFs with fn read_file_limited(
  self : CountingFs,
  path : String,
  max_bytes : Int32,
) -> Result[LimitedText, FsError] {
  FileSystem::read_file_limited(self.inner, path, max_bytes)
}

///|
impl FileSystem for CountingFs with fn real_path(
  self : CountingFs,
  path : String,
) -> Result[String, FsError] {
  FileSystem::real_path(self.inner, path)
}

///|
impl FileSystem for CountingFs with fn remove_dir(
  self : CountingFs,
  path : String,
) -> Result[Unit, FsError] {
  FileSystem::remove_dir(self.inner, path)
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

///|
struct FailingPublishFs {
  inner : FakeFileSystem
}

///|
impl FileSystem for FailingPublishFs with fn read_file(
  self : FailingPublishFs,
  path : String,
) -> Result[String, FsError] {
  FileSystem::read_file(self.inner, path)
}

///|
impl FileSystem for FailingPublishFs with fn write_file(
  self : FailingPublishFs,
  path : String,
  content : String,
) -> Result[Unit, FsError] {
  FileSystem::write_file(self.inner, path, content)
}

///|
impl FileSystem for FailingPublishFs with fn list_dir(
  self : FailingPublishFs,
  path : String,
) -> Result[Array[String], FsError] {
  FileSystem::list_dir(self.inner, path)
}

///|
impl FileSystem for FailingPublishFs with fn exists(
  self : FailingPublishFs,
  path : String,
) -> Bool {
  FileSystem::exists(self.inner, path)
}

///|
impl FileSystem for FailingPublishFs with fn mkdir_p(
  self : FailingPublishFs,
  path : String,
) -> Result[Unit, FsError] {
  FileSystem::mkdir_p(self.inner, path)
}

///|
impl FileSystem for FailingPublishFs with fn recover_publish(
  self : FailingPublishFs,
  root : String,
) -> Result[PublishRecoveryView, @session.SessionError] {
  FileSystem::recover_publish(self.inner, root)
}

///|
impl FileSystem for FailingPublishFs with fn publish_artifacts(
  self : FailingPublishFs,
  root : String,
  run_id : String,
  artifacts : Array[@session.PublishArtifact],
  state_relative : String,
) -> Result[PublishReceipt, @session.SessionError] {
  ignore(self)
  ignore(root)
  ignore(run_id)
  ignore(artifacts)
  ignore(state_relative)
  Err(@session.SessionError::InvalidInput("simulated publish failure"))
}

///|
impl FileSystem for FailingPublishFs with fn read_workspace_state(
  self : FailingPublishFs,
  root : String,
) -> Result[@session.WorkspaceState?, @session.SessionError] {
  FileSystem::read_workspace_state(self.inner, root)
}

///|
impl FileSystem for FailingPublishFs with fn read_file_limited(
  self : FailingPublishFs,
  path : String,
  max_bytes : Int32,
) -> Result[LimitedText, FsError] {
  FileSystem::read_file_limited(self.inner, path, max_bytes)
}

///|
impl FileSystem for FailingPublishFs with fn real_path(
  self : FailingPublishFs,
  path : String,
) -> Result[String, FsError] {
  FileSystem::real_path(self.inner, path)
}

///|
impl FileSystem for FailingPublishFs with fn remove_dir(
  self : FailingPublishFs,
  path : String,
) -> Result[Unit, FsError] {
  FileSystem::remove_dir(self.inner, path)
}

///|
fn failing_publish_session() -> @session.Session[
  @spi.FakeGitAccess,
  @spi.RecordingModelProvider,
  @spi.RecordingEmbeddingProvider,
] {
  let caps = @spi.ModelCapabilities::{
    max_input_tokens: 1000,
    max_output_tokens: 500,
    context_window: 1500,
    supports_tools: false,
    supports_structured_output: false,
  }
  let emb = @spi.EmbeddingCapabilities::{
    max_batch_size: 64,
    max_dimensions: 1024,
    supports_normalization: true,
  }
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "moon.mod",
      content: @encoding/utf8.encode(
        "name = \"demo/fail\"\nversion = \"0.1.0\"\n",
      ).to_array(),
    },
    @spi.FakeFile::{
      path: "README.md",
      content: @encoding/utf8.encode("# Demo\n\nPublish failure fixture.\n").to_array(),
    },
  ]
  let mut i = 0
  while i < 5 {
    files.push(@spi.FakeFile::{
      path: "src/a" + i.to_string() + ".mbt",
      content: @encoding/utf8.encode(
        "///|\npub fn a" +
        i.to_string() +
        "() -> Int {\n  " +
        i.to_string() +
        "\n}\n",
      ).to_array(),
    })
    i = i + 1
  }
  let git = match @spi.FakeGitAccess::make(files, None, None) {
    Ok(value) => value
    Err(_) => abort("fixture git")
  }
  let model = @spi.RecordingModelProvider::make(caps, [])
  let embedding = @spi.RecordingEmbeddingProvider::make(emb, [])
  @session.Session::open(
    @session.SessionConfig::make("deterministic", "deterministic", "en"),
    git,
    model,
    embedding,
  )
}

///|
test "generate --json reports artifact failure exit status in run_finished" {
  let session = failing_publish_session()
  let (inner, _files, _dirs) = fake_file_system()
  let fs = FailingPublishFs::{ inner, }
  let (io, out, err) = capturing_stdio()
  let flags = match
    parse_args([
      "mw", "generate", ".", "--out", "wiki", "--model", "deterministic", "--provider",
      "deterministic", "--generator", "deterministic", "--planning", "deterministic",
      "--no-cache", "--source-links", "none", "--json",
    ]) {
    Ok(Command::Generate(f)) => f
    Ok(_) => abort("expected Generate command")
    Err(e) => abort("parse generate: " + e)
  }
  let outcome = run_generate_persist(flags, session, fs, io, default_control())
  assert_true(
    exit_code_of(outcome) == 2,
    msg="publish failure maps to exit 2, got " +
      exit_code_of(outcome).to_string(),
  )
  let mut finished = ""
  for line in out {
    if line.contains("\"run_finished\"") {
      finished = line
    }
  }
  assert_true(
    finished.contains("\"exit_status\":2"),
    msg="run_finished carries the failure exit status: " + finished,
  )
  assert_true(
    !finished.contains("\"exit_status\":0"),
    msg="run_finished never claims success on a failed publish: " + finished,
  )
  let mut saw_error = false
  for line in err {
    if line.contains("simulated publish failure") {
      saw_error = true
    }
  }
  assert_true(saw_error, msg="publish error is surfaced: " + err.join(" | "))
  session.close()
}
