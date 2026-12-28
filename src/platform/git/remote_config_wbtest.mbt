///|
fn wconfig_ok(
  result : Result[RemoteGitConfig, @spi.SpiError],
) -> RemoteGitConfig {
  match result {
    Ok(config) => config
    Err(e) => abort("config fixture: " + e.message())
  }
}

///|
fn wcredential_ok(
  result : Result[RemoteCredential, @spi.SpiError],
) -> RemoteCredential {
  match result {
    Ok(credential) => credential
    Err(e) => abort("credential fixture: " + e.message())
  }
}

///|
fn wcache_path(result : Result[String, @spi.SpiError]) -> String {
  match result {
    Ok(path) => path
    Err(e) => abort("cache path fixture: " + e.message())
  }
}

///|
test "remote config defaults are deterministic and documented" {
  let config = RemoteGitConfig::make()
  assert_true(config.command_timeout_ms() == 300000, msg="5 minute default")
  assert_true(config.max_cache_bytes() == 1073741824L, msg="1 GiB default")
  assert_true(config.max_cache_files() == 500000, msg="500k files default")
  assert_true(!config.allows_insecure_http(), msg="http disabled by default")
  assert_true(!config.allows_file_protocol(), msg="file disabled by default")
}

///|
test "remote config validates proxy, CA, timeout and cache limits" {
  let config = RemoteGitConfig::make()
  match config.with_proxy("ftp://proxy") {
    Ok(_) => abort("non-http proxy must be rejected")
    Err(e) => assert_true(e.message().contains("proxy"), msg=e.message())
  }
  match config.with_proxy("http://user:pw@proxy:3128") {
    Ok(_) => abort("proxy userinfo must be rejected")
    Err(e) => assert_true(e.message().contains("userinfo"), msg=e.message())
  }
  let proxied = wconfig_ok(config.with_proxy("http://proxy:3128"))
  match proxied.with_proxy_credentials("user", "pa:ss@word") {
    Ok(_) => abort("unsafe proxy password characters must be rejected")
    Err(e) =>
      assert_true(e.message().contains("proxy password"), msg=e.message())
  }
  let _ = wconfig_ok(proxied.with_proxy_credentials("user", "s3cret"))
  match RemoteGitConfig::make().with_proxy_credentials("user", "s3cret") {
    Ok(_) => abort("proxy credentials require a proxy URL")
    Err(e) => assert_true(e.message().contains("proxy URL"), msg=e.message())
  }
  match config.with_ca_bundle("") {
    Ok(_) => abort("empty CA bundle must be rejected")
    Err(e) => assert_true(e.message().contains("CA bundle"), msg=e.message())
  }
  let _ = wconfig_ok(config.with_no_proxy("localhost,127.0.0.1,.internal"))
  match config.with_no_proxy("bad\u{0}host") {
    Ok(_) => abort("control character in no_proxy must be rejected")
    Err(e) => assert_true(e.message().contains("control"), msg=e.message())
  }
  match config.with_command_timeout_ms(0) {
    Ok(_) => abort("zero timeout must be rejected")
    Err(e) => assert_true(e.message().contains("timeout"), msg=e.message())
  }
  match config.with_command_timeout_ms(3600001) {
    Ok(_) => abort("over-long timeout must be rejected")
    Err(e) => assert_true(e.message().contains("timeout"), msg=e.message())
  }
  match config.with_cache_limits(-1L, 10) {
    Ok(_) => abort("negative cache limit must be rejected")
    Err(e) => assert_true(e.message().contains("cache limits"), msg=e.message())
  }
  match config.with_cache_root("relative/cache") {
    Ok(_) => abort("relative cache root must be rejected")
    Err(e) => assert_true(e.message().contains("absolute"), msg=e.message())
  }
  match config.with_cache_root("C:/Users/example/AppData/Local") {
    Ok(_) => ()
    Err(e) => abort("absolute cache root rejected: " + e.message())
  }
}

