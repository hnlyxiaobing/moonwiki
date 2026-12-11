// Whitebox L0 tests for the remote prepare flows driven by a scripted runner.
//
// These tests never touch the network and never spawn a real git child: the
// command runner is scripted, but the cache filesystem effects are real (the
// adapter creates/validates/quarantines directories under a fresh temp root),
// so clone-vs-fetch sequencing, cancellation boundaries and failure isolation
// are exercised end to end. Real-git transport evidence lives in
// `remote_real_wbtest.mbt`.

// ---------------------------------------------------------------------------
// Fixtures
// ---------------------------------------------------------------------------

///|
/// One scripted command response.
struct WStep {
  expect : String
  stdout : String
  stderr : String
  exit_code : Int32
  timed_out : Bool
  on_call : (() -> Unit)?
}

///|
fn wstep(expect : String, stdout : String) -> WStep {
  WStep::{
    expect,
    stdout,
    stderr: "",
    exit_code: 0,
    timed_out: false,
    on_call: None,
  }
}

///|
fn wfail(expect : String, stderr : String, exit_code : Int32) -> WStep {
  WStep::{
    expect,
    stdout: "",
    stderr,
    exit_code,
    timed_out: false,
    on_call: None,
  }
}

///|
fn wtimeout(expect : String) -> WStep {
  WStep::{
    expect,
    stdout: "",
    stderr: "",
    exit_code: 128,
    timed_out: true,
    on_call: None,
  }
}

///|
fn wcancelling(
  expect : String,
  stdout : String,
  cancel : @spi.FakeCancellationToken,
) -> WStep {
  WStep::{
    expect,
    stdout,
    stderr: "",
    exit_code: 0,
    timed_out: false,
    on_call: Some(fn() { cancel.cancel() }),
  }
}

///|
/// A 40-hex commit id made of `digit`.
fn wcommit(digit : String) -> String {
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit +
  digit
}

///|
fn wcommit1() -> String {
  wcommit("1")
}

///|
fn wcommit2() -> String {
  wcommit("2")
}

///|
fn wcommit3() -> String {
  wcommit("3")
}

///|
/// Join a command for substring assertions.
fn wjoin(command : GitCommand) -> String {
  let mut out = command.program()
  for arg in command.args() {
    out = out + " " + arg
  }
  out
}

///|
/// Scripted runner plus recorded command lines.
fn wscripted(steps : Array[WStep]) -> (GitRunner, Array[String]) {
  let calls : Array[String] = []
  let cursor : Array[Int32] = [0]
  let runner = GitRunner::make(fn(command) {
    let line = wjoin(command)
    calls.push(line)
    if cursor[0] >= steps.length() {
      return Err(@spi.Provider("unexpected command: " + line))
    }
    let expected = steps[cursor[0]]
    cursor[0] = cursor[0] + 1
    if !line.contains(expected.expect) {
      return Err(
        @spi.Provider(
          "command mismatch: expected `" +
          expected.expect +
          "`, got `" +
          line +
          "`",
        ),
      )
    }
    match expected.on_call {
      Some(f) => f()
      None => ()
    }
    Ok(GitCommandOutput::{
      exit_code: expected.exit_code,
      stdout: @encoding/utf8.encode(expected.stdout),
      stderr: @encoding/utf8.encode(expected.stderr),
      stdout_truncated: false,
      timed_out: expected.timed_out,
    })
  })
  (runner, calls)
}

///|
/// Whether `path` is absolute on the current platform (POSIX `/...` or a
/// Windows drive path such as `C:/...`).
fn wtemp_is_absolute(path : String) -> Bool {
  if path.has_prefix("/") {
    true
  } else {
    path.length() >= 3 &&
    path.at(1) == ':' &&
    (path.at(2) == '/' || path.at(2) == '\\')
  }
}

///|
/// Deterministic platform temp directory used when the environment provides no
/// usable `TEMP`/`TMPDIR`/`TMP`.
#cfg(platform="windows")
fn wtemp_platform_fallback() -> String {
  "C:/Windows/Temp"
}

///|
#cfg(not(platform="windows"))
fn wtemp_platform_fallback() -> String {
  "/tmp"
}

