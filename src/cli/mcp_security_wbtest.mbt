///|
struct McpEscapeFs {
  inner : FakeFileSystem
  real_map : Array[(String, String)]
  read_calls : Array[String]
}

///|
impl FileSystem for McpEscapeFs with fn read_file(
  self : McpEscapeFs,
  path : String,
) -> Result[String, FsError] {
  FileSystem::read_file(self.inner, path)
}

///|
impl FileSystem for McpEscapeFs with fn read_file_limited(
  self : McpEscapeFs,
  path : String,
  max_bytes : Int32,
) -> Result[LimitedText, FsError] {
  self.read_calls.push(path)
  FileSystem::read_file_limited(self.inner, path, max_bytes)
}

///|
impl FileSystem for McpEscapeFs with fn real_path(
  self : McpEscapeFs,
  path : String,
) -> Result[String, FsError] {
  for pair in self.real_map {
    if pair.0 == path {
      return Ok(pair.1)
    }
  }
  FileSystem::real_path(self.inner, path)
}

///|
impl FileSystem for McpEscapeFs with fn remove_dir(
  self : McpEscapeFs,
  path : String,
) -> Result[Unit, FsError] {
  FileSystem::remove_dir(self.inner, path)
}

///|
impl FileSystem for McpEscapeFs with fn write_file(
  self : McpEscapeFs,
  path : String,
  content : String,
) -> Result[Unit, FsError] {
  FileSystem::write_file(self.inner, path, content)
}

///|
impl FileSystem for McpEscapeFs with fn list_dir(
  self : McpEscapeFs,
  path : String,
) -> Result[Array[String], FsError] {
  FileSystem::list_dir(self.inner, path)
}

///|
impl FileSystem for McpEscapeFs with fn exists(
  self : McpEscapeFs,
  path : String,
) -> Bool {
  FileSystem::exists(self.inner, path)
}

///|
impl FileSystem for McpEscapeFs with fn mkdir_p(
  self : McpEscapeFs,
  path : String,
) -> Result[Unit, FsError] {
  FileSystem::mkdir_p(self.inner, path)
}

///|
impl FileSystem for McpEscapeFs with fn recover_publish(
  self : McpEscapeFs,
  root : String,
) -> Result[PublishRecoveryView, @session.SessionError] {
  FileSystem::recover_publish(self.inner, root)
}

