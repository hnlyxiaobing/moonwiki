// Blackbox L0 tests for platform:local user directory resolution.

///|
fn lookup(pairs : Array[(String, String)]) -> (String) -> String? {
  let map : Map[String, String] = Map(pairs)
  fn(key) { map.get(key) }
}

///|
fn resolve_or_fail(
  home_override : String?,
  env : Array[(String, String)],
) -> @local.UserDirs raise {
  match @local.UserDirs::resolve_with(home_override, lookup(env)) {
    Ok(dirs) => dirs
    Err(error) => fail("unexpected error: " + error.message())
  }
}

///|
test "injected home takes precedence over the environment" {
  let dirs = resolve_or_fail(Some("/injected/home"), [
    ("HOME", "/env/home"),
    ("USERPROFILE", "/env/profile"),
  ])
  inspect(dirs.home(), content="/injected/home")
}

///|
test "HOME is used when no home is injected" {
  let dirs = resolve_or_fail(None, [("HOME", "/home/alice")])
  inspect(dirs.home(), content="/home/alice")
}

///|
test "USERPROFILE is the fallback when HOME is missing" {
  let dirs = resolve_or_fail(None, [("USERPROFILE", "D:/Users/alice")])
  inspect(dirs.home(), content="D:/Users/alice")
}

///|
test "empty environment values fall through to the next home variable" {
  let dirs = resolve_or_fail(None, [
    ("HOME", ""),
    ("USERPROFILE", "D:/Users/alice"),
  ])
  inspect(dirs.home(), content="D:/Users/alice")
}

///|
test "missing home variables report an error instead of panicking" {
  match @local.UserDirs::resolve_with(None, lookup([])) {
    Ok(_) => fail("missing home must be an error")
    Err(error) => assert_true(error is @local.MissingHome, msg=error.message())
  }
}

///|
test "empty injected home is rejected" {
  match
    @local.UserDirs::resolve_with(Some(""), lookup([("HOME", "/env/home")])) {
    Ok(_) => fail("empty override must be rejected")
    Err(error) =>
      assert_true(error is @local.InvalidHome(_), msg=error.message())
  }
}

///|
test "NUL in the home directory is rejected" {
  match @local.UserDirs::resolve_with(Some("/home/\u{0}x"), lookup([])) {
    Ok(_) => fail("NUL home must be rejected")
    Err(error) =>
      assert_true(error is @local.InvalidHome(_), msg=error.message())
  }
}

///|
test "separators are normalized and trailing separators dropped" {
  let dirs = resolve_or_fail(Some("C:\\Users\\alice\\"), [])
  inspect(dirs.home(), content="C:/Users/alice")
  assert_false(dirs.config_dir().has_suffix("/"), msg=dirs.config_dir())
  assert_false(dirs.cache_dir().has_suffix("/"), msg=dirs.cache_dir())
}

///|
#cfg(platform="windows")
fn default_config_path(home : String) -> String {
  home + "/AppData/Roaming"
}

///|
#cfg(not(platform="windows"))
fn default_config_path(home : String) -> String {
  home + "/.config"
}

///|
#cfg(platform="windows")
fn default_cache_path(home : String) -> String {
  home + "/AppData/Local"
}

///|
#cfg(not(platform="windows"))
fn default_cache_path(home : String) -> String {
  home + "/.cache"
}

///|
test "config and cache use platform defaults when no override is set" {
  let dirs = resolve_or_fail(Some("/home/alice"), [])
  inspect(dirs.config_dir(), content=default_config_path("/home/alice"))
  inspect(dirs.cache_dir(), content=default_cache_path("/home/alice"))
}

///|
#cfg(platform="windows")
fn config_env_pair() -> (String, String) {
  ("APPDATA", "D:/roaming")
}

///|
#cfg(not(platform="windows"))
fn config_env_pair() -> (String, String) {
  ("XDG_CONFIG_HOME", "/xdg/config")
}

///|
#cfg(platform="windows")
fn cache_env_pair() -> (String, String) {
  ("LOCALAPPDATA", "D:/local")
}

///|
#cfg(not(platform="windows"))
fn cache_env_pair() -> (String, String) {
  ("XDG_CACHE_HOME", "/xdg/cache")
}

///|
test "platform config and cache environment variables win over defaults" {
  let config_pair = config_env_pair()
  let cache_pair = cache_env_pair()
  let dirs = resolve_or_fail(None, [
    ("HOME", "/home/alice"),
    (config_pair.0, config_pair.1),
    (cache_pair.0, cache_pair.1),
  ])
  inspect(dirs.config_dir(), content=config_pair.1)
  inspect(dirs.cache_dir(), content=cache_pair.1)
}

///|
test "config environment values with NUL are rejected" {
  let pair = config_env_pair()
  match
    @local.UserDirs::resolve_with(
      None,
      lookup([("HOME", "/home/alice"), (pair.0, "/cfg\u{0}dir")]),
    ) {
    Ok(_) => fail("NUL in config environment value must be rejected")
    Err(error) =>
      assert_true(error is @local.InvalidHome(_), msg=error.message())
  }
}

///|
test "resolve reads the process environment once without panicking" {
  match @local.UserDirs::resolve(None) {
    Ok(dirs) => assert_true(dirs.home().length() > 0)
    Err(error) =>
      match error {
        MissingHome => ()
        InvalidHome(_) => ()
      }
  }
}