///|
/// Temp base directory from the environment (no clock, no randomness).
///
/// CI runners do not always export `TEMP`/`TMPDIR`/`TMP` (the GitHub ubuntu
/// image only guarantees `/tmp`), and the remote cache root must be an absolute
/// path, so a missing or relative environment value falls back to the
/// deterministic platform temp directory instead of `"."`.
fn wtemp_base() -> String {
  let candidates = ["TEMP", "TMPDIR", "TMP"]
  for name in candidates {
    match @env.get_env_var(name) {
      Some(value) => if wtemp_is_absolute(value) { return value }
      None => ()
    }
  }
  wtemp_platform_fallback()
}

///|
/// A fresh, cleaned cache root for one test.
fn wfresh_root(name : String) -> String {
  let root = wtemp_base() + "/moonwiki-git-wbtest-" + name
  fs_remove_tree(root)
  match fs_ensure_dir(root) {
    Ok(_) => ()
    Err(e) => abort("root fixture: " + e.message())
  }
  root
}

///|
fn wconfig(root : String) -> RemoteGitConfig {
  match RemoteGitConfig::make().with_cache_root(root) {
    Ok(config) => config
    Err(e) => abort("config fixture: " + e.message())
  }
}

///|
fn wsource(
  url : String,
  branch : String?,
  tag : String?,
  commit : String?,
) -> @spi.Source {
  match @spi.Source::make_git(url, branch, tag, commit, "") {
    Ok(source) => source
    Err(e) => abort("source fixture: " + e.message())
  }
}

///|
fn wallow_policy() -> @spi.InventoryPolicy {
  match @spi.InventoryPolicy::make([], [], 100, 1000000) {
    Ok(policy) => policy
    Err(e) => abort("policy fixture: " + e.message())
  }
}

///|
fn wpolicy(max_files : Int32, max_bytes : Int32) -> @spi.InventoryPolicy {
  match @spi.InventoryPolicy::make([], [], max_files, max_bytes) {
    Ok(policy) => policy
    Err(e) => abort("policy fixture: " + e.message())
  }
}

///|
fn wtoken() -> @spi.FakeCancellationToken {
  @spi.FakeCancellationToken::make()
}

///|
fn wtree_line(
  mode : String,
  oid : String,
  size : String,
  path : String,
) -> String {
  let kind = if mode == "160000" { "commit" } else { "blob" }
  mode + " " + kind + " " + oid + " " + size + "\t" + path + "\u{0}"
}

///|
fn wstandard_tree() -> String {
  wtree_line("100644", "h-readme", "5", "README.md") +
  wtree_line("100644", "h-a", "10", "src/a.mbt")
}

///|
fn wcache_repo(root : String, url : String) -> String {
  match remote_cache_path(root, url) {
    Ok(path) => path
    Err(e) => abort("cache path fixture: " + e.message())
  }
}

// ---------------------------------------------------------------------------
// Clone / fetch sequencing
// ---------------------------------------------------------------------------

///|
test "remote prepare clones into a bare cache and publishes a snapshot" {
  let root = wfresh_root("clone")
  let url = "https://example.com/org/repo.git"
  let (runner, calls) = wscripted([
    wstep("clone --bare", ""),
    wstep("rev-parse --verify HEAD^{commit}", wcommit1() + "\n"),
    wstep("ls-tree -r -l -z --full-tree", wstandard_tree()),
  ])
  let access = GitCliAccess::with_remote(runner, wconfig(root))
  let handle = match
    access.prepare(wsource(url, None, None, None), wallow_policy(), wtoken()) {
    Ok(handle) => handle
    Err(e) => abort("prepare: " + e.message())
  }
  assert_true(calls.length() == 3, msg="clone + resolve + listing")
  assert_true(
    calls[0].contains("clone --bare --no-recurse-submodules --quiet -- " + url),
    msg=calls[0],
  )
  assert_true(calls[0].contains("/tmp/clone-1"), msg=calls[0])
  assert_true(
    calls[1].contains("rev-parse --verify HEAD^{commit}"),
    msg=calls[1],
  )
  assert_true(
    calls[0].contains("core.hooksPath=") &&
    calls[0].contains("credential.helper=") &&
    calls[0].contains("http.maxRedirects=5"),
    msg=calls[0],
  )
  match access.resolved_commit(handle) {
    Ok(commit) => assert_true(commit == wcommit1(), msg=commit)
    Err(e) => abort("resolved commit: " + e.message())
  }
  let snapshot = match access.snapshot_of(handle) {
    Ok(snapshot) => snapshot
    Err(e) => abort("snapshot: " + e.message())
  }
  assert_true(snapshot.entry_count() == 2, msg="two entries")
  assert_true(access.warnings().length() == 0, msg="no warnings for https")
  // The bare cache is materialized under the cache root, and the private
  // per-run directories are always cleaned up.
  let repo_dir = wcache_repo(root, url)
  assert_true(fs_exists(repo_dir), msg="cache directory exists")
  assert_true(!fs_exists(root + "/run-1"), msg="run dir removed")
  assert_true(!fs_exists(root + "/tmp/clone-1"), msg="clone temp removed")
}

