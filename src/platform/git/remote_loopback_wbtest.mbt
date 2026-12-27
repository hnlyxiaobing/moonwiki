///|
fn rl_unwrap_fs(result : Result[Unit, @spi.SpiError], label : String) -> Unit {
  match result {
    Ok(_) => ()
    Err(e) => abort(label + ": " + e.message())
  }
}

///|
async fn rl_serve_file(
  bare : String,
  request : @http.RequestHeader,
  conn : @http.ServerConnection,
  expected_auth : String,
  auth_ok : Array[Bool],
  challenges : Array[Int32],
) -> Unit {
  let auth = match request.headers.get("authorization") {
    Some(value) => value
    None => request.headers.get("Authorization").unwrap_or("")
  }
  if auth != expected_auth {
    challenges[0] = challenges[0] + 1
    conn.send_response(401, "Unauthorized", extra_headers={
      "WWW-Authenticate": "Basic realm=\"loopback\"",
    })
    conn.end_response()
    return
  }
  auth_ok[0] = true
  let path = match request.path.find("?") {
    Some(index) => request.path[:index].to_owned()
    None => request.path
  }
  let prefix = "/remote.git/"
  if !path.has_prefix(prefix) {
    conn.send_response(404, "Not Found")
    conn.end_response()
    return
  }
  let rel = path[prefix.length():].to_owned()
  if rel.length() == 0 || rel.contains("..") {
    conn.send_response(404, "Not Found")
    conn.end_response()
    return
  }
  let bytes = @fs.read_binary(bare + "/" + rel) catch {
    _ => {
      conn.send_response(404, "Not Found")
      conn.end_response()
      return
    }
  }
  conn.send_response(200, "OK", extra_headers={
    "Content-Type": "application/octet-stream",
  })
  conn.write(bytes) catch {
    _ => ()
  }
  conn.end_response()
}

///|
async test "loopback HTTP git clone authenticates via askpass without argv leak" {
  let root = wfresh_root("loopback-http")
  let work = root + "/work"
  let bare = root + "/remote.git"
  let clone = root + "/clone"
  wgit_ok(["init", "--quiet", "--bare", "-b", "main", bare])
  wgit_ok(["init", "--quiet", "-b", "main", work])
  wwrite(work + "/README.md", "# loopback\n")
  wgit_ok(["-C", work, "add", "README.md"])
  wgit_ok([
    "-C", work, "-c", "user.name=mw", "-c", "user.email=mw@example.com", "commit",
    "--quiet", "-m", "one",
  ])
  wgit_ok(["-C", work, "push", "--quiet", bare, "main"])
  wgit_ok(["--git-dir", bare, "update-server-info"])
  let token = "loopback-token"
  let expected_auth = "Basic eC1hY2Nlc3MtdG9rZW46bG9vcGJhY2stdG9rZW4="
  let auth_ok : Array[Bool] = [false]
  let challenges : Array[Int32] = [0]
  let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
  let port = server.local_addr().port
  let empty_conf = root + "/empty.gitconfig"
  rl_unwrap_fs(fs_write_file(empty_conf, ""), "empty config")
  let askpass = root + "/" + askpass_file_name()
  rl_unwrap_fs(
    fs_write_file(askpass, remote_askpass_script_source()),
    "askpass helper",
  )
  rl_unwrap_fs(fs_make_private_executable(askpass), "askpass chmod")
  let url = "http://127.0.0.1:" + port.to_string() + "/remote.git"
  @async.with_task_group(async fn(group) {
    group.spawn_bg(no_wait=true, async fn() {
      server.run_forever(async fn(request, conn) {
        rl_serve_file(bare, request, conn, expected_auth, auth_ok, challenges)
      })
    })
    let result = @process.run(
      "git",
      ["clone", "--quiet", url, clone],
      extra_env={
        "GIT_ASKPASS": askpass,
        "MOONWIKI_GIT_USERNAME": "x-access-token",
        "MOONWIKI_GIT_SECRET": token,
        "GIT_CONFIG_GLOBAL": empty_conf,
        "GIT_CONFIG_SYSTEM": empty_conf,
        "GIT_TERMINAL_PROMPT": "0",
        "GIT_ALLOW_PROTOCOL": "http",
      },
      inherit_env=true,
      stdin=Empty,
      stdout=Collect,
      stderr=Collect,
    )
    let stdout = result.stdout_text() catch { _ => "" }
    let stderr = result.stderr_text() catch { _ => "" }
    assert_true(
      result.exit_code == 0,
      msg="git clone exit=" +
        result.exit_code.to_string() +
        " stderr=" +
        stderr[:1000].to_owned(),
    )
    assert_true(auth_ok[0], msg="server observed valid Basic auth")
    assert_true(
      challenges[0] >= 1,
      msg="server challenged before credentials were used",
    )
    assert_true(!stdout.contains(token), msg="token not echoed to stdout")
    assert_true(!stderr.contains(token), msg="token not echoed to stderr")
    let readme = @fs.read_text(clone + "/README.md") catch {
      _ => abort("clone did not materialize README.md")
    }
    assert_true(readme == "# loopback\n", msg="cloned content matches")
  })
}