///|
impl FileSystem for McpEscapeFs with fn publish_artifacts(
  self : McpEscapeFs,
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
impl FileSystem for McpEscapeFs with fn read_workspace_state(
  self : McpEscapeFs,
  root : String,
) -> Result[@session.WorkspaceState?, @session.SessionError] {
  FileSystem::read_workspace_state(self.inner, root)
}

///|
fn msec_args(path : String) -> McpReadArgs {
  McpReadArgs::{ path, start_line: None, end_line: None, member_id: None, }
}

///|
test "mcp_read_file_slice denies realpath escapes and prefix siblings before reading" {
  let (inner, files, _dirs) = fake_file_system()
  files.push(("wiki/ok.md", "# Ok\n\nsafe\n"))
  files.push(("wiki/too-large.md", "0123456789abcdef\n"))
  files.push((".git/secret.md", "SECRET_GIT\n"))
  let fs = McpEscapeFs::{
    inner,
    real_map: [
      ("wiki", "/repo/wiki"),
      ("wiki/ok.md", "/repo/wiki/ok.md"),
      ("wiki/too-large.md", "/repo/wiki/too-large.md"),
      ("wiki/link.md", "/outside/secret.md"),
      ("wiki/../secret.md", "/repo/wiki/../secret.md"),
      ("wiki2/escape.md", "/repo/wiki2/escape.md"),
    ],
    read_calls: [],
  }
  assert_true(
    mcp_path_within_root("/repo/wiki/ok.md", "/repo/wiki"),
    msg="child inside root",
  )
  assert_false(
    mcp_path_within_root("/repo/wiki2/escape.md", "/repo/wiki"),
    msg="prefix sibling is outside",
  )
  assert_false(
    mcp_path_within_root("/repo/wiki/../secret.md", "/repo/wiki"),
    msg="dotdot escape is outside",
  )
  match
    mcp_read_file_slice(
      msec_args("wiki/link.md"),
      "wiki/link.md",
      "wiki/link.md",
      None,
      fs,
      "wiki",
    ) {
    ToolErr(message) => {
      assert_true(message.contains("access denied"), msg=message)
      assert_false(
        message.contains("secret"),
        msg="no outside path echoed: " + message,
      )
    }
    ToolOk(_) => fail("junction escape must be denied")
  }
  assert_eq(fs.read_calls.length(), 0, msg="outside file is never read")
  match
    mcp_read_file_slice(
      msec_args("wiki2/escape.md"),
      "wiki2/escape.md",
      "wiki2/escape.md",
      None,
      fs,
      "wiki",
    ) {
    ToolErr(message) =>
      assert_true(message.contains("access denied"), msg=message)
    ToolOk(_) => fail("prefix sibling escape must be denied")
  }
  match
    mcp_read_file_slice(
      msec_args("wiki/ok.md"),
      "wiki/ok.md",
      "wiki/ok.md",
      None,
      fs,
      "wiki",
    ) {
    ToolOk(text) => assert_true(text.contains("safe"), msg=text)
    ToolErr(message) => fail("inside file must be readable: " + message)
  }
  match
    mcp_read_file_slice(
      msec_args("wiki/too-large.md"),
      "wiki/too-large.md",
      "wiki/too-large.md",
      None,
      fs,
      "wiki",
    ) {
    ToolOk(text) =>
      assert_true(text.contains("0123456789"), msg="small file body returned")
    ToolErr(message) => fail("unexpected bounded read error: " + message)
  }
}

///|
test "bounded reads reject exactly over the limit and accept the boundary" {
  let (fs, files, _dirs) = fake_file_system()
  files.push(("exact.txt", "12345"))
  files.push(("over.txt", "123456"))
  let exact = match FileSystem::read_file_limited(fs, "exact.txt", 5) {
    Ok(value) => value
    Err(_) => fail("exact boundary read failed")
  }
  assert_false(exact.truncated, msg="boundary is not truncated")
  assert_eq(exact.text, "12345")
  assert_eq(exact.size, 5L)
  let over = match FileSystem::read_file_limited(fs, "over.txt", 5) {
    Ok(value) => value
    Err(_) => fail("over-limit read should report truncated metadata")
  }
  assert_true(over.truncated, msg="max+1 is truncated")
  assert_eq(over.text, "")
  assert_eq(over.size, 6L)
  match FileSystem::read_file_limited(fs, "missing.txt", 5) {
    Err(NotFound) => ()
    _ => fail("missing bounded read must be NotFound")
  }
}

///|
#cfg(platform="windows")
async fn msec_make_dir_link_fallback(link : String, target : String) -> Bool {
  let win_link = link.replace_all(old="/", new="\\")
  let win_target = target.replace_all(old="/", new="\\")
  let result = @process.run(
    "cmd.exe",
    ["/c", "mklink", "/J", win_link, win_target],
    inherit_env=true,
    stdin=Empty,
    stdout=Collect,
    stderr=Collect,
  )
  result.exit_code == 0
}

///|
#cfg(not(platform="windows"))
async fn msec_make_dir_link_fallback(link : String, target : String) -> Bool {
  let result = @process.run(
    "ln",
    ["-s", target, link],
    inherit_env=true,
    stdin=Empty,
    stdout=Collect,
    stderr=Collect,
  )
  result.exit_code == 0
}

///|
async fn msec_make_dir_link(link : String, target : String) -> Bool {
  @fs.symlink(target~, link) catch {
    _ => return msec_make_dir_link_fallback(link, target)
  }
  true
}

///|
async test "real filesystem real_path and mcp read reject junction and symlink escapes" {
  let root = @fs.tmpdir(prefix="moonwiki-mcp-link-")
  defer @fs.remove(root, recursive=true, allow_missing=true)
  let wiki = root + "/wiki"
  let outside = root + "/outside"
  @fs.mkdir(wiki, recursive=true) catch {
    err => fail("mkdir wiki: " + err.to_string())
  }
  @fs.mkdir(outside, recursive=true) catch {
    err => fail("mkdir outside: " + err.to_string())
  }
  @fs.write_text(wiki + "/ok.md", "# Ok\n") catch {
    err => fail("write ok: " + err.to_string())
  }
  @fs.write_text(outside + "/secret.md", "SECRET_OUTSIDE\n") catch {
    err => fail("write secret: " + err.to_string())
  }
  let link = wiki + "/escape"
  assert_true(
    msec_make_dir_link(link, outside),
    msg="directory link fixture could not be created",
  )
  let rfs = real_file_system()
  match FileSystem::real_path(rfs, link + "/secret.md") {
    Ok(resolved) =>
      assert_true(
        resolved.contains("outside"),
        msg="real_path resolves the link target: " + resolved,
      )
    Err(_) => fail("real_path failed on linked file")
  }
  match
    mcp_read_file_slice(
      msec_args("wiki/escape/secret.md"),
      "wiki/escape/secret.md",
      link + "/secret.md",
      None,
      rfs,
      wiki,
    ) {
    ToolErr(message) => {
      assert_true(message.contains("access denied"), msg=message)
      assert_false(message.contains("SECRET"), msg="secret content never read")
    }
    ToolOk(_) =>
      fail("junction/symlink escape must be denied on real filesystem")
  }
  match
    mcp_read_file_slice(
      msec_args("wiki/ok.md"),
      "wiki/ok.md",
      wiki + "/ok.md",
      None,
      rfs,
      wiki,
    ) {
    ToolOk(text) => assert_true(text.contains("# Ok"), msg=text)
    ToolErr(message) => fail("regular wiki file must stay readable: " + message)
  }
  let limited = match FileSystem::read_file_limited(rfs, wiki + "/ok.md", 4) {
    Ok(value) => value
    Err(_) => fail("bounded read of regular file failed")
  }
  assert_true(limited.truncated, msg="real bounded read truncates over max")
  assert_eq(limited.size, 5L)
  let full = match FileSystem::read_file_limited(rfs, wiki + "/ok.md", 1024) {
    Ok(value) => value
    Err(_) => fail("bounded read under max failed")
  }
  assert_false(full.truncated, msg="under limit is not truncated")
  assert_true(full.text.contains("# Ok"), msg=full.text)
}
