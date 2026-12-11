// Whitebox L1 tests for the remote path against a *real* local git remote.
//
// Every test uses a locally created bare repository as the remote (`file://`
// URL), so no external network, DNS or credential service is involved while
// the full clone / fetch / resolve / plumbing pipeline is exercised by the real
// system git binary. Real GitHub/GitLab, proxies and custom CAs remain
// `unverified` (they need L2 credentials/network and are out of scope here).

// ---------------------------------------------------------------------------
// Shell / command fixtures
// ---------------------------------------------------------------------------

///|
#cfg(platform="windows")
fn wshell_program() -> String {
  match @env.get_env_var("ComSpec") {
    Some(value) => value
    None => "cmd.exe"
  }
}

///|
#cfg(not(platform="windows"))
fn wshell_program() -> String {
  "/bin/sh"
}

///|
#cfg(platform="windows")
fn wshell_args(command : String) -> Array[String] {
  ["/c", command]
}

///|
#cfg(not(platform="windows"))
fn wshell_args(command : String) -> Array[String] {
  ["-c", command]
}

///|
#cfg(platform="windows")
fn wenv_echo_command() -> String {
  "echo [%LD_LIBRARY_PATH%] [%PYTHONPATH%] [%HTTPS_PROXY%] [%GIT_TERMINAL_PROMPT%] [%GIT_ALLOW_PROTOCOL%]"
}

///|
#cfg(not(platform="windows"))
fn wenv_echo_command() -> String {
  "echo \"[$LD_LIBRARY_PATH] [$PYTHONPATH] [$HTTPS_PROXY] [$GIT_TERMINAL_PROMPT] [$GIT_ALLOW_PROTOCOL]\""
}

///|
#cfg(platform="windows")
fn waskpass_prefix() -> Array[String] {
  ["/c"]
}

///|
#cfg(not(platform="windows"))
fn waskpass_prefix() -> Array[String] {
  []
}

///|
#cfg(platform="windows")
fn wslow_command() -> (String, Array[String]) {
  (wshell_program(), ["/c", "ping", "-n", "6", "127.0.0.1"])
}

///|
#cfg(not(platform="windows"))
fn wslow_command() -> (String, Array[String]) {
  ("/bin/sh", ["-c", "sleep 5"])
}

///|
#cfg(platform="windows")
fn wfast_command() -> (String, Array[String]) {
  (wshell_program(), ["/c", "exit 0"])
}

///|
#cfg(not(platform="windows"))
fn wfast_command() -> (String, Array[String]) {
  ("/bin/sh", ["-c", "exit 0"])
}

// ---------------------------------------------------------------------------
// Git / filesystem helpers
// ---------------------------------------------------------------------------

///|
fn wjoin_args(args : Array[String]) -> String {
  let mut out = ""
  for arg in args {
    out = out + " " + arg
  }
  out
}

///|
fn wtrim(text : String) -> String {
  text.trim().to_owned()
}

///|
fn wgit(args : Array[String]) -> String {
  let command = match GitCommand::make("git", args, "") {
    Ok(command) => command
    Err(e) => abort("git command fixture: " + e.message())
  }
  match GitRunner::system().run(command) {
    Ok(output) =>
      if output.exit_code() != 0 {
        let stderr = match output.stderr_text() {
          Ok(text) => text
          Err(_) => ""
        }
        abort(
          "git failed (" +
          output.exit_code().to_string() +
          "): git" +
          wjoin_args(args) +
          " -> " +
          stderr,
        )
      } else {
        match output.stdout_text() {
          Ok(text) => text
          Err(e) => abort("git stdout: " + e.message())
        }
      }
    Err(e) => abort("git spawn: " + e.message())
  }
}

///|
fn wgit_ok(args : Array[String]) -> Unit {
  let _ = wgit(args)
}

///|
fn wensure_parent(path : String) -> Unit {
  let unified = path.replace_all(old="\\", new="/")
  let mut last = -1
  let mut i = 0
  while i < unified.length() {
    if unified.at(i) == '/' {
      last = i
    }
    i = i + 1
  }
  if last > 0 {
    let parent = unified[:last].to_owned()
    match fs_ensure_dir(parent) {
      Ok(_) => ()
      Err(e) => abort("parent fixture: " + e.message())
    }
  }
}

///|
fn wwrite(path : String, content : String) -> Unit {
  wensure_parent(path)
  match fs_write_file(path, content) {
    Ok(_) => ()
    Err(e) => abort("file fixture: " + e.message())
  }
}

