// Blackbox L0 tests for the deterministic glob matcher.

///|
test "glob matches an exact path" {
  assert_true(@inventory.matches_glob("src/a.mbt", "src/a.mbt"), msg="exact")
  assert_true(
    @inventory.matches_glob("src/a.mbt", "src/b.mbt") == false,
    msg="exact mismatch",
  )
}

///|
test "glob star does not cross a slash" {
  assert_true(
    @inventory.matches_glob("src/*.mbt", "src/a.mbt"),
    msg="one level",
  )
  assert_true(
    @inventory.matches_glob("src/*.mbt", "src/nested/a.mbt") == false,
    msg="star must not cross /",
  )
}

///|
test "glob double-star crosses slashes" {
  assert_true(
    @inventory.matches_glob("src/**/*.mbt", "src/nested/deep/a.mbt"),
    msg="double star",
  )
  assert_true(
    @inventory.matches_glob("**/*.pem", "a/b/c.pem"),
    msg="leading double star",
  )
}

///|
test "glob double-star prefix may match zero directory levels" {
  assert_true(@inventory.matches_glob("**/.env", ".env"), msg="zero levels")
  assert_true(@inventory.matches_glob("**/.env", "app/.env"), msg="one level")
}

///|
test "glob question mark matches one non-slash character" {
  assert_true(@inventory.matches_glob("a?.mbt", "ab.mbt"), msg="one char")
  assert_true(
    @inventory.matches_glob("a?.mbt", "a.mbt") == false,
    msg="question mark requires a char",
  )
  assert_true(
    @inventory.matches_glob("a?b", "a/b") == false,
    msg="question mark must not match /",
  )
}

///|
test "glob star may match the empty string" {
  assert_true(
    @inventory.matches_glob("src/*.mbt", "src/.mbt"),
    msg="empty star",
  )
  assert_true(@inventory.matches_glob("*.mbt", ".mbt"), msg="only star")
}

///|
test "glob double-star matches everything including the empty path suffix" {
  assert_true(@inventory.matches_glob("**", "a/b/c"), msg="all")
  assert_true(@inventory.matches_glob("src/**", "src/a/b"), msg="trailing")
}