///|
test "second remote prepare fetches incrementally into the same cache" {
  let root = wfresh_root("fetch")
  let url = "https://example.com/org/repo.git"
  let (runner, calls) = wscripted([
    wstep("clone --bare", ""),
    wstep("rev-parse --verify HEAD^{commit}", wcommit1() + "\n"),
    wstep("ls-tree -r -l -z --full-tree", wstandard_tree()),
    wstep("rev-parse --is-bare-repository", "true\n"),
    wstep("fetch --no-recurse-submodules --prune", ""),
    wstep("rev-parse --verify HEAD^{commit}", wcommit2() + "\n"),
    wstep("ls-tree -r -l -z --full-tree", wstandard_tree()),
  ])
  let access = GitCliAccess::with_remote(runner, wconfig(root))
  let first = match
    access.prepare(wsource(url, None, None, None), wallow_policy(), wtoken()) {
    Ok(handle) => handle
    Err(e) => abort("first prepare: " + e.message())
  }
  let second = match
    access.prepare(wsource(url, None, None, None), wallow_policy(), wtoken()) {
    Ok(handle) => handle
    Err(e) => abort("second prepare: " + e.message())
  }
  assert_true(calls.length() == 7, msg="3 first-run + 4 second-run commands")
  assert_true(calls[3].contains("rev-parse --is-bare-repository"), msg=calls[3])
  assert_true(
    calls[4].contains(
      "fetch --no-recurse-submodules --prune --quiet --no-tags origin",
    ),
    msg=calls[4],
  )
  assert_true(
    calls[4].contains("+refs/heads/*:refs/heads/*") &&
    calls[4].contains("+refs/tags/*:refs/tags/*"),
    msg=calls[4],
  )
  let first_commit = match access.resolved_commit(first) {
    Ok(commit) => commit
    Err(e) => abort("first commit: " + e.message())
  }
  let second_commit = match access.resolved_commit(second) {
    Ok(commit) => commit
    Err(e) => abort("second commit: " + e.message())
  }
  assert_true(first_commit == wcommit1(), msg=first_commit)
  assert_true(second_commit == wcommit2(), msg="incremental fetch updated ref")
}

