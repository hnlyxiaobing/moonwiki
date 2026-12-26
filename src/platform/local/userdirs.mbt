///|
#derive(Eq, Debug)
pub enum HomeError {
  MissingHome
  InvalidHome(String)
}

///|
pub fn HomeError::message(self : HomeError) -> String {
  match self {
    MissingHome => "home directory is not set (HOME/USERPROFILE missing)"
    InvalidHome(reason) => "invalid home directory: " + reason
  }
}

///|
struct UserDirs {
  home : String
  config : String
  cache : String
}

///|
pub fn UserDirs::resolve(
  home_override : String?,
) -> Result[UserDirs, HomeError] {
  let env = @env.get_env_vars()
  UserDirs::resolve_with(home_override, fn(key) { env_lookup(env, key) })
}

///|
fn env_lookup(env : Map[String, String], key : String) -> String? {
  match env.get(key) {
    Some(value) => Some(value)
    None => env_lookup_fallback(env, key)
  }
}

///|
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
#cfg(not(platform="windows"))
fn env_lookup_fallback(_env : Map[String, String], _key : String) -> String? {
  None
}

///|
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
pub fn UserDirs::home(self : UserDirs) -> String {
  self.home
}

///|
pub fn UserDirs::config_dir(self : UserDirs) -> String {
  self.config
}

///|
pub fn UserDirs::cache_dir(self : UserDirs) -> String {
  self.cache
}

///|
fn non_empty(value : String?) -> String? {
  match value {
    Some(text) => if text.length() == 0 { None } else { Some(text) }
    None => None
  }
}

///|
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
