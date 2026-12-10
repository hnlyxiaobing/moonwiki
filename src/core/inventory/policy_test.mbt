// Blackbox L0 tests for core:inventory@v1 policy values.

///|
test "policy make accepts the default-safe limits" {
  let policy = match
    @inventory.InventoryPolicy::make(
      1024,
      10,
      512,
      [],
      [],
      @inventory.SkipCategories::all(),
      [],
    ) {
    Ok(p) => p
    Err(e) => abort(e.message())
  }
  assert_eq(policy.max_total_bytes(), 1024)
  assert_eq(policy.max_files(), 10)
  assert_eq(policy.max_file_bytes(), 512)
}

///|
test "policy make rejects a zero total-byte limit" {
  match
    @inventory.InventoryPolicy::make(
      0,
      10,
      512,
      [],
      [],
      @inventory.SkipCategories::all(),
      [],
    ) {
    Ok(_) => assert_true(false, msg="zero max_total_bytes must be rejected")
    Err(e) =>
      assert_true(e.message().contains("max_total_bytes"), msg=e.message())
  }
}

///|
test "policy make rejects a negative total-byte limit" {
  match
    @inventory.InventoryPolicy::make(
      -1,
      10,
      512,
      [],
      [],
      @inventory.SkipCategories::all(),
      [],
    ) {
    Ok(_) => assert_true(false, msg="negative max_total_bytes must be rejected")
    Err(e) =>
      assert_true(e.message().contains("max_total_bytes"), msg=e.message())
  }
}

///|
test "policy make rejects a zero file-count limit" {
  match
    @inventory.InventoryPolicy::make(
      1024,
      0,
      512,
      [],
      [],
      @inventory.SkipCategories::all(),
      [],
    ) {
    Ok(_) => assert_true(false, msg="zero max_files must be rejected")
    Err(e) => assert_true(e.message().contains("max_files"), msg=e.message())
  }
}

///|
test "policy make rejects a negative file-count limit" {
  match
    @inventory.InventoryPolicy::make(
      1024,
      -5,
      512,
      [],
      [],
      @inventory.SkipCategories::all(),
      [],
    ) {
    Ok(_) => assert_true(false, msg="negative max_files must be rejected")
    Err(e) => assert_true(e.message().contains("max_files"), msg=e.message())
  }
}

///|
test "policy make rejects a zero per-file limit" {
  match
    @inventory.InventoryPolicy::make(
      1024,
      10,
      0,
      [],
      [],
      @inventory.SkipCategories::all(),
      [],
    ) {
    Ok(_) => assert_true(false, msg="zero max_file_bytes must be rejected")
    Err(e) =>
      assert_true(e.message().contains("max_file_bytes"), msg=e.message())
  }
}

///|
test "policy make rejects a negative per-file limit" {
  match
    @inventory.InventoryPolicy::make(
      1024,
      10,
      -1,
      [],
      [],
      @inventory.SkipCategories::all(),
      [],
    ) {
    Ok(_) => assert_true(false, msg="negative max_file_bytes must be rejected")
    Err(e) =>
      assert_true(e.message().contains("max_file_bytes"), msg=e.message())
  }
}

///|
test "policy make copies pattern arrays so caller mutation cannot leak in" {
  let includes : Array[String] = ["src/**"]
  let excludes : Array[String] = ["vendor/**"]
  let sensitive : Array[String] = ["**/.env"]
  let policy = make_policy(
    1024,
    10,
    512,
    includes,
    excludes,
    @inventory.SkipCategories::all(),
    sensitive,
  )
  includes.push("docs/**")
  excludes.push("dist/**")
  sensitive.push("**/*.key")
  assert_eq(policy.includes().length(), 1)
  assert_eq(policy.excludes().length(), 1)
  assert_eq(policy.sensitive_paths().length(), 1)
}

///|
test "policy accessors expose the configured patterns" {
  let policy = make_policy(
    1024,
    10,
    512,
    ["src/**"],
    ["vendor/**"],
    @inventory.SkipCategories::all(),
    ["**/.env*"],
  )
  assert_eq(policy.includes()[0], "src/**")
  assert_eq(policy.excludes()[0], "vendor/**")
  assert_eq(policy.sensitive_paths()[0], "**/.env*")
}

///|
test "default-safe policy uses the product-spec limits" {
  let policy = @inventory.InventoryPolicy::default_safe()
  assert_eq(policy.max_total_bytes(), 1_073_741_824)
  assert_eq(policy.max_files(), 50_000)
  assert_eq(policy.max_file_bytes(), 2_097_152)
  assert_eq(policy.includes().length(), 0)
  assert_eq(policy.excludes().length(), 0)
}

///|
test "default-safe policy enables every skip category" {
  let skip = @inventory.InventoryPolicy::default_safe().skip()
  assert_true(skip.binary(), msg="binary")
  assert_true(skip.build_artifacts(), msg="build artifacts")
  assert_true(skip.dependency_dirs(), msg="dependency dirs")
  assert_true(skip.lock_files(), msg="lock files")
  assert_true(skip.archives(), msg="archives")
  assert_true(skip.media(), msg="media")
}

///|
test "default-safe policy carries dotenv and private-key sensitive rules" {
  let rules = @inventory.InventoryPolicy::default_safe().sensitive_paths()
  let mut has_env = false
  let mut has_key = false
  for rule in rules {
    if rule == "**/.env*" {
      has_env = true
    }
    if rule == "**/*.pem" {
      has_key = true
    }
  }
  assert_true(has_env, msg="dotenv rule must be present")
  assert_true(has_key, msg="private-key rule must be present")
}

///|
test "SkipCategories none disables every category" {
  let skip = @inventory.SkipCategories::none()
  assert_true(skip.binary() == false, msg="binary")
  assert_true(skip.build_artifacts() == false, msg="build artifacts")
  assert_true(skip.dependency_dirs() == false, msg="dependency dirs")
  assert_true(skip.lock_files() == false, msg="lock files")
  assert_true(skip.archives() == false, msg="archives")
  assert_true(skip.media() == false, msg="media")
}