///|
test "branch, tag and commit selectors resolve the requested ref" {
  let root = wfresh_root("selectors")
  let url = "https://example.com/org/repo.git"
  let (runner, calls) = wscripted([
    wstep("clone --bare", ""),
    wstep("rev-parse --verify HEAD^{commit}", wcommit1() + "\n"),
    wstep("ls-tree -r -l -z --full-tree", wstandard_tree()),
    wstep("rev-parse --is-bare-repository", "true\n"),
    wstep("fetch --no-recurse-submodules --prune", ""),
    wstep("rev-parse --verify refs/heads/feature^{commit}", wcommit2() + "\n"),
    wstep("ls-tree -r -l -z --full-tree", wstandard_tree()),
    wstep("rev-parse --is-bare-repository", "true\n"),
    wstep("fetch --no-recurse-submodules --prune", ""),
    wstep("rev-parse --verify refs/tags/v1^{commit}", wcommit3() + "\n"),
    wstep("ls-tree -r -l -z --full-tree", wstandard_tree()),
    wstep("rev-parse --is-bare-repository", "true\n"),
    wstep("fetch --no-recurse-submodules --prune", ""),
    wstep("rev-parse --verify " + wcommit1() + "^{commit}", wcommit1() + "\n"),
    wstep("ls-tree -r -l -z --full-tree", wstandard_tree()),
  ])
  let access = GitCliAccess::with_remote(runner, wconfig(root))
  let mut handle = match
    access.prepare(wsource(url, None, None, None), wallow_policy(), wtoken()) {
    Ok(handle) => handle
    Err(e) => abort("prepare: " + e.message())
  }
  assert_true(
    calls[1].contains("rev-parse --verify HEAD^{commit}"),
    msg=calls[1],
  )
  handle = match
    access.prepare(
      wsource(url, Some("feature"), None, None),
      wallow_policy(),
      wtoken(),
    ) {
    Ok(handle) => handle
    Err(e) => abort("branch prepare: " + e.message())
  }
  match access.resolved_commit(handle) {
    Ok(commit) => assert_true(commit == wcommit2(), msg=commit)
    Err(e) => abort("branch commit: " + e.message())
  }
  assert_true(
    calls[5].contains("rev-parse --verify refs/heads/feature^{commit}"),
    msg=calls[5],
  )
  handle = match
    access.prepare(
      wsource(url, None, Some("v1"), None),
      wallow_policy(),
      wtoken(),
    ) {
    Ok(handle) => handle
    Err(e) => abort("tag prepare: " + e.message())
  }
  match access.resolved_commit(handle) {
    Ok(commit) => assert_true(commit == wcommit3(), msg=commit)
    Err(e) => abort("tag commit: " + e.message())
  }
  handle = match
    access.prepare(
      wsource(url, None, None, Some(wcommit1())),
      wallow_policy(),
      wtoken(),
    ) {
    Ok(handle) => handle
    Err(e) => abort("commit prepare: " + e.message())
  }
  match access.resolved_commit(handle) {
    Ok(commit) => assert_true(commit == wcommit1(), msg=commit)
    Err(e) => abort("commit id: " + e.message())
  }
}

///|
test "an absent commit triggers one explicit object fetch, not a retry" {
  let root = wfresh_root("commit-fetch")
  let url = "https://example.com/org/repo.git"
  let (runner, calls) = wscripted([
    wstep("clone --bare", ""),
    wfail(
      "rev-parse --verify " + wcommit1(),
      "fatal: Needed a single revision",
      128,
    ),
    wstep("fetch --no-recurse-submodules --quiet origin " + wcommit1(), ""),
    wstep("rev-parse --verify " + wcommit1() + "^{commit}", wcommit1() + "\n"),
    wstep("ls-tree -r -l -z --full-tree", wstandard_tree()),
  ])
  let access = GitCliAccess::with_remote(runner, wconfig(root))
  let handle = match
    access.prepare(
      wsource(url, None, None, Some(wcommit1())),
      wallow_policy(),
      wtoken(),
    ) {
    Ok(handle) => handle
    Err(e) => abort("commit prepare: " + e.message())
  }
  assert_true(calls.length() == 5, msg="one extra explicit fetch")
  assert_true(
    calls[2].contains(
      "fetch --no-recurse-submodules --quiet origin " + wcommit1(),
    ),
    msg=calls[2],
  )
  match access.resolved_commit(handle) {
    Ok(commit) => assert_true(commit == wcommit1(), msg=commit)
    Err(e) => abort("commit id: " + e.message())
  }
}

///|
test "a missing branch names the missing ref instead of guessing" {
  let root = wfresh_root("missing-branch")
  let url = "https://example.com/org/repo.git"
  let (runner, _) = wscripted([
    wstep("clone --bare", ""),
    wfail(
      "rev-parse --verify refs/heads/nope", "fatal: Needed a single revision", 128,
    ),
  ])
  let access = GitCliAccess::with_remote(runner, wconfig(root))
  match
    access.prepare(
      wsource(url, Some("nope"), None, None),
      wallow_policy(),
      wtoken(),
    ) {
    Ok(_) => abort("missing branch must fail")
    Err(e) => {
      match classify_remote_failure(e) {
        Some(RepositoryNotFound) => ()
        _ => abort("expected repository-not-found: " + e.message())
      }
      assert_true(e.message().contains("branch 'nope'"), msg=e.message())
    }
  }
}

// ---------------------------------------------------------------------------
// Failure classification / redaction
// ---------------------------------------------------------------------------

