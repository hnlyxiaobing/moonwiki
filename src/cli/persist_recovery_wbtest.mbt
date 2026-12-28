///|
struct RecoverBlockedFs {
  inner : FakeFileSystem
  reason : String
}

///|
impl FileSystem for RecoverBlockedFs with fn read_file(
  self : RecoverBlockedFs,
  path : String,
) -> Result[String, FsError] {
  FileSystem::read_file(self.inner, path)
}

///|
impl FileSystem for RecoverBlockedFs with fn read_file_limited(
  self : RecoverBlockedFs,
  path : String,
  max_bytes : Int32,
) -> Result[LimitedText, FsError] {
  FileSystem::read_file_limited(self.inner, path, max_bytes)
}

///|
impl FileSystem for RecoverBlockedFs with fn real_path(
  self : RecoverBlockedFs,
  path : String,
) -> Result[String, FsError] {
  FileSystem::real_path(self.inner, path)
}

///|
impl FileSystem for RecoverBlockedFs with fn remove_dir(
  self : RecoverBlockedFs,
  path : String,
) -> Result[Unit, FsError] {
  FileSystem::remove_dir(self.inner, path)
}

///|
impl FileSystem for RecoverBlockedFs with fn write_file(
  self : RecoverBlockedFs,
  path : String,
  content : String,
) -> Result[Unit, FsError] {
  FileSystem::write_file(self.inner, path, content)
}

///|
impl FileSystem for RecoverBlockedFs with fn list_dir(
  self : RecoverBlockedFs,
  path : String,
) -> Result[Array[String], FsError] {
  FileSystem::list_dir(self.inner, path)
}

///|
impl FileSystem for RecoverBlockedFs with fn exists(
  self : RecoverBlockedFs,
  path : String,
) -> Bool {
  FileSystem::exists(self.inner, path)
}

///|
impl FileSystem for RecoverBlockedFs with fn mkdir_p(
  self : RecoverBlockedFs,
  path : String,
) -> Result[Unit, FsError] {
  FileSystem::mkdir_p(self.inner, path)
}

///|
impl FileSystem for RecoverBlockedFs with fn recover_publish(
  self : RecoverBlockedFs,
  root : String,
) -> Result[PublishRecoveryView, @session.SessionError] {
  let _ = root
  Ok(PublishRecoveryView::{
    warnings: ["recovery warning: evidence preserved"],
    full_rebuild_required: Some(self.reason),
  })
}

///|
impl FileSystem for RecoverBlockedFs with fn publish_artifacts(
  self : RecoverBlockedFs,
  root : String,
  run_id : String,
  artifacts : Array[@session.PublishArtifact],
  state_relative : String,
) -> Result[PublishReceipt, @session.SessionError] {
  FileSystem::publish_artifacts(
    self.inner,
    root,
    run_id,
    artifacts,
    state_relative,
  )
}

///|
impl FileSystem for RecoverBlockedFs with fn read_workspace_state(
  self : RecoverBlockedFs,
  root : String,
) -> Result[@session.WorkspaceState?, @session.SessionError] {
  FileSystem::read_workspace_state(self.inner, root)
}

///|
test "BUG-015: CLI publish recovery fails closed before any generation or state write" {
  let (inner, files, _dirs) = fake_file_system()
  let fs = RecoverBlockedFs::{ inner, reason: "targets match neither digest", }
  let (io, out, err) = capturing_stdio()
  let outcome = recover_workspace_seam(fs, ".", io)
  match outcome {
    Ok(_) => fail("FullRebuildRequired must not be treated as recovered")
    Err(c) => {
      assert_eq(exit_code_of(c), 8, msg="internal fail-closed exit code")
      assert_true(
        cw_lines_contain(
          err, "publish recovery requires a full rebuild (state preserved)",
        ),
        msg=err.join(" | "),
      )
      assert_true(
        cw_lines_contain(err, "targets match neither digest"),
        msg="reason preserved: " + err.join(" | "),
      )
    }
  }
  assert_true(
    cw_lines_contain(err, "warning: recovery warning: evidence preserved"),
    msg="recovery warnings still surfaced",
  )
  assert_eq(out.length(), 0)
  let (session, model) = wmcp_session()
  let flags = match
    parse_args([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible",
    ]) {
    Ok(Generate(f)) => f
    _ => abort("expected Generate flags")
  }
  let (io2, _out2, err2) = capturing_stdio()
  let blocked = run_generate_persist_at(
    flags,
    session,
    fs,
    io2,
    default_control(),
    ".",
  )
  assert_eq(
    exit_code_of(blocked),
    8,
    msg="generate stops with exit 8 on full-rebuild recovery: " +
      err2.join(" | "),
  )
  assert_eq(
    model.recorded_count(),
    0,
    msg="no model call happens after a blocked recovery",
  )
  assert_eq(files.length(), 0, msg="no artifact or state is written")
  session.close()
}