///|
test "remote credential accepts token text and never echoes a rejected secret" {
  let credential = wcredential_ok(
    RemoteCredential::make("x-access-token", "ghp_TOKEN-abc.123"),
  )
  assert_true(credential.username() == "x-access-token", msg="username")
  match RemoteCredential::make("", "secret") {
    Ok(_) => abort("empty username must be rejected")
    Err(e) => assert_true(e.message().contains("username"), msg=e.message())
  }
  match RemoteCredential::make("user", "") {
    Ok(_) => abort("empty secret must be rejected")
    Err(e) => assert_true(e.message().contains("secret"), msg=e.message())
  }
  match RemoteCredential::make("user", "bad secret with spaces") {
    Ok(_) => abort("unsafe secret must be rejected")
    Err(e) => {
      assert_true(
        e.message().contains("unsupported character"),
        msg=e.message(),
      )
      assert_true(
        !e.message().contains("bad secret with spaces"),
        msg=e.message(),
      )
    }
  }
}

///|
test "remote cache path is deterministic, sanitized and rooted" {
  let url = "https://example.com/org/repo.git"
  let first = wcache_path(remote_cache_path("C:/cache/moonwiki", url))
  let second = wcache_path(remote_cache_path("C:/cache/moonwiki", url))
  assert_true(first == second, msg="same url maps to the same cache")
  assert_true(first.has_prefix("C:/cache/moonwiki/repos/"), msg=first)
  assert_true(first.contains("repo-g"), msg=first)
  let other = wcache_path(remote_cache_path("C:/cache/moonwiki", url + "x"))
  assert_true(other != first, msg="different urls map to different caches")
  let trailing = wcache_path(remote_cache_path("C:/cache/moonwiki/", url))
  assert_true(trailing == first, msg=trailing)
}

///|
test "a crafted url cannot escape the cache root" {
  let hostile = "https://example.com/../../../evil/..%2f..%2fstate.git"
  let path = wcache_path(remote_cache_path("/tmp/cache", hostile))
  assert_true(path.has_prefix("/tmp/cache/repos/"), msg=path)
  assert_true(!path.contains(".."), msg=path)
  assert_true(!path.contains("\\"), msg=path)
  let weird = wcache_path(remote_cache_path("/tmp/cache", "file:///"))
  assert_true(weird.has_prefix("/tmp/cache/repos/"), msg=weird)
}

///|
test "failure class tokens are stable and map to access/limit classes" {
  assert_true(
    RemoteFailure::NetworkUnreachable.token() == "remote-network-unreachable",
    msg="network token",
  )
  assert_true(
    RemoteFailure::AuthenticationFailed.token() ==
    "remote-authentication-failed",
    msg="auth token",
  )
  assert_true(
    RemoteFailure::RepositoryNotFound.token() == "remote-repository-not-found",
    msg="not-found token",
  )
  assert_true(
    RemoteFailure::TimedOut.token() == "remote-timed-out",
    msg="timeout",
  )
  assert_true(
    RemoteFailure::LimitExceeded.token() == "remote-limit-exceeded",
    msg="limit token",
  )
  assert_true(
    RemoteFailure::ProtocolRejected.token() == "remote-protocol-rejected",
    msg="protocol token",
  )
  assert_true(
    RemoteFailure::NetworkUnreachable.is_access_failure(),
    msg="access",
  )
  assert_true(RemoteFailure::TimedOut.is_access_failure(), msg="timeout access")
  assert_true(
    !RemoteFailure::LimitExceeded.is_access_failure(),
    msg="limit is not an access failure",
  )
  assert_true(
    RemoteFailure::LimitExceeded.is_limit_exceeded(),
    msg="limit classified",
  )
  assert_true(
    !RemoteFailure::AuthenticationFailed.is_limit_exceeded(),
    msg="auth is not a limit",
  )
}

///|
test "classify_remote_failure reads the token out of either SpiError variant" {
  let invalid = @spi.InvalidSource(
    "remote-network-unreachable: unable to access remote",
  )
  match classify_remote_failure(invalid) {
    Some(NetworkUnreachable) => ()
    _ => abort("network token must classify")
  }
  let provider = @spi.Provider("remote-limit-exceeded: too big")
  match classify_remote_failure(provider) {
    Some(LimitExceeded) => ()
    _ => abort("limit token must classify")
  }
  match classify_remote_failure(@spi.Cancelled) {
    Some(_) => abort("cancellation is not a remote failure")
    None => ()
  }
  match classify_remote_failure(@spi.InvalidArgument("nope")) {
    Some(_) => abort("argument errors are not remote failures")
    None => ()
  }
}