///|
test "authentication failure is classified and the token is scrubbed" {
  let root = wfresh_root("auth")
  let url = "https://example.com/org/repo.git"
  let token = "ghp_SUPERSECRET_TOKEN_123"
  let credential = match RemoteCredential::make("x-access-token", token) {
    Ok(credential) => credential
    Err(e) => abort("credential fixture: " + e.message())
  }
  let config = wconfig(root).with_credential(credential)
  let (runner, calls) = wscripted([
    wfail(
      "clone --bare",
      "fatal: Authentication failed for 'https://example.com/org/repo.git/' (token=" +
      token +
      ")\n",
      128,
    ),
  ])
  let access = GitCliAccess::with_remote(runner, config)
  match
    access.prepare(wsource(url, None, None, None), wallow_policy(), wtoken()) {
    Ok(_) => abort("authentication failure must fail")
    Err(e) => {
      match classify_remote_failure(e) {
        Some(AuthenticationFailed) => ()
        _ => abort("expected authentication-failed: " + e.message())
      }
      assert_true(
        e.message().contains("remote-authentication-failed"),
        msg=e.message(),
      )
      assert_true(!e.message().contains(token), msg=e.message())
      assert_true(!e.message().contains("SUPERSECRET"), msg=e.message())
    }
  }
  assert_true(calls.length() == 1, msg="only the clone ran")
  assert_true(
    calls[0].contains("http.followRedirects=false"),
    msg="cross-origin redirects are disabled when a credential is present",
  )
  for call in calls {
    assert_true(!call.contains(token), msg="argv must not carry the token")
    assert_true(!call.contains("SUPERSECRET"), msg=call)
  }
}

///|
test "network and missing-repository failures get distinct classes" {
  let network_root = wfresh_root("network")
  let (network_runner, _) = wscripted([
    wfail(
      "clone --bare", "fatal: unable to access 'https://example.invalid/o/r.git/': Could not resolve host: example.invalid\n",
      128,
    ),
  ])
  let network_access = GitCliAccess::with_remote(
    network_runner,
    wconfig(network_root),
  )
  match
    network_access.prepare(
      wsource("https://example.invalid/o/r.git", None, None, None),
      wallow_policy(),
      wtoken(),
    ) {
    Ok(_) => abort("network failure must fail")
    Err(e) =>
      match classify_remote_failure(e) {
        Some(NetworkUnreachable) => ()
        _ => abort("expected network-unreachable: " + e.message())
      }
  }
  let missing_root = wfresh_root("missing-repo")
  let missing_url = "https://example.com/org/missing.git"
  let (missing_runner, _) = wscripted([
    wfail(
      "clone --bare", "fatal: repository 'https://example.com/org/missing.git/' not found\n",
      128,
    ),
  ])
  let missing_access = GitCliAccess::with_remote(
    missing_runner,
    wconfig(missing_root),
  )
  match
    missing_access.prepare(
      wsource(missing_url, None, None, None),
      wallow_policy(),
      wtoken(),
    ) {
    Ok(_) => abort("missing repository must fail")
    Err(e) =>
      match classify_remote_failure(e) {
        Some(RepositoryNotFound) => ()
        _ => abort("expected repository-not-found: " + e.message())
      }
  }
}

///|
test "a wall-clock timeout is classified before the exit code is read" {
  let root = wfresh_root("timeout")
  let (runner, calls) = wscripted([wtimeout("clone --bare")])
  let access = GitCliAccess::with_remote(runner, wconfig(root))
  match
    access.prepare(
      wsource("https://example.com/org/repo.git", None, None, None),
      wallow_policy(),
      wtoken(),
    ) {
    Ok(_) => abort("timeout must fail")
    Err(e) => {
      match classify_remote_failure(e) {
        Some(TimedOut) => ()
        _ => abort("expected timed-out: " + e.message())
      }
      assert_true(e.message().contains("wall-clock limit"), msg=e.message())
      assert_true(e.message().contains("remote-timed-out"), msg=e.message())
    }
  }
  assert_true(calls.length() == 1, msg="timeout aborts the sequence")
  assert_true(!fs_exists(wcache_repo(root, "https://example.com/org/repo.git")))
}

// ---------------------------------------------------------------------------
// Protocol whitelist / plaintext HTTP
// ---------------------------------------------------------------------------

