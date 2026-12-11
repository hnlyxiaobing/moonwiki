// Whitebox L0 test: `@env.get_env_vars()` is a case-sensitive map even on
// Windows, where the OS resolves environment variable names case-insensitively.
// The user-directory resolver therefore adds a Windows-only fallback lookup.

///|
/// Whether the platform treats environment variable names case-insensitively.
#cfg(platform="windows")
fn env_names_are_case_insensitive() -> Bool {
  true
}

///|
#cfg(not(platform="windows"))
fn env_names_are_case_insensitive() -> Bool {
  false
}

///|
/// Build a case-sensitive environment snapshot with mixed-case keys.
fn mixed_case_env() -> Map[String, String] {
  Map([
    ("userprofile", "C:/Users/example"),
    ("Home", "C:/Users/example"),
    ("AppData", "C:/Users/example/AppData/Roaming"),
  ])
}

///|
test "environment lookup matches Windows variable names case-insensitively" {
  let env = mixed_case_env()
  if env_names_are_case_insensitive() {
    assert_true(
      env_lookup(env, "USERPROFILE") == Some("C:/Users/example"),
      msg="USERPROFILE must resolve a lower-case userprofile entry on Windows",
    )
    assert_true(
      env_lookup(env, "HOME") == Some("C:/Users/example"),
      msg="HOME must resolve a mixed-case Home entry on Windows",
    )
    assert_true(
      env_lookup(env, "APPDATA") ==
      Some("C:/Users/example/AppData/Roaming"),
      msg="APPDATA must resolve a mixed-case AppData entry on Windows",
    )
  } else {
    assert_true(
      env_lookup(env, "USERPROFILE") == None,
      msg="POSIX must keep exact case-sensitive matching",
    )
  }
}

///|
test "environment lookup prefers the exact key when both cases exist" {
  let env : Map[String, String] = Map([
    ("HOME", "exact"),
    ("home", "lower"),
  ])
  assert_true(
    env_lookup(env, "HOME") == Some("exact"),
    msg="exact match wins over the case-insensitive fallback",
  )
}