///|
test "hardened remote environment policy drops loader and python state but keeps proxy variables" {
  let policy = git_remote_environment_policy()
  let prefixes = policy.prefixes()
  let mut saw_git = false
  let mut saw_ld = false
  let mut saw_dyld = false
  let mut saw_python = false
  let mut saw_proxy = false
  for prefix in prefixes {
    if prefix == "GIT_" {
      saw_git = true
    }
    if prefix == "LD_" {
      saw_ld = true
    }
    if prefix == "DYLD_" {
      saw_dyld = true
    }
    if prefix == "PYTHON" {
      saw_python = true
    }
    if prefix == "HTTPS_PROXY" ||
      prefix == "HTTP_PROXY" ||
      prefix == "https_proxy" ||
      prefix == "http_proxy" {
      saw_proxy = true
    }
  }
  assert_true(saw_git, msg="GIT_ dropped")
  assert_true(saw_ld, msg="LD_ dropped")
  assert_true(saw_dyld, msg="DYLD_ dropped")
  assert_true(saw_python, msg="PYTHON dropped")
  assert_true(
    !saw_proxy,
    msg="proxy variables are inherited so git respects HTTP(S)_PROXY/NO_PROXY",
  )
  let overrides = policy.overrides()
  let mut prompt_off = false
  let mut no_system = false
  for entry in overrides {
    if entry == "GIT_TERMINAL_PROMPT=0" {
      prompt_off = true
    }
    if entry == "GIT_CONFIG_NOSYSTEM=1" {
      no_system = true
    }
  }
  assert_true(prompt_off, msg="terminal prompt disabled")
  assert_true(no_system, msg="system config disabled")
}

///|
test "environment policy validation rejects malformed prefixes and overrides" {
  match GitEnvPolicy::make([""], []) {
    Ok(_) => abort("empty prefix must be rejected")
    Err(e) => assert_true(e.message().contains("prefix"), msg=e.message())
  }
  match GitEnvPolicy::make(["A=B"], []) {
    Ok(_) => abort("'=' in prefix must be rejected")
    Err(e) => assert_true(e.message().contains("'='"), msg=e.message())
  }
  match GitEnvPolicy::make([], ["NO_VALUE"]) {
    Ok(_) => abort("override without '=' must be rejected")
    Err(e) => assert_true(e.message().contains("NAME=VALUE"), msg=e.message())
  }
  match GitEnvPolicy::make([], ["A=\u{0}"]) {
    Ok(_) => abort("control character must be rejected")
    Err(e) => assert_true(e.message().contains("control"), msg=e.message())
  }
  let policy = match GitEnvPolicy::make(["GIT_"], ["GIT_TERMINAL_PROMPT=0"]) {
    Ok(p) => p
    Err(e) => abort("policy fixture: " + e.message())
  }
  let extended = match
    policy.with_overrides(["GIT_ALLOW_PROTOCOL=https:file", "GIT_ASKPASS=C:/x"]) {
    Ok(p) => p
    Err(e) => abort("override fixture: " + e.message())
  }
  assert_true(extended.overrides().length() == 3, msg="two overrides appended")
  let replaced = match extended.with_overrides(["git_terminal_prompt=1"]) {
    Ok(p) => p
    Err(e) => abort("replace fixture: " + e.message())
  }
  assert_true(replaced.overrides().length() == 3, msg="replaced, not appended")
  let mut prompt_entries = 0
  for entry in replaced.overrides() {
    if entry.to_lower().has_prefix("git_terminal_prompt=") {
      prompt_entries = prompt_entries + 1
      assert_true(entry == "git_terminal_prompt=1", msg=entry)
    }
  }
  assert_true(prompt_entries == 1, msg="exactly one prompt override")
}

///|
#cfg(platform="windows")
test "askpass helper source carries env indirection and no secret (windows)" {
  let source = remote_askpass_script_source()
  assert_true(source.contains(REMOTE_ASKPASS_USERNAME_ENV), msg="username env")
  assert_true(source.contains(REMOTE_ASKPASS_SECRET_ENV), msg="secret env")
  assert_true(source.contains("findstr"), msg="prompt dispatch")
  assert_true(!source.contains("ghp_"), msg="no token-shaped value")
}

///|
#cfg(not(platform="windows"))
test "askpass helper source carries env indirection and no secret (posix)" {
  let source = remote_askpass_script_source()
  assert_true(source.contains(REMOTE_ASKPASS_USERNAME_ENV), msg="username env")
  assert_true(source.contains(REMOTE_ASKPASS_SECRET_ENV), msg="secret env")
  assert_true(source.contains("#!/bin/sh"), msg="posix shebang")
  assert_true(!source.contains("ghp_"), msg="no token-shaped value")
}