///|
/// Build a `file://` URL for a native absolute path (both platforms).
fn wfile_url(path : String) -> String {
  let unified = path.replace_all(old="\\", new="/")
  if unified.has_prefix("/") {
    "file://" + unified
  } else {
    "file:///" + unified
  }
}

// ---------------------------------------------------------------------------
// Real repository fixture
// ---------------------------------------------------------------------------

///|
/// One work repository plus a locally served bare remote.
struct WRepo {
  root : String
  work : String
  remote : String
  url : String
}

///|
fn WRepo::new(name : String) -> WRepo {
  let root = wfresh_root("real-" + name)
  let work = root + "/work"
  let remote = root + "/remote.git"
  wgit_ok(["init", "--quiet", "--bare", "-b", "main", remote])
  wgit_ok(["init", "--quiet", "-b", "main", work])
  wwrite(work + "/README.md", "# hello\n")
  wgit_ok(["-C", work, "add", "README.md"])
  wgit_ok([
    "-C", work, "-c", "user.name=mw", "-c", "user.email=mw@example.com", "commit",
    "--quiet", "-m", "one",
  ])
  wgit_ok(["-C", work, "tag", "v1"])
  wgit_ok(["-C", work, "push", "--quiet", "--tags", remote, "main"])
  WRepo::{ root, work, remote, url: wfile_url(remote), }
}

///|
fn WRepo::head(self : WRepo) -> String {
  wtrim(wgit(["-C", self.work, "rev-parse", "HEAD"]))
}

///|
/// Write files, commit on the current branch, push `main` and tags.
fn WRepo::commit(
  self : WRepo,
  files : Array[(String, String)],
  message : String,
) -> String {
  for file in files {
    wwrite(self.work + "/" + file.0, file.1)
  }
  wgit_ok(["-C", self.work, "add", "-A"])
  wgit_ok([
    "-C",
    self.work,
    "-c",
    "user.name=mw",
    "-c",
    "user.email=mw@example.com",
    "commit",
    "--quiet",
    "-m",
    message,
  ])
  let sha = self.head()
  wgit_ok(["-C", self.work, "push", "--quiet", "--tags", self.remote, "main"])
  sha
}

///|
fn WRepo::push_branch(self : WRepo, branch : String) -> Unit {
  wgit_ok(["-C", self.work, "push", "--quiet", self.remote, branch])
}

///|
fn WRepo::add_annotated_tag(self : WRepo, name : String) -> Unit {
  // Annotated tags create a tag object and therefore need a committer
  // identity. CI runners have no global git identity, so pass it explicitly
  // instead of relying on the developer machine's configuration.
  wgit_ok([
    "-C",
    self.work,
    "-c",
    "user.name=mw",
    "-c",
    "user.email=mw@example.com",
    "tag",
    "-a",
    "-m",
    "release",
    name,
  ])
  wgit_ok(["-C", self.work, "push", "--quiet", "--tags", self.remote, "main"])
}

///|
fn WRepo::cache_root(self : WRepo, name : String) -> String {
  self.root + "/cache-" + name
}

///|
fn WRepo::config(self : WRepo, name : String) -> RemoteGitConfig {
  let base = wconfig(self.cache_root(name))
  base.with_file_protocol(true)
}

///|
fn WRepo::prepare_default(
  self : WRepo,
  access : GitCliAccess,
  branch : String?,
  tag : String?,
  commit : String?,
) -> @spi.SnapshotHandle {
  let source = wsource(self.url, branch, tag, commit)
  match access.prepare(source, wallow_policy(), wtoken()) {
    Ok(handle) => handle
    Err(e) => abort("remote prepare: " + e.message())
  }
}

// ---------------------------------------------------------------------------
// Real transport tests
// ---------------------------------------------------------------------------