///|
async test "loopback HTTP git clone with custom username uses askpass and no argv leak" {
  let root = wfresh_root("loopback-http-user")
  let work = root + "/work"
  let bare = root + "/remote.git"
  let clone = root + "/clone"
  wgit_ok(["init", "--quiet", "--bare", "-b", "main", bare])
  wgit_ok(["init", "--quiet", "-b", "main", work])
  wwrite(work + "/README.md", "# loopback custom user\n")
  wgit_ok(["-C", work, "add", "README.md"])
  wgit_ok([
    "-C", work, "-c", "user.name=mw", "-c", "user.email=mw@example.com", "commit",
    "--quiet", "-m", "one",
  ])
  wgit_ok(["-C", work, "push", "--quiet", bare, "main"])
  wgit_ok(["--git-dir", bare, "update-server-info"])
  let token = "loopback-token"
  let expected_auth = "Basic YWxpY2U6bG9vcGJhY2stdG9rZW4="
  let auth_ok : Array[Bool] = [false]
  let challenges : Array[Int32] = [0]
  let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
  let port = server.local_addr().port
  let empty_conf = root + "/empty.gitconfig"
  rl_unwrap_fs(fs_write_file(empty_conf, ""), "empty config")
  let askpass = root + "/" + askpass_file_name()
  rl_unwrap_fs(
    fs_write_file(askpass, remote_askpass_script_source()),
    "askpass helper",
  )
  rl_unwrap_fs(fs_make_private_executable(askpass), "askpass chmod")
  let url = "http://127.0.0.1:" + port.to_string() + "/remote.git"
  @async.with_task_group(async fn(group) {
    group.spawn_bg(no_wait=true, async fn() {
      server.run_forever(async fn(request, conn) {
        rl_serve_file(bare, request, conn, expected_auth, auth_ok, challenges)
      })
    })
    let result = @process.run(
      "git",
      ["clone", "--quiet", url, clone],
      extra_env={
        "GIT_ASKPASS": askpass,
        "MOONWIKI_GIT_USERNAME": "alice",
        "MOONWIKI_GIT_SECRET": token,
        "GIT_CONFIG_GLOBAL": empty_conf,
        "GIT_CONFIG_SYSTEM": empty_conf,
        "GIT_TERMINAL_PROMPT": "0",
        "GIT_ALLOW_PROTOCOL": "http",
      },
      inherit_env=true,
      stdin=Empty,
      stdout=Collect,
      stderr=Collect,
    )
    let stdout = result.stdout_text() catch { _ => "" }
    let stderr = result.stderr_text() catch { _ => "" }
    assert_true(
      result.exit_code == 0,
      msg="git clone exit=" +
        result.exit_code.to_string() +
        " stderr=" +
        stderr[:1000].to_owned(),
    )
    assert_true(auth_ok[0], msg="server observed custom username basic auth")
    assert_true(challenges[0] >= 1, msg="server challenged before askpass")
    assert_true(!stdout.contains(token), msg="token not echoed to stdout")
    assert_true(!stderr.contains(token), msg="token not echoed to stderr")
    assert_true(!stdout.contains("alice"), msg="username not echoed to stdout")
  })
}