///|
test "unsupported schemes and unsafe urls are rejected without invocation" {
  let cases = [
    "ssh://example.com/o/r.git", "git://example.com/o/r.git", "ext::sh -c evil",
    "/tmp/local/repo.git", "C:/repos/local.git", "https://example.com/o/r.git?token=abc",
    "https://example.com/o/r.git#frag",
  ]
  let mut index = 0
  for url in cases {
    let root = wfresh_root("scheme-" + index.to_string())
    let (runner, calls) = wscripted([])
    let access = GitCliAccess::with_remote(runner, wconfig(root))
    match
      access.prepare(wsource(url, None, None, None), wallow_policy(), wtoken()) {
      Ok(_) => abort("url must be rejected: " + url)
      Err(e) => {
        assert_true(calls.length() == 0, msg="no git invocation for " + url)
        if url.contains("ssh:") || url.contains("git:") {
          match classify_remote_failure(e) {
            Some(ProtocolRejected) => ()
            _ => abort("expected protocol-rejected for " + url)
          }
        }
      }
    }
    index = index + 1
  }
}

///|
test "plaintext http is rejected by default and warns when explicitly allowed" {
  let root = wfresh_root("plaintext")
  let url = "http://example.com/org/repo.git"
  let (runner, calls) = wscripted([])
  let access = GitCliAccess::with_remote(runner, wconfig(root))
  match
    access.prepare(wsource(url, None, None, None), wallow_policy(), wtoken()) {
    Ok(_) => abort("plaintext http must be rejected by default")
    Err(e) => {
      match classify_remote_failure(e) {
        Some(ProtocolRejected) => ()
        _ => abort("expected protocol-rejected: " + e.message())
      }
      assert_true(calls.length() == 0, msg="no invocation")
    }
  }
  let allowed_root = wfresh_root("plaintext-allowed")
  let credential = match RemoteCredential::make("user", "token123") {
    Ok(credential) => credential
    Err(e) => abort("credential fixture: " + e.message())
  }
  let config = wconfig(allowed_root)
    .with_insecure_http(true)
    .with_credential(credential)
  let (allowed_runner, _) = wscripted([
    wstep("clone --bare", ""),
    wstep("rev-parse --verify HEAD^{commit}", wcommit1() + "\n"),
    wstep("ls-tree -r -l -z --full-tree", wstandard_tree()),
  ])
  let allowed = GitCliAccess::with_remote(allowed_runner, config)
  match
    allowed.prepare(wsource(url, None, None, None), wallow_policy(), wtoken()) {
    Ok(_) => ()
    Err(e) => abort("explicit plaintext http must be allowed: " + e.message())
  }
  let warnings = allowed.warnings()
  let mut saw_plaintext = false
  let mut saw_credential = false
  for warning in warnings {
    if warning.contains("plaintext") {
      saw_plaintext = true
    }
    if warning.contains("credential") {
      saw_credential = true
    }
  }
  assert_true(saw_plaintext, msg="plaintext warning recorded")
  assert_true(saw_credential, msg="credential warning recorded")
}

///|
test "file protocol is rejected unless explicitly enabled for tests" {
  let root = wfresh_root("file-protocol")
  let url = "file:///tmp/some/remote.git"
  let (runner, calls) = wscripted([])
  let access = GitCliAccess::with_remote(runner, wconfig(root))
  match
    access.prepare(wsource(url, None, None, None), wallow_policy(), wtoken()) {
    Ok(_) => abort("file protocol must be rejected by default")
    Err(e) => {
      match classify_remote_failure(e) {
        Some(ProtocolRejected) => ()
        _ => abort("expected protocol-rejected: " + e.message())
      }
      assert_true(calls.length() == 0, msg="no invocation")
    }
  }
}

// ---------------------------------------------------------------------------
// Cancellation / limits / admissibility
// ---------------------------------------------------------------------------

///|
test "cancellation before a remote prepare runs no git command" {
  let root = wfresh_root("cancel-before")
  let (runner, calls) = wscripted([])
  let access = GitCliAccess::with_remote(runner, wconfig(root))
  let cancel = wtoken()
  cancel.cancel()
  match
    access.prepare(
      wsource("https://example.com/org/repo.git", None, None, None),
      wallow_policy(),
      cancel,
    ) {
    Ok(_) => abort("cancelled prepare must fail")
    Err(e) => assert_true(e.message() == "cancelled", msg=e.message())
  }
  assert_true(calls.length() == 0, msg="no invocation")
  assert_true(access.prepared_count() == 0, msg="no snapshot")
}