///|
test "real file remote: clone publishes content and a second run fetches" {
  let repo = WRepo::new("clone")
  let access = GitCliAccess::system_remote(repo.config("main"))
  let handle = repo.prepare_default(access, None, None, None)
  match access.resolved_commit(handle) {
    Ok(commit) => assert_true(commit == repo.head(), msg=commit)
    Err(e) => abort("resolved commit: " + e.message())
  }
  let snapshot = match access.snapshot_of(handle) {
    Ok(snapshot) => snapshot
    Err(e) => abort("snapshot: " + e.message())
  }
  let mut saw_readme = false
  for entry in snapshot.entries() {
    if entry.path().to_string() == "README.md" {
      saw_readme = true
    }
  }
  assert_true(saw_readme, msg="clone snapshot contains README.md")
  match access.read(handle, "README.md", 100) {
    Ok(output) => {
      assert_true(output.byte_length() == 8, msg="read content length")
      assert_true(!output.truncated(), msg="not truncated")
      let bytes = Bytes::from_array(output.content().to_owned())
      let text = @encoding/utf8.decode(bytes)
      assert_true(text == "# hello\n", msg=text)
    }
    Err(e) => abort("read from cache: " + e.message())
  }
  let first_commit = repo.head()
  let second_commit = repo.commit([("src/a.mbt", "fn a() {}\n")], "two")
  let second = repo.prepare_default(access, None, None, None)
  match access.resolved_commit(second) {
    Ok(commit) => assert_true(commit == second_commit, msg=commit)
    Err(e) => abort("second commit: " + e.message())
  }
  let second_snapshot = match access.snapshot_of(second) {
    Ok(snapshot) => snapshot
    Err(e) => abort("second snapshot: " + e.message())
  }
  assert_true(second_snapshot.entry_count() == 2, msg="fetched the new file")
  assert_true(first_commit != second_commit, msg="fetch updated the ref")
  // Cache is materialized and no private run/temp directory is left behind.
  let cache_repo = wcache_repo(repo.cache_root("main"), repo.url)
  assert_true(fs_exists(cache_repo), msg="bare cache exists")
  assert_true(
    !fs_exists(repo.cache_root("main") + "/run-1"),
    msg="run dir cleaned",
  )
  assert_true(
    !fs_exists(repo.cache_root("main") + "/tmp/clone-1"),
    msg="clone temp cleaned",
  )
}

///|
test "real file remote: branch, tag and commit selection" {
  let repo = WRepo::new("selectors")
  let main_commit = repo.head()
  wgit_ok(["-C", repo.work, "checkout", "--quiet", "-b", "feature"])
  let feature_commit = repo.commit(
    [("src/feature.mbt", "fn feature() {}\n")],
    "feature",
  )
  repo.push_branch("feature")
  wgit_ok(["-C", repo.work, "checkout", "--quiet", "main"])
  let main_two = repo.commit([("src/main.mbt", "fn main2() {}\n")], "main-two")
  repo.add_annotated_tag("v2")
  let tag_commit = repo.head()
  assert_true(tag_commit == main_two, msg="tag points at the main tip")
  let access = GitCliAccess::system_remote(repo.config("selectors"))
  let by_branch = repo.prepare_default(access, Some("feature"), None, None)
  match access.resolved_commit(by_branch) {
    Ok(commit) => assert_true(commit == feature_commit, msg=commit)
    Err(e) => abort("branch commit: " + e.message())
  }
  let branch_snapshot = match access.snapshot_of(by_branch) {
    Ok(snapshot) => snapshot
    Err(e) => abort("branch snapshot: " + e.message())
  }
  let mut saw_feature = false
  for entry in branch_snapshot.entries() {
    if entry.path().to_string() == "src/feature.mbt" {
      saw_feature = true
    }
  }
  assert_true(saw_feature, msg="branch snapshot content")
  let by_tag = repo.prepare_default(access, None, Some("v2"), None)
  match access.resolved_commit(by_tag) {
    Ok(commit) => assert_true(commit == tag_commit, msg=commit)
    Err(e) => abort("tag commit: " + e.message())
  }
  let by_commit = repo.prepare_default(access, None, None, Some(main_commit))
  match access.resolved_commit(by_commit) {
    Ok(commit) => assert_true(commit == main_commit, msg=commit)
    Err(e) => abort("commit id: " + e.message())
  }
}

///|
test "real file remote: a corrupt cache is quarantined and re-cloned" {
  let repo = WRepo::new("corrupt")
  let config = repo.config("corrupt")
  let access = GitCliAccess::system_remote(config)
  let first = repo.prepare_default(access, None, None, None)
  let first_commit = match access.resolved_commit(first) {
    Ok(commit) => commit
    Err(e) => abort("first commit: " + e.message())
  }
  // Replace the cache with an empty directory: the adapter must not trust it.
  let cache_root = repo.cache_root("corrupt")
  let cache_repo = wcache_repo(cache_root, repo.url)
  fs_remove_tree(cache_repo)
  match fs_ensure_dir(cache_repo) {
    Ok(_) => ()
    Err(e) => abort("corrupt cache fixture: " + e.message())
  }
  let second = repo.prepare_default(access, None, None, None)
  match access.resolved_commit(second) {
    Ok(commit) => assert_true(commit == first_commit, msg=commit)
    Err(e) => abort("re-cloned commit: " + e.message())
  }
  assert_true(fs_exists(cache_repo), msg="cache re-materialized")
}