///|
test "revision selector helpers reject unsafe git fragments" {
  match validate_revision_text("branch", "") {
    Ok(_) => abort("empty selector must be rejected")
    Err(e) => assert_true(e.message().contains("empty"), msg=e.message())
  }
  match validate_revision_text("branch", "-main") {
    Ok(_) => abort("option-like selector must be rejected")
    Err(e) => assert_true(e.message().contains("'-'"), msg=e.message())
  }
  match validate_revision_text("tag", "v1..v2") {
    Ok(_) => abort("ambiguous range selector must be rejected")
    Err(e) => assert_true(e.message().contains(".."), msg=e.message())
  }
  for bad in ["a b", "a^b", "a~1", "a:b", "a?b", "a*b", "a[b", "a\\b"] {
    match validate_revision_text("branch", bad) {
      Ok(_) => abort("unsafe selector accepted: " + bad)
      Err(_) => ()
    }
  }
  match validate_revision_text("branch", "feature/x-2.0") {
    Ok(_) => ()
    Err(e) => abort("valid branch rejected: " + e.message())
  }
}

///|
test "selector validation enforces a single revision source" {
  let both = @spi.Source::make_git(
    "https://example.com/o/r.git",
    Some("main"),
    Some("v1"),
    None,
    "",
  )
  let source = match both {
    Ok(source) => source
    Err(e) => abort("source fixture: " + e.message())
  }
  match select_remote_revision(source) {
    Ok(_) => abort("branch+tag must be rejected")
    Err(e) => assert_true(e.message().contains("at most one"), msg=e.message())
  }
  let all = @spi.Source::make_git(
    "https://example.com/o/r.git",
    Some("main"),
    Some("v1"),
    Some("deadbeef"),
    "",
  )
  let tripled = match all {
    Ok(source) => source
    Err(e) => abort("source fixture: " + e.message())
  }
  match select_remote_revision(tripled) {
    Ok(_) => abort("branch+tag+commit must be rejected")
    Err(e) => assert_true(e.message().contains("at most one"), msg=e.message())
  }
  let default_source = @spi.Source::make_git(
    "https://example.com/o/r.git",
    None,
    None,
    None,
    "",
  )
  let plain = match default_source {
    Ok(source) => source
    Err(e) => abort("source fixture: " + e.message())
  }
  match select_remote_revision(plain) {
    Ok(Default) => ()
    Ok(_) => abort("no selector must be the default revision")
    Err(e) => abort("default selector rejected: " + e.message())
  }
}

///|
test "custom remote credential username validates and reaches the askpass environment" {
  match validate_remote_username("alice") {
    Ok(_) => ()
    Err(e) => abort("valid username rejected: " + e.message())
  }
  match validate_remote_username("") {
    Ok(_) => abort("empty username must be rejected")
    Err(e) => assert_true(e.message().contains("username"), msg=e.message())
  }
  match validate_remote_username("bad user") {
    Ok(_) => abort("unsafe username must be rejected")
    Err(e) => {
      assert_true(
        e.message().contains("unsupported character"),
        msg=e.message(),
      )
      assert_true(!e.message().contains("bad user"), msg=e.message())
    }
  }
  let credential = wcredential_ok(
    RemoteCredential::make("alice", "loopback-secret-1234"),
  )
  assert_true(credential.username() == "alice", msg="custom username kept")
  let config = RemoteGitConfig::make().with_credential(credential)
  let env = match
    build_remote_env(config, "/tmp/empty.gitconfig", Some("/tmp/askpass")) {
    Ok(env) => env
    Err(e) => abort("remote env: " + e.message())
  }
  let mut saw_username = false
  let mut saw_secret = false
  for entry in env.overrides() {
    if entry == REMOTE_ASKPASS_USERNAME_ENV + "=alice" {
      saw_username = true
    }
    if entry == REMOTE_ASKPASS_SECRET_ENV + "=loopback-secret-1234" {
      saw_secret = true
    }
  }
  assert_true(saw_username, msg="askpass username env carries custom username")
  assert_true(saw_secret, msg="askpass secret env carries token")
  assert_true(
    !remote_askpass_script_source().contains("loopback-secret-1234"),
    msg="secret never embedded in askpass script",
  )
}