///|
test "cancellation after the clone stops before resolving a snapshot" {
  let root = wfresh_root("cancel-after")
  let cancel = wtoken()
  let (runner, calls) = wscripted([wcancelling("clone --bare", "", cancel)])
  let access = GitCliAccess::with_remote(runner, wconfig(root))
  match
    access.prepare(
      wsource("https://example.com/org/repo.git", None, None, None),
      wallow_policy(),
      cancel,
    ) {
    Ok(_) => abort("cancelled prepare must fail")
    Err(e) => assert_true(e.message() == "cancelled", msg=e.message())
  }
  assert_true(
    calls.length() == 1,
    msg="clone ran, then cancellation was observed",
  )
  assert_true(access.prepared_count() == 0, msg="no snapshot published")
}

///|
test "remote inventory over-limit is classified as a limit failure" {
  let root = wfresh_root("limit")
  let url = "https://example.com/org/repo.git"
  let (runner, _) = wscripted([
    wstep("clone --bare", ""),
    wstep("rev-parse --verify HEAD^{commit}", wcommit1() + "\n"),
    wstep("ls-tree -r -l -z --full-tree", wstandard_tree()),
  ])
  let access = GitCliAccess::with_remote(runner, wconfig(root))
  match
    access.prepare(
      wsource(url, None, None, None),
      wpolicy(1, 1000000),
      wtoken(),
    ) {
    Ok(_) => abort("max_files=1 must fail with 2 eligible files")
    Err(e) => {
      match classify_remote_failure(e) {
        Some(LimitExceeded) => ()
        _ => abort("expected limit-exceeded: " + e.message())
      }
      assert_true(e.message().contains("max_files=1"), msg=e.message())
    }
  }
}

// ---------------------------------------------------------------------------
// Credential / environment injection
// ---------------------------------------------------------------------------

///|
test "credentials and proxy passwords only enter the child environment" {
  let token = "ghp_ENV_ONLY_TOKEN"
  let credential = match RemoteCredential::make("user", token) {
    Ok(credential) => credential
    Err(e) => abort("credential fixture: " + e.message())
  }
  let proxied = match
    RemoteGitConfig::make().with_proxy("http://proxy.example:3128") {
    Ok(config) => config
    Err(e) => abort("config fixture: " + e.message())
  }
  let config = match proxied.with_proxy_credentials("proxyuser", "s3cret") {
    Ok(config) => config
    Err(e) => abort("config fixture: " + e.message())
  }
  let config = config.with_credential(credential)
  let env = match
    build_remote_env(
      config,
      "C:/cache/empty.gitconfig",
      Some("C:/cache/askpass.cmd"),
    ) {
    Ok(env) => env
    Err(e) => abort("env fixture: " + e.message())
  }
  let command = match
    GitCommand::with_environment(
      "git",
      ["clone", "--", "https://example.com/o/r.git", "C:/cache/repo"],
      "",
      env,
    ) {
    Ok(command) => command
    Err(e) => abort("command fixture: " + e.message())
  }
  let line = wjoin(command)
  assert_true(!line.contains(token), msg=line)
  assert_true(!line.contains("s3cret"), msg=line)
  let mut saw_secret_env = false
  let mut saw_askpass = false
  let mut saw_proxy_auth = false
  let mut saw_protocol = false
  let mut saw_ca = false
  for entry in env.overrides() {
    if entry.contains(REMOTE_ASKPASS_SECRET_ENV + "=" + token) {
      saw_secret_env = true
    }
    if entry.has_prefix("GIT_ASKPASS=") {
      saw_askpass = true
    }
    if entry.has_prefix("https_proxy=") && entry.contains("s3cret") {
      saw_proxy_auth = true
    }
    if entry.has_prefix("GIT_ALLOW_PROTOCOL=") {
      saw_protocol = true
    }
    if entry.has_prefix("GIT_CONFIG_GLOBAL=") {
      saw_ca = true
    }
  }
  assert_true(saw_secret_env, msg="secret injected through the environment")
  assert_true(saw_askpass, msg="askpass helper configured")
  assert_true(
    saw_proxy_auth,
    msg="proxy password injected through the environment",
  )
  assert_true(saw_protocol, msg="protocol allow-list injected")
  assert_true(saw_ca, msg="global git config neutralized")
  assert_true(
    env.prefixes().length() > 0 && env.prefixes()[0] == "GIT_",
    msg="hardened prefix list applied",
  )
}