///|
test "real file remote: a missing remote is classified and leaves no cache" {
  let repo = WRepo::new("missing")
  let config = repo.config("missing")
  let access = GitCliAccess::system_remote(config)
  let missing_url = wfile_url(repo.root + "/does-not-exist.git")
  let source = wsource(missing_url, None, None, None)
  match access.prepare(source, wallow_policy(), wtoken()) {
    Ok(_) => abort("missing remote must fail")
    Err(e) => {
      match classify_remote_failure(e) {
        Some(RepositoryNotFound) => ()
        _ => abort("expected repository-not-found: " + e.message())
      }
      assert_true(
        e.message().contains("remote-repository-not-found"),
        msg=e.message(),
      )
    }
  }
  let cache_root = repo.cache_root("missing")
  assert_true(
    !fs_exists(wcache_repo(cache_root, missing_url)),
    msg="no partial cache left behind",
  )
  assert_true(!fs_exists(cache_root + "/run-1"), msg="run dir cleaned")
  assert_true(!fs_exists(cache_root + "/tmp/clone-1"), msg="clone temp cleaned")
}

///|
test "real file remote: cache caps quarantine over-limit content" {
  let repo = WRepo::new("cache-limit")
  let byte_config = match repo.config("bytes").with_cache_limits(1L, 0) {
    Ok(config) => config
    Err(e) => abort("config fixture: " + e.message())
  }
  let byte_access = GitCliAccess::system_remote(byte_config)
  let source = wsource(repo.url, None, None, None)
  match byte_access.prepare(source, wallow_policy(), wtoken()) {
    Ok(_) => abort("byte cap must fail for a real repository")
    Err(e) => {
      match classify_remote_failure(e) {
        Some(LimitExceeded) => ()
        _ => abort("expected limit-exceeded: " + e.message())
      }
      assert_true(e.message().contains("max_cache_bytes=1"), msg=e.message())
    }
  }
  assert_true(
    !fs_exists(wcache_repo(repo.cache_root("bytes"), repo.url)),
    msg="over-limit cache quarantined",
  )
  let file_config = match repo.config("files").with_cache_limits(0L, 1) {
    Ok(config) => config
    Err(e) => abort("config fixture: " + e.message())
  }
  let file_access = GitCliAccess::system_remote(file_config)
  match file_access.prepare(source, wallow_policy(), wtoken()) {
    Ok(_) => abort("file cap must fail for a real repository")
    Err(e) => {
      match classify_remote_failure(e) {
        Some(LimitExceeded) => ()
        _ => abort("expected limit-exceeded: " + e.message())
      }
      assert_true(e.message().contains("max_cache_files=1"), msg=e.message())
    }
  }
  assert_true(
    !fs_exists(wcache_repo(repo.cache_root("files"), repo.url)),
    msg="over-limit cache quarantined",
  )
}

// ---------------------------------------------------------------------------
// Askpass helper execution (local child only)
// ---------------------------------------------------------------------------

///|
test "askpass helper answers the prompt from its environment only" {
  let root = wfresh_root("askpass")
  let script_name = askpass_file_name()
  wwrite(root + "/" + script_name, remote_askpass_script_source())
  let token = "ghp_ASKPASS_TOKEN_42"
  let policy = match
    git_remote_environment_policy().with_overrides([
      REMOTE_ASKPASS_USERNAME_ENV + "=x-access-token",
      REMOTE_ASKPASS_SECRET_ENV + "=" + token,
    ]) {
    Ok(policy) => policy
    Err(e) => abort("policy fixture: " + e.message())
  }
  let args = waskpass_prefix()
  args.push(script_name)
  args.push("Password for 'https://example.invalid/org/repo.git': ")
  let command = match
    GitCommand::with_environment(wshell_program(), args, root, policy) {
    Ok(command) => command
    Err(e) => abort("command fixture: " + e.message())
  }
  let line = command.program() + wjoin_args(command.args().to_owned())
  assert_true(
    !line.contains(token),
    msg="prompt script argv never carries the token",
  )
  match GitRunner::system().run(command) {
    Ok(output) => {
      assert_true(output.exit_code() == 0, msg="helper exit code")
      match output.stdout_text() {
        Ok(text) =>
          assert_true(wtrim(text) == token, msg="helper returns the token")
        Err(e) => abort("helper stdout: " + e.message())
      }
    }
    Err(e) => abort("helper spawn: " + e.message())
  }
  // Without the secret in the environment the helper fails, which is exactly
  // what git reports as an authentication failure.
  let bare_policy = git_remote_environment_policy()
  let bare_args = waskpass_prefix()
  bare_args.push(script_name)
  bare_args.push("Password for 'https://example.invalid/org/repo.git': ")
  let bare_command = match
    GitCommand::with_environment(wshell_program(), bare_args, root, bare_policy) {
    Ok(command) => command
    Err(e) => abort("command fixture: " + e.message())
  }
  match GitRunner::system().run(bare_command) {
    Ok(output) =>
      assert_true(output.exit_code() != 0, msg="missing secret fails")
    Err(e) => abort("helper spawn: " + e.message())
  }
}

