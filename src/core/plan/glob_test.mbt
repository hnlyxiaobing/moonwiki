// Blackbox L0 tests for the package-root glob matcher (core:plan@v1).

///|
test "package glob: exact pattern matches only the exact root" {
  assert_true(@plan.matches_package_glob("pkg/a", "pkg/a"), msg="exact match")
  assert_true(
    @plan.matches_package_glob("pkg/a", "pkg/ab") == false,
    msg="exact mismatch",
  )
}

///|
test "package glob: single star does not cross a slash" {
  assert_true(
    @plan.matches_package_glob("packages/*", "packages/api"),
    msg="one level",
  )
  assert_true(
    @plan.matches_package_glob("packages/*", "packages/api/nested") == false,
    msg="star must not cross /",
  )
}

///|
test "package glob: double star crosses slashes and matches zero levels" {
  assert_true(
    @plan.matches_package_glob("packages/**", "packages/api/nested"),
    msg="double star",
  )
  assert_true(
    @plan.matches_package_glob("**/shared", "shared"),
    msg="zero levels",
  )
  assert_true(
    @plan.matches_package_glob("**/shared", "a/b/shared"),
    msg="many levels",
  )
}

///|
test "package glob: question mark matches one non-slash code unit" {
  assert_true(@plan.matches_package_glob("pkg-?", "pkg-a"), msg="one char")
  assert_true(
    @plan.matches_package_glob("pkg-?", "pkg-ab") == false,
    msg="exactly one char",
  )
  assert_true(
    @plan.matches_package_glob("pkg?x", "pkg/x") == false,
    msg="question mark must not match /",
  )
}

///|
test "package glob: adversarial star runs stay bounded and deterministic" {
  // 60 repetitions of `*a`: naive backtracking is exponential here; the
  // memoized matcher must answer deterministically and quickly.
  let mut pattern = ""
  let mut i : Int32 = 0
  while i < 60 {
    pattern = pattern + "*a"
    i = i + 1
  }
  let mut path = ""
  i = 0
  while i < 200 {
    path = path + "a"
    i = i + 1
  }
  assert_true(
    @plan.matches_package_glob(pattern, path),
    msg="all-star-a pattern matches an all-a path",
  )
  assert_true(
    @plan.matches_package_glob(pattern, path + "b") == false,
    msg="trailing b cannot be consumed",
  )
}

///|
test "package glob: over-long patterns are rejected" {
  let mut pattern = ""
  let mut i : Int32 = 0
  while i < 300 {
    pattern = pattern + "a"
    i = i + 1
  }
  assert_true(
    @plan.matches_package_glob(pattern, pattern) == false,
    msg="patterns above MAX_SCOPE_GLOB_PATTERN are rejected",
  )
}

///|
test "package glob: metacharacter detection" {
  assert_true(@plan.scope_pattern_has_glob("packages/**"), msg="star glob")
  assert_true(@plan.scope_pattern_has_glob("pkg-?"), msg="question glob")
  assert_true(
    @plan.scope_pattern_has_glob("pkg/a") == false,
    msg="plain root has no glob",
  )
}
