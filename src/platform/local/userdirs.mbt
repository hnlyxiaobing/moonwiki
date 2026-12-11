// platform/local: user directory resolution.
//
// Reading the environment is a boundary operation: `UserDirs::resolve`
// snapshots the environment exactly once and returns `Result`, so a missing
// or malformed home directory is an actionable error, never a panic. Tests and
// embedders can inject a lookup table through `UserDirs::resolve_with`, which
// keeps the default paths deterministic and machine-independent under test.

///|
/// Errors returned by [`UserDirs::resolve`] / [`UserDirs::resolve_with`].
#derive(Eq, Debug)
pub enum HomeError {
  /// Neither `HOME` nor `USERPROFILE` is set.
  MissingHome
  /// The home directory is present but empty or invalid (for example NUL).
  InvalidHome(String)
}

///|
/// Render a stable, human-readable diagnostic for the error.
pub fn HomeError::message(self : HomeError) -> String {
  match self {
    MissingHome => "home directory is not set (HOME/USERPROFILE missing)"
    InvalidHome(reason) => "invalid home directory: " + reason
  }
}

///|
/// Resolved per-user directories.
///
/// All paths use forward slashes and have no trailing separator, so they are
/// comparable and can be joined with `/` on every platform.
pub struct UserDirs {
  priv home : String
  priv config : String
  priv cache : String
}

///|
/// Resolve the user directories from the process environment.
///
/// The environment is read once (`get_env_vars`), then resolution is pure.
/// An injected `home_override` always wins over the environment.
pub fn UserDirs::resolve(
  home_override : String?,
) -> Result[UserDirs, HomeError] {
  let env = @env.get_env_vars()
  UserDirs::resolve_with(home_override, fn(key) { env_lookup(env, key) })
}

///|
/// Look one variable up in a snapshot taken by `@env.get_env_vars()`.
///
/// The snapshot is a case-sensitive map, while Windows environment variable
/// names are case-insensitive; a process started by a shell that changed the
/// case (for example `Home`) would otherwise be missed. Exact matching is tried
/// first; on Windows only, a case-insensitive fallback follows. POSIX keeps
/// exact matching because variable names are case-sensitive there.
fn env_lookup(env : Map[String, String], key : String) -> String? {
  match env.get(key) {
    Some(value) => Some(value)
    None => env_lookup_fallback(env, key)
  }
}

///|
/// Case-insensitive environment lookup on Windows.
#cfg(platform="windows")
fn env_lookup_fallback(env : Map[String, String], key : String) -> String? {
  for pair in env.iter() {
    if pair.0.equal_ignore_ascii_case(key) {
      return Some(pair.1)
    }
  }
  None
}

///|
/// POSIX variable names are case-sensitive: no fallback.
#cfg(not(platform="windows"))
fn env_lookup_fallback(
  _env : Map[String, String],
  _key : String,
) -> String? {
  None
}

///|
/// Resolve the user directories from an explicit lookup function.
///
/// Lookup order for the home directory: `home_override`, then `HOME`, then
/// `USERPROFILE`. A missing home is [`HomeError::MissingHome`]; an empty or
/// NUL-containing home is [`HomeError::InvalidHome`].
///
/// Config directory: platform-specific environment (`APPDATA` on Windows,
/// `XDG_CONFIG_HOME` elsewhere) when set and non-empty, otherwise a platform
/// default under the home directory. The cache directory follows the same
/// rule with `LOCALAPPDATA` / `XDG_CACHE_HOME`.
pub fn UserDirs::resolve_with(
  home_override : String?,
  lookup : (String) -> String?,
) -> Result[UserDirs, HomeError] {
  let home = match home_override {
    Some(value) => {
      if value.length() == 0 {
        return Err(InvalidHome("home override is empty"))
      }
      value
    }
    None =>
      match non_empty(lookup("HOME")) {
        Some(value) => value
        None =>
          match non_empty(lookup("USERPROFILE")) {
            Some(value) => value
            None => return Err(MissingHome)
          }
      }
  }
  if home.contains_code_unit(0) {
    return Err(InvalidHome("home contains a NUL byte"))
  }
  let normalized_home = clean_dir(home)
  if normalized_home.length() == 0 {
    return Err(InvalidHome("home is empty after normalization"))
  }
  let config = match non_empty(lookup(config_env_key())) {
    Some(value) =>
      match checked_dir(value, "config directory") {
        Ok(clean) => clean
        Err(error) => return Err(error)
      }
    None => default_config_dir(normalized_home)
  }
  let cache = match non_empty(lookup(cache_env_key())) {
    Some(value) =>
      match checked_dir(value, "cache directory") {
        Ok(clean) => clean
        Err(error) => return Err(error)
      }
    None => default_cache_dir(normalized_home)
  }
  Ok(UserDirs::{ home: normalized_home, config, cache, })
}

///|
/// The user's home directory.
pub fn UserDirs::home(self : UserDirs) -> String {
  self.home
}

///|
/// The directory for persistent configuration (`config.toml`, credentials).
pub fn UserDirs::config_dir(self : UserDirs) -> String {
  self.config
}

///|
/// The directory for disposable caches.
pub fn UserDirs::cache_dir(self : UserDirs) -> String {
  self.cache
}

///|
/// Treat an absent or empty environment value as "not set".
fn non_empty(value : String?) -> String? {
  match value {
    Some(text) => if text.length() == 0 { None } else { Some(text) }
    None => None
  }
}

///|
/// Fold separators to `/` and drop trailing separators (except for a lone
/// root such as `/` or `C:`).
fn clean_dir(path : String) -> String {
  let unified = path.replace_all(old="\\", new="/")
  let mut end = unified.length()
  while end > 1 && unified.at(end - 1) == 47 {
    end = end - 1
  }
  if end == unified.length() {
    unified
  } else {
    unified[:end].to_owned()
  }
}

///|
/// Validate an environment-provided directory value (NUL / C0 control bytes
/// are rejected) and normalize its separators.
fn checked_dir(value : String, label : String) -> Result[String, HomeError] {
  if value.contains_code_unit(0) {
    return Err(InvalidHome(label + " contains a NUL byte"))
  }
  for c in value {
    if c.to_int() < 0x20 {
      return Err(InvalidHome(label + " contains a control character"))
    }
  }
  Ok(clean_dir(value))
}

///|
/// Environment variable holding the platform config directory.
#cfg(platform="windows")
fn config_env_key() -> String {
  "APPDATA"
}

///|
#cfg(not(platform="windows"))
fn config_env_key() -> String {
  "XDG_CONFIG_HOME"
}

///|
/// Environment variable holding the platform cache directory.
#cfg(platform="windows")
fn cache_env_key() -> String {
  "LOCALAPPDATA"
}

///|
#cfg(not(platform="windows"))
fn cache_env_key() -> String {
  "XDG_CACHE_HOME"
}

///|
#cfg(platform="windows")
fn default_config_dir(home : String) -> String {
  home + "/AppData/Roaming"
}

///|
#cfg(not(platform="windows"))
fn default_config_dir(home : String) -> String {
  home + "/.config"
}

///|
#cfg(platform="windows")
fn default_cache_dir(home : String) -> String {
  home + "/AppData/Local"
}

///|
#cfg(not(platform="windows"))
fn default_cache_dir(home : String) -> String {
  home + "/.cache"
}