// ---------------------------------------------------------------------------
// Process supervision / environment hardening (local children only)
// ---------------------------------------------------------------------------

///|
test "a wall-clock cap terminates the child process tree" {
  let (program, args) = wslow_command()
  let base = match GitCommand::make(program, args, "") {
    Ok(command) => command
    Err(e) => abort("command fixture: " + e.message())
  }
  let limits = match GitCommandLimits::make(300) {
    Ok(limits) => limits
    Err(e) => abort("limits fixture: " + e.message())
  }
  match GitRunner::system().run(base.with_limits(limits)) {
    Ok(output) =>
      assert_true(output.timed_out(), msg="wall-clock cap must fire")
    Err(e) => abort("timeout capture must not spawn-fail: " + e.message())
  }
}

///|
test "a command below its wall-clock cap is not flagged as timed out" {
  let (program, args) = wfast_command()
  let base = match GitCommand::make(program, args, "") {
    Ok(command) => command
    Err(e) => abort("command fixture: " + e.message())
  }
  let limits = match GitCommandLimits::make(5000) {
    Ok(limits) => limits
    Err(e) => abort("limits fixture: " + e.message())
  }
  match GitRunner::system().run(base.with_limits(limits)) {
    Ok(output) => {
      assert_true(!output.timed_out(), msg="fast command must not time out")
      assert_true(output.exit_code() == 0, msg="fast command succeeds")
    }
    Err(e) => abort("fast command spawn: " + e.message())
  }
}

///|
fn restore_env_vars(names : Array[String], previous : Array[String?]) -> Unit {
  let mut i = 0
  while i < names.length() {
    match previous[i] {
      Some(value) => @env.set_env_var(names[i], value)
      None => @env.unset_env_var(names[i])
    }
    i = i + 1
  }
}

///|
test "remote children cannot observe dangerous inherited variables" {
  let names = [
    "LD_LIBRARY_PATH", "PYTHONPATH", "HTTPS_PROXY", "GIT_TERMINAL_PROMPT",
  ]
  let previous = names.map(fn(name) { @env.get_env_var(name) })
  defer restore_env_vars(names, previous)
  @env.set_env_var("LD_LIBRARY_PATH", "moonwiki-poison-loader")
  @env.set_env_var("PYTHONPATH", "moonwiki-poison-python")
  @env.set_env_var("HTTPS_PROXY", "http://moonwiki-poison-proxy:1")
  @env.set_env_var("GIT_TERMINAL_PROMPT", "1")
  let policy = match
    git_remote_environment_policy().with_overrides([
      "GIT_ALLOW_PROTOCOL=https:file",
    ]) {
    Ok(policy) => policy
    Err(e) => abort("policy fixture: " + e.message())
  }
  let command = match
    GitCommand::with_environment(
      wshell_program(),
      wshell_args(wenv_echo_command()),
      "",
      policy,
    ) {
    Ok(command) => command
    Err(e) => abort("command fixture: " + e.message())
  }
  match GitRunner::system().run(command) {
    Ok(output) =>
      match output.stdout_text() {
        Ok(text) => {
          assert_true(!text.contains("moonwiki-poison"), msg=text)
          assert_true(text.contains("0"), msg="prompt disabled: " + text)
          assert_true(
            text.contains("https:file"),
            msg="protocol allow-list: " + text,
          )
        }
        Err(e) => abort("echo stdout: " + e.message())
      }
    Err(e) => abort("echo spawn: " + e.message())
  }
}
